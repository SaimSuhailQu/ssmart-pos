// Google sign-in session persistence — pure decisions, no Electron.
//
// Why this exists (v2.7.90): the interactive sign-in used to report
// success while the session was never saved. googleSignIn() persisted
// ONLY `if (refreshToken)` and ignored the writeSecureCache() result,
// and cachedGoogleEmail() read ONLY the persisted cache — so a
// completed browser flow showed as not-signed-in immediately, and
// after a restart there was nothing to re-auth with at all. The
// browser page saying "Signed in" is not the app remembering it.
//
// This module holds the two decisions that must be unit-testable
// without Electron (the main-process modules import `electron`, whose
// named imports do not exist under plain node): save-and-verify, and
// which email counts as "signed in". The real encrypted store is
// injected by the caller (googleAuth.ts); tests inject a fake.

import { err, ok, type Result } from './result';

/** What is stored encrypted on disk for silent re-auth. */
export interface StoredSession {
  email: string;
  refreshToken: string;
}

/** Minimal encrypted-store surface the persistence decision needs. */
export interface SessionStore {
  write: (payload: StoredSession) => Result<void>;
  read: () => StoredSession | null;
}

/**
 * Persist a freshly completed interactive sign-in and prove it reads
 * back. NEVER reports success when the session did not stick:
 *
 * - No refresh token → distinct error naming it. Without a refresh
 *   token there is nothing to re-auth with, so the sign-in cannot
 *   survive a restart; succeeding silently would show the user a
 *   "Signed in" page for a session that sticks to nothing.
 * - Write failure → error carrying the underlying cause. A failed
 *   write used to be swallowed and the sign-in still reported ok.
 * - Read-back mismatch → error. The stored email/token must be the
 *   ones just granted; anything else means the next launch reads a
 *   different (or no) session.
 */
export function persistInteractiveSession(
  email: string,
  refreshToken: string,
  store: SessionStore,
): Result<void> {
  if (!refreshToken) {
    return err(
      new Error(
        'Google signed in, but did not return a refresh token, so this sign-in cannot be saved and will not survive a restart. Please sign in again.',
      ),
    );
  }
  const written = store.write({ email, refreshToken });
  if (!written.ok) {
    return err(
      new Error(`Could not save the Google sign-in on this device: ${written.error.message}`),
    );
  }
  const stored = store.read();
  if (stored?.email !== email || stored?.refreshToken !== refreshToken) {
    return err(
      new Error(
        'The Google sign-in was saved but could not be read back on this device, so it may not survive a restart. Please sign in again.',
      ),
    );
  }
  return ok(undefined);
}

/**
 * Which email counts as signed in: the in-memory session from a
 * just-completed sign-in wins, falling back to the persisted cache.
 * A completed sign-in must show as signed in immediately, before any
 * restart — reading only the disk cache showed it as not-signed-in
 * until a restart, and never at all when persistence had failed.
 */
export function effectiveGoogleEmail(
  activeEmail: string | null,
  cachedEmail: string | null,
): string | null {
  return activeEmail ?? cachedEmail;
}
