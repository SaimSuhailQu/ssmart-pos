// Tests for src/core/allowedAdmins.ts: the owner-managed allowlist of
// Google accounts that may sign in to the shop. Run with: npm test
// (node --test).
//
// The decisions under test:
//   - The owner always passes, even when the list cannot be read.
//   - Anyone else passes only on a positive read; a failed read fails
//     closed for them.
//   - Emails normalize (trim + lowercase) and encode ('.' -> ',') the
//     same way the phone app does, so both sides agree on the key.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  OWNER_EMAIL,
  ALLOWED_ADMINS_NODE,
  normalizeAdminEmail,
  encodeAdminEmailKey,
  isOwnerAdminEmail,
  fetchAllowedAdminEntry,
  resolveAdminAccess,
} from '../src/core/allowedAdmins.ts';

const DB_URL = 'https://ssmart-c6e43-default-rtdb.firebaseio.com';
const TOKEN = 'fake-id-token';

function entryUrl(email: string): string {
  return `${DB_URL}/${ALLOWED_ADMINS_NODE}/${encodeURIComponent(encodeAdminEmailKey(email))}.json?auth=${encodeURIComponent(TOKEN)}`;
}

test('normalize + encode agree with the phone app', () => {
  assert.equal(normalizeAdminEmail('  Test.User@GMail.com '), 'test.user@gmail.com');
  assert.equal(encodeAdminEmailKey('Test.User@GMail.com'), 'test,user@gmail,com');
  assert.equal(encodeAdminEmailKey('plain@gmail.com'), 'plain@gmail,com');
});

test('owner email is recognized case-insensitively', () => {
  assert.equal(isOwnerAdminEmail(OWNER_EMAIL), true);
  assert.equal(isOwnerAdminEmail('  SAIM.SUHAIL.5@GMAIL.COM '), true);
  assert.equal(isOwnerAdminEmail('friend@gmail.com'), false);
  assert.equal(isOwnerAdminEmail(null), false);
  assert.equal(isOwnerAdminEmail(undefined), false);
});

test('decision matrix: owner always in; others only on a positive read', () => {
  // Owner: passes on every read outcome, including a failed read.
  assert.equal(resolveAdminAccess(OWNER_EMAIL, 'allowed'), true);
  assert.equal(resolveAdminAccess(OWNER_EMAIL, 'not-allowed'), true);
  assert.equal(resolveAdminAccess(OWNER_EMAIL, 'unknown'), true);
  // Non-owner: only a positive read passes.
  assert.equal(resolveAdminAccess('friend@gmail.com', 'allowed'), true);
  assert.equal(resolveAdminAccess('friend@gmail.com', 'not-allowed'), false);
  // A failed read fails closed for a non-owner.
  assert.equal(resolveAdminAccess('friend@gmail.com', 'unknown'), false);
});

test('fetchAllowedAdminEntry: entry present -> allowed, absent -> not-allowed', async () => {
  const seen: string[] = [];
  const fakeFetch = async (url: string): Promise<Response> => {
    seen.push(url);
    return new Response(JSON.stringify({ email: 'friend@gmail.com' }), { status: 200 });
  };
  const read = await fetchAllowedAdminEntry({
    databaseUrl: DB_URL,
    idToken: TOKEN,
    email: 'Friend@Gmail.com',
    fetchFn: fakeFetch as typeof fetch,
  });
  assert.equal(read, 'allowed');
  assert.deepEqual(seen, [entryUrl('friend@gmail.com')]);

  const nullFetch = async (): Promise<Response> =>
    new Response('null', { status: 200 });
  const absent = await fetchAllowedAdminEntry({
    databaseUrl: DB_URL,
    idToken: TOKEN,
    email: 'stranger@gmail.com',
    fetchFn: nullFetch as typeof fetch,
  });
  assert.equal(absent, 'not-allowed');
});

test('fetchAllowedAdminEntry: network failure or non-200 -> unknown', async () => {
  const throwingFetch = async (): Promise<Response> => {
    throw new Error('offline');
  };
  assert.equal(
    await fetchAllowedAdminEntry({
      databaseUrl: DB_URL,
      idToken: TOKEN,
      email: 'friend@gmail.com',
      fetchFn: throwingFetch as typeof fetch,
    }),
    'unknown',
  );

  const forbiddenFetch = async (): Promise<Response> =>
    new Response('Forbidden', { status: 403 });
  assert.equal(
    await fetchAllowedAdminEntry({
      databaseUrl: DB_URL,
      idToken: TOKEN,
      email: 'friend@gmail.com',
      fetchFn: forbiddenFetch as typeof fetch,
    }),
    'unknown',
  );
});

test('fetchAllowedAdminEntry: a hanging read aborts at the timeout', async () => {
  const hangingFetch = (_url: string, init?: { signal?: AbortSignal }): Promise<Response> =>
    new Promise((_resolve, reject) => {
      init?.signal?.addEventListener('abort', () =>
        reject(new Error('aborted')),
      );
    });
  const read = await fetchAllowedAdminEntry({
    databaseUrl: DB_URL,
    idToken: TOKEN,
    email: 'friend@gmail.com',
    timeoutMs: 20,
    fetchFn: hangingFetch as typeof fetch,
  });
  assert.equal(read, 'unknown');
});
