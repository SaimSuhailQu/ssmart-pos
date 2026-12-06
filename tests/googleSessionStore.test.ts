// Google sign-in persistence decisions (v2.7.90) — pure, no Electron.
//
// Background: the interactive sign-in used to report success while the
// session was never saved — the write result was ignored, a missing
// refresh token skipped persistence silently, and the signed-in status
// read only the disk cache. The browser page saying "Signed in" is not
// the app remembering it.
//
// What is covered here: the save-and-verify decision and the
// effective-email decision, through an injected fake store. What is
// NOT covered here (untestable under plain node — `electron` named
// imports do not exist there): the BrowserWindow/loopback OAuth flow
// itself, which is unchanged, and the IPC handler wiring
// (setActiveSession + refreshSyncIdentity on success), which the
// strict typecheck covers. The round-trip tests below compose the two
// decisions exactly as the handler + status read compose them:
// persist → active session → signed in now; persist verified →
// signed in after a restart (active session gone, disk read wins).
// Run with: npm test  (node --test, no extra dependencies)

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { err, ok, type Result } from '../src/core/result.ts';
import {
  effectiveGoogleEmail,
  persistInteractiveSession,
  type SessionStore,
  type StoredSession,
} from '../src/core/googleSessionStore.ts';

function fakeStore(overrides: Partial<{ failWriteWith: Error; readOverride: StoredSession | null; writes: number }> = {}): SessionStore & { data: StoredSession | null; writes: number } {
  let data: StoredSession | null = null;
  let writes = 0;
  const store: SessionStore & { data: StoredSession | null; writes: number } = {
    get data() {
      return data;
    },
    get writes() {
      return writes;
    },
    write(payload: StoredSession): Result<void> {
      writes += 1;
      if (overrides.failWriteWith) return err(overrides.failWriteWith);
      data = payload;
      return ok(undefined);
    },
    read(): StoredSession | null {
      if ('readOverride' in overrides) return overrides.readOverride ?? null;
      return data;
    },
  };
  return store;
}

const EMAIL = 'saim.suhail.5@gmail.com';
const TOKEN = 'refresh-token-abc';

test('verified persist: ok, and the store holds exactly what was granted', () => {
  const store = fakeStore();
  const res = persistInteractiveSession(EMAIL, TOKEN, store);
  assert.equal(res.ok, true);
  assert.deepEqual(store.data, { email: EMAIL, refreshToken: TOKEN });
});

test('write failure: err naming the save, and nothing sticks', () => {
  const store = fakeStore({ failWriteWith: new Error('disk full') });
  const res = persistInteractiveSession(EMAIL, TOKEN, store);
  assert.equal(res.ok, false);
  if (!res.ok) {
    assert.match(res.error.message, /Could not save the Google sign-in/);
    assert.match(res.error.message, /disk full/);
  }
  assert.equal(store.data, null);
});

test('read-back email mismatch: err even though the write reported ok', () => {
  const store = fakeStore({ readOverride: { email: 'someone-else@gmail.com', refreshToken: TOKEN } });
  const res = persistInteractiveSession(EMAIL, TOKEN, store);
  assert.equal(res.ok, false);
  if (!res.ok) assert.match(res.error.message, /could not be read back/);
});

test('read-back refresh-token mismatch: err', () => {
  const store = fakeStore({ readOverride: { email: EMAIL, refreshToken: 'different-token' } });
  const res = persistInteractiveSession(EMAIL, TOKEN, store);
  assert.equal(res.ok, false);
  if (!res.ok) assert.match(res.error.message, /could not be read back/);
});

test('read-back empty (nothing readable): err', () => {
  const store = fakeStore({ readOverride: null });
  // The write itself succeeds into the fake, but the read override
  // simulates an unreadable cache: verification must fail.
  const res = persistInteractiveSession(EMAIL, TOKEN, store);
  assert.equal(res.ok, false);
  if (!res.ok) assert.match(res.error.message, /could not be read back/);
});

test('no refresh token: DISTINCT err naming the refresh token, and no write is attempted', () => {
  const store = fakeStore();
  const res = persistInteractiveSession(EMAIL, '', store);
  assert.equal(res.ok, false);
  if (!res.ok) {
    assert.match(res.error.message, /refresh token/);
    assert.doesNotMatch(res.error.message, /Could not save/);
  }
  assert.equal(store.writes, 0);
  assert.equal(store.data, null);
});

test('effective email: a just-completed sign-in wins over the disk cache', () => {
  assert.equal(effectiveGoogleEmail(EMAIL, null), EMAIL);
  assert.equal(effectiveGoogleEmail(EMAIL, 'old-cached@gmail.com'), EMAIL);
});

test('effective email: no active session falls back to the persisted cache', () => {
  assert.equal(effectiveGoogleEmail(null, EMAIL), EMAIL);
  assert.equal(effectiveGoogleEmail(null, null), null);
});

test('round trip: persist verified, active session set → signed in immediately, before any restart', () => {
  const store = fakeStore();
  const res = persistInteractiveSession(EMAIL, TOKEN, store);
  assert.equal(res.ok, true);
  // The IPC handler sets the in-memory active session on success; the
  // status read prefers it even while the disk read is still empty.
  assert.equal(effectiveGoogleEmail(EMAIL, null), EMAIL);
});

test('round trip: after a restart (active session gone) the verified disk cache still reports signed in', () => {
  const store = fakeStore();
  const res = persistInteractiveSession(EMAIL, TOKEN, store);
  assert.equal(res.ok, true);
  // Simulate a fresh launch: no active session, only the persisted read.
  assert.equal(effectiveGoogleEmail(null, store.read()?.email ?? null), EMAIL);
});
