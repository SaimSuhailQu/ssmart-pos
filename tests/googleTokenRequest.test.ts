// Google OAuth client-secret fix (v2.7.95) — pure, no Electron.
//
// Background: the laptop sign-in failed with
// `Token exchange failed (400): {"error":"invalid_request",
// "error_description":"client_secret is missing."}`.
// exchangeCode() sent only code + client_id + redirect_uri +
// grant_type — no client_secret anywhere in code or build, and this
// Console OAuth client requires one at the token endpoint. The
// browser page saying "Signed in" only means Google issued a code;
// the exchange never succeeded. The refresh grant needs the secret
// too, or silent re-auth fails the same way.
//
// What is covered here: both token-endpoint bodies (they must carry
// client_secret), the secret resolver, and source assertions pinning
// the googleAuth.ts wiring (that file imports Electron, so it cannot
// run under plain node — same precedent as checkoutPrintAsync).
// The values below are obvious fakes, never real credentials.
// Run with: npm test (node --test, no extra dependencies)

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  buildTokenExchangeBody,
  buildTokenRefreshBody,
  resolveGoogleClientSecret,
} from '../src/core/googleTokenRequest';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (rel: string) => readFileSync(path.join(root, rel), 'utf8');

const FAKE_ID = 'fake-client-id.apps.googleusercontent.com';
const FAKE_SECRET = 'fake-client-secret-value';
const FAKE_CODE = 'fake-auth-code';
const FAKE_REDIRECT = 'http://127.0.0.1:51234/callback';
const FAKE_REFRESH = 'fake-refresh-token-value';

test('token exchange body includes client_secret and every required field', () => {
  const body = buildTokenExchangeBody({
    clientId: FAKE_ID,
    clientSecret: FAKE_SECRET,
    code: FAKE_CODE,
    redirectUri: FAKE_REDIRECT,
  });
  assert.equal(body.get('client_secret'), FAKE_SECRET);
  assert.equal(body.get('client_id'), FAKE_ID);
  assert.equal(body.get('code'), FAKE_CODE);
  assert.equal(body.get('redirect_uri'), FAKE_REDIRECT);
  assert.equal(body.get('grant_type'), 'authorization_code');
});

test('token refresh body includes client_secret and every required field', () => {
  const body = buildTokenRefreshBody({
    clientId: FAKE_ID,
    clientSecret: FAKE_SECRET,
    refreshToken: FAKE_REFRESH,
  });
  assert.equal(body.get('client_secret'), FAKE_SECRET);
  assert.equal(body.get('client_id'), FAKE_ID);
  assert.equal(body.get('refresh_token'), FAKE_REFRESH);
  assert.equal(body.get('grant_type'), 'refresh_token');
});

test('secret resolver reads the runtime fallback and returns null when absent', () => {
  const saved = process.env.SSPOS_GOOGLE_OAUTH_CLIENT_SECRET;
  try {
    delete process.env.SSPOS_GOOGLE_OAUTH_CLIENT_SECRET;
    assert.equal(resolveGoogleClientSecret(), null);
    process.env.SSPOS_GOOGLE_OAUTH_CLIENT_SECRET = FAKE_SECRET;
    assert.equal(resolveGoogleClientSecret(), FAKE_SECRET);
    process.env.SSPOS_GOOGLE_OAUTH_CLIENT_SECRET = '';
    assert.equal(resolveGoogleClientSecret(), null);
  } finally {
    if (saved === undefined) delete process.env.SSPOS_GOOGLE_OAUTH_CLIENT_SECRET;
    else process.env.SSPOS_GOOGLE_OAUTH_CLIENT_SECRET = saved;
  }
});

test('googleAuth wiring: both token calls send the secret, absence fails plainly', () => {
  const auth = read('src/main/licensing/googleAuth.ts');
  // exchangeCode takes the secret and builds its body through the pure builder.
  assert.ok(auth.includes('async function exchangeCode(\n  clientId: string,\n  clientSecret: string,'), 'exchangeCode must take clientSecret');
  assert.ok(auth.includes('buildTokenExchangeBody({ clientId, clientSecret, code, redirectUri })'), 'exchangeCode must build its body with the secret');
  assert.ok(auth.includes('await exchangeCode(clientId, clientSecret, code, redirectUri)'), 'googleSignIn must pass the secret to the exchange');
  // refreshIdToken takes the secret and silent auth passes it.
  assert.ok(auth.includes('async function refreshIdToken(\n  clientId: string,\n  clientSecret: string,'), 'refreshIdToken must take clientSecret');
  assert.ok(auth.includes('buildTokenRefreshBody({ clientId, clientSecret, refreshToken })'), 'refreshIdToken must build its body with the secret');
  assert.ok(auth.includes('await refreshIdToken(clientId, clientSecret, stored.refreshToken)'), 'googleSilentAuth must pass the secret to the refresh');
  // Absent secret: plain error in the interactive flow, skip (not a doomed request) in the silent flow.
  assert.ok(auth.includes('missing OAuth client secret'), 'a build without the secret must name it');
  assert.ok(auth.includes('google silent auth skipped (missing OAuth client secret)'), 'silent auth must skip plainly without the secret');
  // No token call may still build a body without the secret.
  assert.ok(!auth.includes("grant_type: 'authorization_code',\n  })"), 'no inline exchange body without client_secret may remain');
  assert.ok(!auth.includes("grant_type: 'refresh_token',\n    refresh_token: refreshToken,\n  })"), 'no inline refresh body without client_secret may remain');
});

test('build workflow passes the client secret into the desktop builds', () => {
  const workflow = read('.github/workflows/build.yml');
  assert.ok(
    workflow.includes("VITE_GOOGLE_OAUTH_CLIENT_SECRET=${{ secrets['VITE_GOOGLE_OAUTH_CLIENT_SECRET'] }}"),
    'build.yml must inject VITE_GOOGLE_OAUTH_CLIENT_SECRET into the .env step',
  );
});
