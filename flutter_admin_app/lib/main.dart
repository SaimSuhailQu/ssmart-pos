import 'dart:async';
import 'dart:ui';

import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/constants/firebase_constants.dart';
import 'package:ssmart_pos_admin/core/demo_mode.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/widgets/app_error_widget.dart';
import 'package:ssmart_pos_admin/core/deep_link/deep_link_handler.dart';
import 'package:ssmart_pos_admin/features/auth/screens/login_screen.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/dashboard_screen.dart';
import 'package:ssmart_pos_admin/services/admin_password_service.dart';
import 'package:ssmart_pos_admin/services/access_requests_service.dart';
import 'package:ssmart_pos_admin/services/allowed_admins_service.dart';
import 'package:ssmart_pos_admin/services/auth_service.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/widgets/allowed_session_gate.dart';
import 'package:ssmart_pos_admin/widgets/logo_loading_screen.dart';

void main() async {
  // Ensure Flutter bindings are initialized
  WidgetsFlutterBinding.ensureInitialized();

  // Test/demo mode must settle BEFORE runApp: FirebaseService (created
  // by Provider on first use) binds its listeners and offline sync to
  // the namespace that is current at construction, and every
  // FirebasePaths value reads this flag. load() never throws — an
  // empty, missing or corrupt stored value settles to OFF (real mode).
  // Parallel (v2.7.231): independent secure-storage reads used to
  // serialize before first frame.
  await Future.wait([DemoMode.load(), AsciiBackgroundSettings.load()]);

  // Bulletproof custom ErrorWidget builder so uncaught widget errors never produce a blank grey screen
  ErrorWidget.builder = (FlutterErrorDetails details) {
    return Material(
      color: const Color(0xFF0B0C10),
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: Color(0xFFEF4444),
                    size: 56,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Application Encountered an Error',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    details.exceptionAsString(),
                    style: const TextStyle(
                      color: Color(0xFF8E8E93),
                      fontSize: 13,
                      fontFamily: 'monospace',
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  };

  try {
    // Load environment variables safely if present
    try {
      await dotenv.load(fileName: '.env');
    } catch (_) {
      print('Notice: .env file not bundled, using project default configuration.');
    }

    // Safely extract keys without throwing if dotenv failed to load
    String? getEnv(String key) {
      if (dotenv.isInitialized) {
        return dotenv.maybeGet(key);
      }
      return null;
    }

    final apiKey = getEnv(FirebaseEnvKeys.apiKey) ?? FirebaseDefaultConfig.apiKey;
    final authDomain = getEnv(FirebaseEnvKeys.authDomain) ?? FirebaseDefaultConfig.authDomain;
    final databaseUrl = getEnv(FirebaseEnvKeys.databaseUrl) ?? FirebaseDefaultConfig.databaseUrl;
    final projectId = getEnv(FirebaseEnvKeys.projectId) ?? FirebaseDefaultConfig.projectId;
    final storageBucket = getEnv(FirebaseEnvKeys.storageBucket) ?? FirebaseDefaultConfig.storageBucket;
    final messagingSenderId = getEnv(FirebaseEnvKeys.messagingSenderId) ?? FirebaseDefaultConfig.messagingSenderId;
    final appId = getEnv(FirebaseEnvKeys.appId) ?? FirebaseDefaultConfig.appId;
    final measurementId = getEnv(FirebaseEnvKeys.measurementId) ?? FirebaseDefaultConfig.measurementId;

    // Initialize Firebase
    // On iOS/macOS with GoogleService-Info.plist in the bundle, Firebase.initializeApp() without options
    // reads directly from the native plist with full bundle ID validation.
    // Otherwise, we supply the options explicitly (with iosBundleId included for iOS fallback).
    // The Firebase.apps.isEmpty guard protects against [core/duplicate-app]
    // if the native side ever auto-initializes (e.g. google-services.json).
    try {
      if (Firebase.apps.isNotEmpty) {
        print('Firebase already initialized natively; skipping explicit init.');
      } else if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
        // Every init await is bounded (v2.7.160): a stalled init hung
        // the splash forever. A TimeoutException skips the fallback
        // and goes straight to the error screen with Retry — the
        // fallback would stall the same way.
        try {
          await Firebase.initializeApp().timeout(
            const Duration(seconds: 10),
          );
        } on TimeoutException {
          rethrow;
        } catch (iosInitErr) {
          print('Native plist init notice: $iosInitErr. Falling back to explicit options...');
          await Firebase.initializeApp(
            options: FirebaseOptions(
              apiKey: apiKey,
              authDomain: authDomain,
              databaseURL: databaseUrl,
              projectId: projectId,
              storageBucket: storageBucket,
              messagingSenderId: messagingSenderId,
              appId: appId,
              measurementId: measurementId,
              iosBundleId: 'com.ssmart.pos.admin',
            ),
          ).timeout(const Duration(seconds: 10));
        }
      } else {
        await Firebase.initializeApp(
          options: FirebaseOptions(
            apiKey: apiKey,
            authDomain: authDomain,
            databaseURL: databaseUrl,
            projectId: projectId,
            storageBucket: storageBucket,
            messagingSenderId: messagingSenderId,
            appId: appId,
            measurementId: measurementId,
          ),
        ).timeout(const Duration(seconds: 10));
      }

      // Enable Offline Disk Persistence (100MB Cache for offline CRUD & browsing)
      try {
        FirebaseDatabase.instance.setPersistenceEnabled(true);
        FirebaseDatabase.instance.setPersistenceCacheSizeBytes(100000000); // 100MB
        print('✓ Firebase offline local disk persistence enabled');
      } catch (e) {
        print('Firebase persistence notice: $e');
      }

      print('✓ Firebase initialized successfully');
      isFirebaseReady = true;

      // Crash reporting (v2.7.160, production batch 4c): same
      // Firebase project, no new account. Guarded — a reporting
      // failure must never block launch or the dashboard.
      // Note: iOS crashes are reported, but dSYMs are not uploaded
      // by the build (no upload-symbols phase yet), so native frames
      // stay unsymbolicated; Dart stack traces are readable.
      try {
        // Not awaited (v2.7.231): collection toggle must not hold
        // first frame; handlers below install synchronously.
        unawaited(FirebaseCrashlytics.instance
            .setCrashlyticsCollectionEnabled(true));
        FlutterError.onError = (details) {
          FirebaseCrashlytics.instance.recordFlutterFatalError(details);
          // Keep the default console dump alongside the report.
          FlutterError.presentError(details);
        };
        PlatformDispatcher.instance.onError = (error, stack) {
          FirebaseCrashlytics.instance.recordError(
            error,
            stack,
            fatal: true,
          );
          return true;
        };
      } catch (e) {
        print('Crashlytics notice: $e');
      }
    } catch (e, stack) {
      print('✗ Firebase initialization failed: $e\n$stack');
      initError = e.toString();
    }
  } catch (e) {
    print('✗ Unexpected setup error: $e');
    initError = e.toString();
  }

  runApp(SSMartPOSAdminApp(
    isFirebaseReady: isFirebaseReady,
    initError: initError,
  ),);
}

bool isFirebaseReady = false;
String? initError;

class SSMartPOSAdminApp extends StatelessWidget {
  final bool isFirebaseReady;
  final String? initError;

  const SSMartPOSAdminApp({
    super.key,
    this.isFirebaseReady = true,
    this.initError,
  });

  @override
  Widget build(BuildContext context) {
    // If Firebase failed to initialize, show clean error & retry screen instead of crashing into [core/no app]
    if (!isFirebaseReady) {
      return MaterialApp(
        title: 'SS MART Admin',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        home: Scaffold(
          backgroundColor: const Color(0xFF0B0C10),
          body: AppErrorWidget(
            message: 'Firebase Connection Error',
            error: initError ?? 'Failed to initialize Firebase services. Please check network and configuration.',
            onRetry: () {
              main();
            },
          ),
        ),
      );
    }

    return MultiProvider(
      providers: [
        // Firebase services
        Provider<FirebaseAuth>(
          create: (_) => FirebaseAuth.instance,
        ),
        Provider<FirebaseDatabase>(
          create: (_) => FirebaseDatabase.instance,
        ),

        // Allowed-admin list (owner-managed Google accounts; the
        // sign-in check in AuthService and the startup gate below
        // read it). Registered before AuthService, which takes it.
        Provider<AllowedAdminsService>(
          create: (context) => AllowedAdminsService(
            store: FirebaseAllowedAdminsStore(
              context.read<FirebaseDatabase>(),
            ),
            cache: SecureAllowedAdminsCache(),
            currentUserEmail: () =>
                FirebaseAuth.instance.currentUser?.email,
          ),
        ),

        // Access requests (v2.7.187): accounts that signed in but are
        // not allowed yet ask the owner from here; the gate shows
        // their waiting screen. Registered before AuthService, which
        // records the request at sign-in.
        Provider<AccessRequestsService>(
          create: (context) => AccessRequestsService(
            store: FirebaseAccessRequestsStore(
              context.read<FirebaseDatabase>(),
            ),
            local: SecureAccessRequestLocalState(),
            allowedAdmins: context.read<AllowedAdminsService>(),
            currentUserEmail: () =>
                FirebaseAuth.instance.currentUser?.email,
          ),
        ),

        // Auth service (created once)
        Provider<AuthService>(
          create: (context) => AuthService(
            context.read<FirebaseAuth>(),
            allowedAdmins: context.read<AllowedAdminsService>(),
            accessRequests: context.read<AccessRequestsService>(),
          ),
        ),

        // Firebase service (created once, maintains persistent connection & stream listeners)
        Provider<FirebaseService>(
          create: (context) => FirebaseService(context.read<FirebaseDatabase>()),
          dispose: (_, service) => service.dispose(),
        ),

        // Admin password (salted hash in secure storage; gates edits/deletes
        // of vendor records older than the 30-minute window)
        Provider<AdminPasswordService>(
          create: (_) => AdminPasswordService(),
        ),
      ],
      child: MaterialApp(
        title: 'SS MART Admin',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        // ASCII background (design C waves v2.7.214; multiple
        // designs to choose from v2.7.215): Noir base plus the
        // chosen static character pattern behind every screen.
        // Scaffolds are transparent so the pattern shows in the gaps
        // between cards; picking Off in Settings repaints plain.
        builder: (context, child) {
          return ValueListenableBuilder<AsciiDesignEntry>(
            valueListenable: AsciiBackgroundSettings.design,
            builder: (context, design, _) {
              return Stack(
                children: [
                  const Positioned.fill(
                    child: ColoredBox(color: GraphiteTheme.screenBase),
                  ),
                  if (!design.isOff)
                    Positioned.fill(child: RepaintBoundary(child: AsciiBackground(design: design))),
                  // Pattern-in-cards scope above the Navigator:
                  // screens depend on it and rebuild with the new
                  // card alpha the moment the Settings toggle flips.
                  if (child != null)
                    PatternInCardsScope(
                      notifier: AsciiBackgroundSettings.patternInCards,
                      child: child,
                    ),
                ],
              );
            },
          );
        },

        // Use authentication state to determine initial route
        home: Consumer<AuthService>(
          builder: (context, authService, _) {
            return StreamBuilder<User?>(
              initialData: authService.currentUser,
              stream: authService.authStateChanges,
              builder: (context, snapshot) {
                // If stream encountered an error, fail safely to LoginScreen
                if (snapshot.hasError) {
                  return const LoginScreen();
                }

                // Show loading only when initially waiting and no cached/current user is known
                if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData && authService.currentUser == null) {
                  return const LogoLoadingScreen();
                }

                // NOTE (v2.7.69): the license gate is bypassed for the
                // owner phone build — a session goes straight to the
                // dashboard and no license UI appears. The gate itself
                // (MobileLicenseGate, LicenseService,
                // lib/core/licensing/) is kept intact; to re-enable it,
                // wrap the DeepLinkHandler below in MobileLicenseGate
                // again. Desktop licensing is untouched.
                // DeepLinkHandler sits INSIDE the (bypassed) gate
                // position: it mounts only once auth has resolved, and
                // buffers any cold-start widget link until the shell
                // mounts (see core/deep_link/deep_link_handler.dart).
                // Navigate based on auth state
                final user = snapshot.data ?? authService.currentUser;
                if (user != null) {
                  // The hardcoded owner goes straight through (and
                  // always gets in, even offline). Any other session
                  // passes through the allowlist gate: an account the
                  // owner removed is signed out on next app start and
                  // never reaches the dashboard.
                  if (OwnerConfig.isMasterEmail(user.email)) {
                    return const DeepLinkHandler(
                      child: DashboardScreen(),
                    );
                  }
                  return AllowedSessionGate(
                    key: ValueKey(user.uid),
                    user: user,
                    child: const DeepLinkHandler(
                      child: DashboardScreen(),
                    ),
                  );
                } else {
                  return const LoginScreen();
                }
              },
            );
          },
        ),
      ),
    );
  }
}
