import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:ssmart_pos_admin/core/constants/firebase_constants.dart';
import 'package:ssmart_pos_admin/services/access_requests_service.dart';
import 'package:ssmart_pos_admin/services/allowed_admins_service.dart';

/// Service class for Firebase Authentication
/// Handles user authentication, session management, and auth state
class AuthService {
  final FirebaseAuth _auth;
  final AllowedAdminsService _allowedAdmins;
  late final AccessRequestsService _accessRequests;

  AuthService(this._auth,
      {AllowedAdminsService? allowedAdmins,
      AccessRequestsService? accessRequests})
      : _allowedAdmins = allowedAdmins ??
            AllowedAdminsService(
              store: FirebaseAllowedAdminsStore(FirebaseDatabase.instance),
              cache: SecureAllowedAdminsCache(),
              currentUserEmail: () =>
                  FirebaseAuth.instance.currentUser?.email,
            ) {
    _accessRequests = accessRequests ??
        AccessRequestsService(
          store: FirebaseAccessRequestsStore(FirebaseDatabase.instance),
          local: SecureAccessRequestLocalState(),
          allowedAdmins: _allowedAdmins,
          currentUserEmail: () => FirebaseAuth.instance.currentUser?.email,
        );
  }

  /// Get current user
  User? get currentUser => _auth.currentUser;

  /// Check if user is authenticated
  bool get isAuthenticated => currentUser != null;

  /// Get auth state changes stream
  Stream<User?> get authStateChanges => _auth.authStateChanges();

  /// Reject any account that is not allowed in (see
  /// [AllowedAdminsService]). The Google provider accepts every Gmail,
  /// so the app itself must enforce the allowlist at both sign-in entry
  /// points. The hardcoded owner always passes, even offline; anyone
  /// else needs an entry in the list.
  ///
  /// v2.7.187: a non-allowed account is no longer signed out on the
  /// spot with a bare error. Its sign-in records exactly one access
  /// request (one per email — a re-sign-in never duplicates it) and
  /// the session goes through to [AllowedSessionGate], which shows
  /// "Waiting for approval" (or "Not approved" when the owner denied
  /// it). The session stays signed in but sees NO shop data: the
  /// dashboard never mounts for a non-allowed account, and the
  /// database rules refuse its reads.
  Future<void> _ensureAllowedAccount(User user) async {
    final email = user.email;
    if (email == null || email.trim().isEmpty) {
      // No email address: no request can be recorded for it.
      try {
        await _auth.signOut();
      } catch (_) {
        // Sign-out failure must not mask the rejection.
      }
      throw AuthException(
        'This Google account has no email address, so it cannot be '
        'allowed into this shop.',
        code: 'not-allowed',
      );
    }
    if (OwnerConfig.isMasterEmail(email)) {
      // Best-effort: keep the owner's own row in the list node, so the
      // management screen lists the owner from data.
      unawaited(_allowedAdmins.ensureOwnerEntry());
      return;
    }
    if (await _allowedAdmins.isAllowed(email)) return;
    // Not allowed: record the request (best effort — a failure to
    // write it never breaks sign-in; the gate shows the waiting
    // screen with a "could not be sent yet" note and a retry).
    try {
      await _accessRequests.requestAccess(email);
    } catch (_) {
      // The gate re-checks the status anyway.
    }
  }

  /// Sign in with email and password
  /// Returns the authenticated user or throws an exception
  Future<User> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    try {
      final userCredential = await _auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );

      final user = userCredential.user;
      if (user == null) {
        throw AuthException('Sign in failed: No user returned');
      }
      await _ensureAllowedAccount(user);

      return user;
    } on FirebaseAuthException catch (e) {
      throw _handleAuthException(e);
    } on AuthException {
      // The allowlist rejection (and other AuthExceptions thrown above)
      // must reach the login screen verbatim, not wrapped in
      // "An unexpected error occurred".
      rethrow;
    } catch (e) {
      throw AuthException('An unexpected error occurred: $e');
    }
  }

  /// Web OAuth client ID for Google sign-in on Android. Returns null on
  /// other platforms (iOS reads it from Info.plist). Throws a clear
  /// [AuthException] instead of the plugin's cryptic error when unconfigured.
  String? _androidServerClientId() {
    if (defaultTargetPlatform != TargetPlatform.android) return null;
    final fromEnv =
        dotenv.isInitialized ? dotenv.maybeGet(FirebaseEnvKeys.serverClientId) : null;
    final clientId = (fromEnv != null && fromEnv.isNotEmpty)
        ? fromEnv
        : FirebaseDefaultConfig.serverClientId;
    if (clientId.isEmpty) {
      throw AuthException(
        'Google sign-in is not configured: set GOOGLE_SERVER_CLIENT_ID in '
        '.env to your Web OAuth client ID (Google Cloud Console > APIs & '
        'Services > Credentials).',
        code: 'google-not-configured',
      );
    }
    return clientId;
  }

  /// Sign in with Google (owner / master account).
  ///
  /// v7 flow: `initialize()` → `authenticate()` → Firebase `id_token` sign-in.
  /// The iOS/macOS client ID comes from Info.plist (`GIDClientID`), which is
  /// injected in CI from the same GoogleService-Info.plist secret, so no
  /// client ID needs to be hardcoded here. Android has no google-services.json
  /// bundled (explicit FirebaseOptions are used), so the Web OAuth client ID
  /// must be passed as `serverClientId` (GOOGLE_SERVER_CLIENT_ID in .env).
  Future<User> signInWithGoogle() async {
    try {
      final GoogleSignIn signIn = GoogleSignIn.instance;
      await signIn.initialize(serverClientId: _androidServerClientId());

      final GoogleSignInAccount account = await signIn.authenticate();
      final idToken = account.authentication.idToken;

      if (idToken == null || idToken.isEmpty) {
        throw AuthException(
          'Google sign-in did not return an identity token. '
          'Verify the Google provider and OAuth client configuration.',
          code: 'google-no-id-token',
        );
      }

      final credential = GoogleAuthProvider.credential(idToken: idToken);
      final userCredential = await _auth.signInWithCredential(credential);

      final user = userCredential.user;
      if (user == null) {
        throw AuthException('Sign in failed: No user returned');
      }

      // Detach the Google session from the plugin so sign-out is driven
      // entirely by FirebaseAuth (avoids silent re-auth on next launch).
      // Runs BEFORE the allowlist check, so a rejected account leaves
      // no live plugin session behind either.
      try {
        await signIn.disconnect();
      } catch (_) {
        // Non-fatal.
      }

      await _ensureAllowedAccount(user);

      return user;
    } on GoogleSignInException catch (e) {
      final code = e.code;
      if (code == GoogleSignInExceptionCode.canceled) {
        // Keep the plugin's own description: it often names the real cause
        // (e.g. a Credential Manager failure) behind a "canceled" code.
        final detail =
            (e.description != null && e.description!.isNotEmpty) ? ' Detail: ${e.description}' : '';
        throw AuthException(
          'Google sign-in was canceled.$detail If you picked an account and '
          'still see this, check: OAuth consent screen test users, and the '
          'SHA-1 fingerprint registered for com.ssmartpos in Firebase console.',
          code: 'google-canceled',
        );
      }
      throw AuthException(
        'Google sign-in failed: ${e.description ?? code.name}',
        code: 'google-sign-in-error',
      );
    } on FirebaseAuthException catch (e) {
      throw _handleAuthException(e);
    } on AuthException {
      rethrow;
    } catch (e) {
      throw AuthException('An unexpected error occurred: $e');
    }
  }

  /// Prove owner identity with a fresh Google sign-in, WITHOUT touching
  /// the current Firebase session. Used ONLY by the admin-password
  /// forgot flow: the owner picks their Google account again, the email
  /// is checked against the allowlist BEFORE any Firebase sign-in, and
  /// the plugin session is disconnected afterwards. A non-owner account
  /// is refused here and the app session is left exactly as it was.
  Future<bool> verifyOwnerGoogleIdentity() async {
    try {
      final GoogleSignIn signIn = GoogleSignIn.instance;
      await signIn.initialize(serverClientId: _androidServerClientId());

      final GoogleSignInAccount account = await signIn.authenticate();
      try {
        if (!OwnerConfig.isMasterEmail(account.email)) {
          throw AuthException(
            'That Google account (${account.email}) is not the owner '
            'account (${OwnerConfig.ownerEmail}).',
            code: 'not-owner',
          );
        }
        return true;
      } finally {
        try {
          await signIn.disconnect();
        } catch (_) {
          // Non-fatal: the Firebase session was never touched.
        }
      }
    } on AuthException {
      rethrow;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw AuthException(
          'Google sign-in was canceled.',
          code: 'google-canceled',
        );
      }
      throw AuthException(
        'Google sign-in failed: ${e.description ?? e.code.name}',
        code: 'google-sign-in-error',
      );
    } catch (e) {
      throw AuthException('Owner verification failed: $e');
    }
  }

  /// Sign out the current user
  Future<void> signOut() async {
    try {
      await _auth.signOut();
    } catch (e) {
      throw AuthException('Failed to sign out: $e');
    }
  }

  /// Send password reset email
  Future<void> sendPasswordResetEmail(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email.trim());
    } on FirebaseAuthException catch (e) {
      throw _handleAuthException(e);
    } catch (e) {
      throw AuthException('Failed to send reset email: $e');
    }
  }

  /// Update user password
  Future<void> updatePassword(String newPassword) async {
    final user = currentUser;
    if (user == null) {
      throw AuthException('No user logged in');
    }

    try {
      await user.updatePassword(newPassword);
    } on FirebaseAuthException catch (e) {
      throw _handleAuthException(e);
    } catch (e) {
      throw AuthException('Failed to update password: $e');
    }
  }

  /// Re-authenticate user (required for sensitive operations)
  Future<void> reauthenticate(String password) async {
    final user = currentUser;
    if (user == null || user.email == null) {
      throw AuthException('No user logged in');
    }

    try {
      final credential = EmailAuthProvider.credential(
        email: user.email!,
        password: password,
      );
      await user.reauthenticateWithCredential(credential);
    } on FirebaseAuthException catch (e) {
      throw _handleAuthException(e);
    } catch (e) {
      throw AuthException('Re-authentication failed: $e');
    }
  }

  /// Get user display name
  String get userDisplayName {
    return currentUser?.displayName ??
           currentUser?.email?.split('@').first ??
           'Admin';
  }

  /// Get user email
  String? get userEmail => currentUser?.email;

  /// Handle Firebase Auth exceptions and convert to user-friendly messages
  AuthException _handleAuthException(FirebaseAuthException e) {
    return AuthException(
      messageForAuthCode(e.code, e.message),
      code: e.code,
    );
  }

  /// Plain-words message for a FirebaseAuth error code. Pure —
  /// unit-tested. `user-not-found` and `wrong-password` deliberately
  /// share the `invalid-credential` message: distinct messages would
  /// tell anyone trying addresses whether an email has an account
  /// here (user enumeration, v2.7.199 auth audit). Firebase's newer
  /// `invalid-credential` already merges the two; the legacy codes
  /// are mapped the same way so no SDK version can leak the
  /// distinction.
  @visibleForTesting
  static String messageForAuthCode(String code, String? fallback) {
    switch (code) {
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return 'Invalid email or password. Please check your credentials.';
      case 'invalid-email':
        return 'Invalid email address format.';
      case 'user-disabled':
        return 'This account has been disabled.';
      case 'too-many-requests':
        return 'Too many failed attempts. Please try again later.';
      case 'network-request-failed':
        return 'Network error. Please check your internet connection.';
      case 'email-already-in-use':
        return 'An account with this email already exists.';
      case 'weak-password':
        return 'Password is too weak. Use at least 6 characters.';
      case 'requires-recent-login':
        return 'Please sign in again to complete this action.';
      case 'account-exists-with-different-credential':
        return 'An account already exists with this email using a different sign-in method. '
            'Sign in with email and password first.';
      case 'operation-not-allowed':
        return 'Google sign-in is not enabled for this Firebase project. '
            'Enable the Google provider in the Firebase console.';
      case 'unauthorized-domain':
        return 'This app domain is not authorized for Google sign-in.';
      default:
        return fallback ?? 'Authentication failed. Please try again.';
    }
  }
}

/// Custom exception class for authentication errors
class AuthException implements Exception {
  final String message;
  final String? code;

  AuthException(this.message, {this.code});

  @override
  String toString() => message;
}
