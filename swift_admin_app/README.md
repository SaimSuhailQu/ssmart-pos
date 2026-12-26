# SSmart POS — native Swift app (phased)

Native SwiftUI rebuild of the Flutter admin app: same Firebase backend
(`ssmart-c6e43` RTDB), same Noir Graphite design (ASCII background,
pattern-in-cards, floating labelled pill, TOTAL SALE hero + 4
PERFORMANCE tiles + Quick work). Bundle id `com.ssmartpos.swift` so it
installs **beside** the Flutter app (`com.ssmartpos`) during the
migration — the Flutter app stays the shop's live app until the Swift
app is device-proven phase by phase.

## Phases

1. **Phase 1: shell + read-only dashboard.**
   XcodeGen project, design system, ASCII wave background, floating
   pill (Bill / Entry / Khata / Kharcha / Vendor), dashboard hero +
   tiles + Quick work, live read-only figures from the same RTDB
   `sales` node (anonymous Identity Toolkit + REST, the connector's
   proven read path). Hero shows **bills today** split cash / online /
   udhaar and is labelled Preview — it is NOT the unified day model
   yet (no unbilled/wasool/closing math), so it must not be read as
   the Flutter TOTAL SALE until Phase 2 ports the day engine.
   No writes anywhere.
2. **Phase 2 (v0.2.0): unified day engine + owner gate.**
   `DayEngine.swift` ports `DayAccounting.fromParts` /
   `computeDayAccounting` / `summarizeDailyCash` pool chain /
   `dashboardDayTotals` / history verbatim (totalSale =
   effectiveCash + effectiveOnline + udhaarBills; wasool today/older;
   today/saved/online outflows; closing/opening; monthly reset).
   Golden fixtures in `Tests/DayEngineTests` (CI `swift test`):
   Dec 7 sale 28,330 / closing 16,810 / online 14,400; Dec 8 sale
   27,770 / closing 22,320 / online 17,400. Live read of the same
   RTDB nodes (sales, expenses, purchase_orders, customer_khata +
   tombstones, daily_closings, daily_cash_adjustments,
   cash_movements), 45s REST re-read + pull-to-refresh (listeners
   land with the Firebase SDK). Hero is the real TOTAL SALE with
   breakdown/of-which/inflow/outflow lines; 4 PERFORMANCE tiles;
   daily statement (opening, drawer + pile, closing cash/online);
   30-day Total Sale history, tap a day to see its statement.
   Sign-in: real Firebase email+password with owner/`allowed_admins`
   allowlist. **Google sign-in is blocked, not faked**: it needs an
   iOS OAuth client registered for `com.ssmartpos.swift` (the
   Flutter client id is a CI secret for `com.ssmartpos`). Anonymous
   read-only preview remains, clearly labelled. No writes anywhere.
3. **Phase 3 (this branch, v0.3.0): Khata + Vendor read/write.**
   Khata list/search/detail (customers + quick ledgers merged,
   ledger-computed balances, tombstone/dedupe rules), add udhaar
   (goods, no cash moves) / cash loan (today's vs previous cash, or
   online) / wasool (Cash/Online + today's/older credit, never a
   silent default), batch paste `Name, Amount[, Date[, Note]]`
   with preview, name picks (unknown never guessed, new quick
   khata offered), duplicate flags (never skipped), wasool batch
   selectors, per-row outcomes and same-key retry. Vendor
   list/detail (billed/paid/due), add bill, add payment (today's
   cash / previous cash / online), new vendor + first bill,
   edit/delete bills+payments and khata entries inside the
   30-minute grace window. Writes are exact-key RTDB REST,
   proven by a fresh re-read of that key; vendor PO mutations are
   ETag compare-and-swap so a stale copy cannot wipe history.
   Offline/unproven writes go to a durable outbox (same key/id on
   retry, counted in shown figures with an amber Pending marker,
   Possible-duplicate flag on flush with Send anyway / Discard).
   Writes require the signed-in owner/allowed session; the
   anonymous preview is read-only and never writes. Unit tests
   (`Tests/LedgerCoreTests`, mocks only) cover quick-key identity,
   balances/tombstones, batch parsing/resolution, duplicates, PO
   mutations and outbox durability.
   Known gaps vs Flutter: no admin-password path for >30-minute
   edits (pointed to Flutter), sale-linked khata edit/delete
   refused (bill sync is Phase 4), no Items-mode/catalog udhaar,
   no promote-quick / WhatsApp receipt / photo khata / vendor
   bulk import, batch aliases are local-only (not the Flutter
   brain memory), REST polling instead of live listeners.
4. **Phase 4: POS billing + print** (catalog, checkout, receipt —
   bill logo unchanged), expenses/closings.
5. **Phase 5: parity audit + cutover decision** (brain/Ask, photo
   khata, backup) — only then replace the Flutter app.

## Build

CI: `.github/workflows/swift-ios-build.yml` (branch/manual only —
never on `v*` release tags, so it cannot interfere with Flutter
releases). XcodeGen generates the project; unsigned IPA artifact for
SideStore/LiveContainer sideload, same route as the Flutter IPA.

Local (Mac): `brew install xcodegen && cd swift_admin_app && xcodegen && open SSmartSwift.xcodeproj`
