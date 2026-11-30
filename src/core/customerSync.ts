// Pure helpers for cloud-first customer sync (v2.6.11).
//
// The rule the user set: the local database is always updated FROM the
// cloud first, and local changes are always pushed TO the cloud — on every
// platform. These helpers are the decision core of that rule, extracted so
// they can run without Firebase or Electron:
//
// 1. A stale device must never overwrite a newer cloud row. Every customer
//    row carries `updated_at`. LOCAL stamps are device-clock time; CLOUD
//    stamps are Firebase server time (v2.7.0: the desktop push writes
//    `serverTimestamp()` and the phone writes `ServerValue.timestamp`,
//    so the stamp a device's clock produced never decides an ordering
//    after the first round-trip — ingest adopts the cloud stamp). The
//    cloud row wins when it is newer, the local row wins when it is
//    newer, and equal timestamps converge through the content-hash
//    comparison in the sync pass (the hash IGNORES `updated_at`, so a
//    stamp change alone never re-triggers a push).
// 2. A phone number is never an identity. Placeholder numbers ("0", "00",
//    "0300000000") are what the app stores when no real number is known,
//    so matching rows by phone merged unrelated customers into one row.
//    Only a real-looking number may be used to match an existing row.

/** True when `phone` looks like a real dialable number, not a placeholder. */
export function isRealCustomerPhone(phone: string | null | undefined): boolean {
  if (!phone) return false;
  const digits = phone.replace(/\D/g, '');
  const significant = digits.replace(/^0+/, '');
  // A real number has several meaningful digits. Placeholders are a short
  // code ("0", "0300") or a trunk prefix followed by zeros
  // ("0300000000"). Erring strict is safe: a rejected number only loses
  // the phone-match dedupe fallback, while a false match merges two
  // different customers into one row.
  return significant.length >= 7 && significant.replace(/0/g, '').length >= 3;
}

/** Cloud `updated_at` values arrive as numbers, numeric strings, or junk. */
export function parseCloudUpdatedAt(value: unknown): number {
  const n = typeof value === 'number' ? value : Number(value);
  return Number.isFinite(n) && n > 0 ? Math.floor(n) : 0;
}

/**
 * Should a cloud customer row overwrite the local row?
 * Cloud wins on a tie (equal timestamps mean identical content in
 * practice, and the upsert is idempotent), local wins when strictly newer.
 */
export function shouldApplyCloudCustomer(
  localUpdatedAt: number | undefined,
  cloudUpdatedAt: number | undefined,
): boolean {
  return (cloudUpdatedAt ?? 0) >= (localUpdatedAt ?? 0);
}

/** Should a local customer row be pushed over the cloud row? */
export function shouldPushCustomerRow(
  localUpdatedAt: number | undefined,
  cloudUpdatedAt: number | undefined,
): boolean {
  return (localUpdatedAt ?? 0) >= (cloudUpdatedAt ?? 0);
}

/**
 * Shallow copy of a customer row WITHOUT its `updated_at` stamp, for
 * content hashing. The stamp is server time on the cloud side and
 * device time locally (and a server-timestamp sentinel while a push
 * is in flight), so including it would make equal content hash
 * differently and re-trigger a push on every cycle.
 */
export function withoutUpdatedAt(
  row: Record<string, unknown>,
): Record<string, unknown> {
  const copy = { ...row };
  delete copy.updated_at;
  return copy;
}
