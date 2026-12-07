// Google OAuth token-endpoint requests — pure, no Electron.
// (v2.7.95)
//
// Background: the laptop sign-in failed with
// `Token exchange failed (400): {"error":"invalid_request",
// "error_description":"client_secret is missing."}`.
// `exchangeCode()` sent only code + client_id + redirect_uri +
// grant_type. This Console OAuth client requires a client_secret at
// the token endpoint, so the exchange never succeeded — the browser
// page saying "Signed in" only means Google issued a code. Before
// v2.7.90 the failure was swallowed silently; v2.7.90 fixed the
// persistence half (a real flaw), but the exchange was the blocker.
//
// The refresh grant needs the secret too, or silent re-auth fails
// the same way once a session exists.
//
// What is covered here: the exact token-endpoint bodies for both
// grants, and the secret resolver (build-time import.meta.env, same
// pattern as resolveGoogleClientId, plus the SSPOS_GOOGLE_OAUTH_
// CLIENT_SECRET runtime fallback). The BrowserWindow/loopback flow
// itself is untestable under plain node (googleAuth.ts imports
// Electron); the wiring in googleAuth.ts is pinned by source
// assertions in tests/googleTokenRequest.test.ts and by the strict
// typecheck. Run with: npm test (node --test, no extra dependencies)

/** Resolve the OAuth client secret from build-time or runtime config. */
export function resolveGoogleClientSecret(): string | null {
  try {
    const vite = (import.meta as unknown as { env?: Record<string, string> }).env
      ?.VITE_GOOGLE_OAUTH_CLIENT_SECRET;
    if (vite && vite.length > 0) return vite;
  } catch {
    /* not bundled with vite env */
  }
  const env = process.env.SSPOS_GOOGLE_OAUTH_CLIENT_SECRET;
  return env && env.length > 0 ? env : null;
}

export interface TokenExchangeParams {
  clientId: string;
  clientSecret: string;
  code: string;
  redirectUri: string;
}

/** Body for the authorization_code grant (interactive sign-in). */
export function buildTokenExchangeBody(params: TokenExchangeParams): URLSearchParams {
  return new URLSearchParams({
    code: params.code,
    client_id: params.clientId,
    client_secret: params.clientSecret,
    redirect_uri: params.redirectUri,
    grant_type: 'authorization_code',
  });
}

export interface TokenRefreshParams {
  clientId: string;
  clientSecret: string;
  refreshToken: string;
}

/** Body for the refresh_token grant (silent re-auth). */
export function buildTokenRefreshBody(params: TokenRefreshParams): URLSearchParams {
  return new URLSearchParams({
    client_id: params.clientId,
    client_secret: params.clientSecret,
    grant_type: 'refresh_token',
    refresh_token: params.refreshToken,
  });
}
