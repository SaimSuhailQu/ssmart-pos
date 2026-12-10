// Owner-managed allowlist of Google accounts that may sign in to the
// shop — the desktop half of the same list the phone app manages in
// Settings > Allowed accounts.
//
// The list lives in Realtime Database at `allowed_admins/<key>`, where
// <key> is the normalized email with `.` replaced by `,` (periods are
// illegal in RTDB keys; this is the Firebase-documented email
// allowlist convention, and the rules file reverses it with
// `replace('.', ',')`). The owner is always allowed by the hardcoded
// email below, even when the list cannot be read — the owner can never
// be locked out of his own shop by this list.
//
// Pure decisions, no Electron: the REST read takes an injected fetch
// so tests can fake it. The interactive sign-in and the sync identity
// check both go through here; neither may complete for an account
// that is not on the list.

/** Hardcoded owner: always allowed, even when the list is unreadable. */
export const OWNER_EMAIL = 'saim.suhail.5@gmail.com';

/** RTDB node holding the allowed-admin list. */
export const ALLOWED_ADMINS_NODE = 'allowed_admins';

/** Fallback database URL when the build has no VITE_FIREBASE_DATABASE_URL. */
export const DEFAULT_DATABASE_URL =
  'https://ssmart-c6e43-default-rtdb.firebaseio.com';

/** Normalize an email for allowlist comparison and storage. */
export function normalizeAdminEmail(email: string): string {
  return email.trim().toLowerCase();
}

/** Encode a normalized email as an RTDB key (`.` → `,`). Injective
 * over valid emails: `,` never appears in a valid addr-spec. */
export function encodeAdminEmailKey(email: string): string {
  return normalizeAdminEmail(email).replace(/\./g, ',');
}

/** True for the hardcoded owner email. */
export function isOwnerAdminEmail(
  email: string | null | undefined,
): boolean {
  return email != null && normalizeAdminEmail(email) === OWNER_EMAIL;
}

/** Resolve the RTDB database URL from the build config, falling back
 * to the known project URL. */
export function resolveDatabaseUrl(): string {
  try {
    const fromEnv = (import.meta as unknown as { env?: Record<string, string> })
      ?.env?.VITE_FIREBASE_DATABASE_URL;
    if (fromEnv && fromEnv.length > 10) return fromEnv;
  } catch {
    /* plain node (tests): import.meta.env does not exist */
  }
  return DEFAULT_DATABASE_URL;
}

export type AllowedAdminRead = 'allowed' | 'not-allowed' | 'unknown';

/**
 * Read one allowlist entry over the RTDB REST API, authenticated with
 * a Firebase ID token (`?auth=`). The caller must already hold a fresh
 * id_token (interactive sign-in just exchanged one; silent re-auth
 * just refreshed one) — no Firebase JS SDK session is needed.
 *
 * - 'allowed': the entry exists.
 * - 'not-allowed': the read succeeded and there is no entry.
 * - 'unknown': the read itself failed (offline, timeout, non-200) —
 *   the caller must fail closed for non-owners and let the owner
 *   through (see resolveAdminAccess).
 */
export async function fetchAllowedAdminEntry(opts: {
  databaseUrl: string;
  idToken: string;
  email: string;
  timeoutMs?: number;
  fetchFn?: typeof fetch;
}): Promise<AllowedAdminRead> {
  const { databaseUrl, idToken, email } = opts;
  const timeoutMs = opts.timeoutMs ?? 8000;
  const doFetch = opts.fetchFn ?? fetch;
  const key = encodeAdminEmailKey(email);
  const url =
    `${databaseUrl.replace(/\/$/, '')}/${ALLOWED_ADMINS_NODE}/${encodeURIComponent(key)}.json` +
    `?auth=${encodeURIComponent(idToken)}`;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const res = await doFetch(url, { signal: controller.signal });
    if (!res.ok) return 'unknown';
    const data: unknown = await res.json();
    return data !== null && data !== undefined ? 'allowed' : 'not-allowed';
  } catch {
    return 'unknown';
  } finally {
    clearTimeout(timer);
  }
}

/**
 * The sign-in decision. The owner always passes — even when the list
 * could not be read. Anyone else passes only on a positive read; a
 * failed read fails closed for them.
 */
export function resolveAdminAccess(
  email: string,
  read: AllowedAdminRead,
): boolean {
  if (isOwnerAdminEmail(email)) return true;
  return read === 'allowed';
}
