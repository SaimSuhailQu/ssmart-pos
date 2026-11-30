# SSmart POS — Business Rules (normative)

One document both platforms implement. When the phone (Flutter/Dart) and
the laptop (Electron/TypeScript) disagree, this file decides — fix the
code, not the file. Every rule change lands in BOTH codebases AND in
both test suites with identical vectors (see §7).

## 1. Money

- Money is stored as floating-point (`REAL` / Dart `double`) in the live
  database today. Display formatting is screens-only: one formatter per
  platform, never stored formatting.
- The integer-paisa migration (`src/main/db/moneyMigration.ts`, 19
  columns, VACUUM INTO `.paisa-backup-*` first, zero-drift verification)
  is built and passes its scratch-DB test, but is NOT run: no app code
  reads the `_minor` columns yet, and there is no in-app trigger for
  `runMoneyMigration()`. Running the migration alone would add dormant
  columns and fix nothing. The code switch (dual-write, then read from
  `_minor`, then drop `REAL`) is a separate, gated project — live-DB
  rule: verified backup + quiet shop window + explicit go-ahead.
- Until then: never compare money with `==` after arithmetic; round at
  display, and treat sub-paisa noise as a display artifact, not a bug.

## 2. Sync ordering (customers — the proven failure area)

- Cloud-first: fresh cloud read before every push; ingest before push
  in every cycle. A stale device must never overwrite a newer row.
- Stamps: cloud `updated_at` is Firebase SERVER time — desktop push
  writes `serverTimestamp()`, phone writes `ServerValue.timestamp`.
  Local SQLite stamps are device-clock time and are NEVER trusted
  after a round-trip: after a push, the desktop re-reads the cloud row
  and adopts its server stamp (`setCustomerUpdatedAt`).
- Comparisons are tie-tolerant in both directions:
  `shouldApplyCloudCustomer` = cloud >= local,
  `shouldPushCustomerRow` = local >= cloud (both in
  `src/core/customerSync.ts`, unit-tested).
- Content convergence: the push hash IGNORES `updated_at`
  (`withoutUpdatedAt`), so a stamp change alone never re-triggers a
  push, and a server-timestamp sentinel in flight hashes equal to the
  resolved number.
- Deletes are tombstones (`deleted_customers`,
  `deleted_khata_entries`): a delete propagates; a stale device never
  resurrects a deleted row (Jane Smith, v2.6.11).
- Phones are never identity: placeholder numbers ("0", all-zero) must
  never merge customers (`isRealCustomerPhone`: ≥7 significant digits
  AND ≥3 non-zero). Matching is by key first, real phone only as a
  fallback.
- The two-device simulation (`tests/syncSimulation.test.ts`) encodes
  these rules: sequential edits converge, stale writers lose, a fast
  device clock cannot win, deletes propagate. Any change to the merge
  helpers must keep it green.

## 3. Khata (credit ledger)

- Khata dialog: Give Loan (Udhaar) is the default, on the left;
  Wasool on the right; the confirm button reads "Confirm Udhaar" in
  red until Wasool is tapped.
- A Khata SALE with a picked customer creates the ledger entry; a
  Khata sale with NO picked customer is refused (gate), and a failed
  ledger write surfaces an error instead of a silent sale.
- Cash movement: a credit loan created by a SALE moves NO cash.
  A MANUAL cash loan (Udhaar entry) deducts from today's drawer
  instantly. Wasool (cash) adds to today's drawer. Non-cash methods
  move no drawer cash. (`khataEntryMovesCash` — mirrored both
  platforms.)
- Sale-linked credit loans never count in Daily Cash; manual entries
  with a Credit/Loan marker DO count (the v2.6.7 desktop bug: they
  were silently dropped).

## 4. Daily Cash

- A day is the first 10 characters of the timestamp (`YYYY-MM-DD`);
  never re-parse with `Date`. Opening cash = net of ALL earlier days;
  closing = opening + today's events; tomorrow's opening = today's
  closing. "Today's cash means the cash from today's sale."
- Cash in: cash sales (split payments count the CASH part only).
  Khata Wasool in, manual cash Udhaar out — cash method only.
- Vendor payments out: `Cash` deducts from today's drawer;
  `Cash (Tomorrow)` buckets to TOMORROW's Daily Cash (stored verbatim
  as the payment method; `paid_amount` updates immediately either
  way); `Online` has no drawer effect.
- Expenses out (cash). Corrections ONLY through
  `daily_cash_adjustments` (requires the Firebase rules that include
  that node). The counted Daily Closing figure is shown for
  comparison only — it never overrides the computed figure.
- Fresh start (reset, v2.7.2): ONE object at `daily_cash_reset`
  (`effectiveDate` 'YYYY-MM-DD', `createdAt`, `createdBy`,
  `previousBalance` audit-only). Days BEFORE the reset date compute
  exactly as before (history preserved, original numbers); days
  ON/AFTER it build their opening ONLY from events dated on/after
  the reset date, so the reset day opens at 0. Late entries for
  pre-reset days never enter a post-reset opening. Removing the
  node restores the old computation exactly. Nothing is ever
  deleted. The dashboard closing card shows the reset baseline day
  once the reset date arrives and no post-reset activity exists
  yet — never a pre-reset negative closing as "today". Requires
  the Firebase rules line for `daily_cash_reset` (same owner-UID
  pattern as the corrections node) before a reset can be SAVED;
  reading degrades to "no reset".
- Implementations: `lib/models/daily_cash.dart` (phone) and
  `src/utils/dailyCash.ts` (desktop). Their test suites carry the
  same vectors; keep them in lockstep. Reset vectors:
  `flutter_admin_app/test/daily_cash_test.dart` ("daily cash
  reset") ↔ `tests/dailyCash.test.ts` ("fresh-start reset").

## 5. Backup & restore

- Drive backups live ONLY in the app's `appDataFolder` (the app can
  see only files it created). Owner-only, never in test mode.
- Phone: one-tap manual backup + automatic backup (90s after every
  sale, debounced; once per day on first run). Silent auto-backup
  only works AFTER one manual backup granted the Drive permission;
  silent failures are recorded, never shown as prompts.
- Desktop: daily backup of the newest local backup file after the
  daily closing flow. Newest 30 remote snapshots kept, on both
  platforms (pure `selectDriveFilesToDelete` / prune logic, tested).
- A backup with ANY failed node fails outright (no partial backups).
  The uploaded payload embeds `trigger` + `changes_since_last`
  (git-style history, newest 50 entries, manifest advances only
  after a successful upload).
- Restore: the phone restores from a Drive snapshot (safety backup
  first, allowlist-filtered writes to the real namespace). The
  desktop restores a SQLite file from the in-app Backups dialog
  (pre-restore safety backup + atomic swap + relaunch).
- A backup you cannot restore from is not a backup: every backup
  feature ships with its restore path tested (see
  `docs/RESTORE_DRILL.md`).

## 6. Licensing & identity

- Tier order: offline Ed25519 product key → Firebase device-code
  flow → 14-day trial → 3-day post-trial grace → lockout.
- Device binding uses a hardened fingerprint (Windows MachineGuid /
  macOS IOPlatformUUID / Linux machine-id → SHA-256), enforced
  server-side at `licenses/<fingerprint>`. NEVER a MAC address
  (spoofable, changes with dongles/VPNs).
- Cloud access: the OWNER's Google identity only. The database rules
  admit the uid in `tenantOwners/master` to the master nodes; the
  owner's phone claims that node on sign-in (first write wins). The
  laptop signs in with the same Gmail. Anonymous identities are
  denied by the rules and exist only as a degraded fallback so the
  shop keeps running locally. See `docs/SECURITY_AND_ACCESS.md`.

## 7. Cross-platform rule

- No rule lives in one codebase only. A fix or feature touching
  money, khata, Daily Cash, sync, backup, or licensing is implemented
  on BOTH platforms in the same release, with the same test vectors.
- The shared vectors live in: `tests/dailyCash.test.ts` ↔
  `flutter_admin_app/test/daily_cash_test.dart`,
  `tests/customerSync.test.ts` + `tests/syncSimulation.test.ts` ↔
  the phone's merge paths, `tests/cloudBackup.test.ts` ↔
  `flutter_admin_app/test/drive_backup_test.dart`.
- Drift between platforms is a bug, even when both sides "work".
