# SSmart POS — native Swift app (phased)

Native SwiftUI rebuild of the Flutter admin app: same Firebase backend
(`ssmart-c6e43` RTDB), same Noir Graphite design (ASCII background,
pattern-in-cards, floating labelled pill, TOTAL SALE hero + 4
PERFORMANCE tiles + Quick work). Bundle id `com.ssmartpos (replaces Flutter)` so it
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
   iOS OAuth client registered for `com.ssmartpos (replaces Flutter)` (the
   Flutter client id is a CI secret for `com.ssmartpos`). Anonymous
   read-only preview remains, clearly labelled. No writes anywhere.
3. **Phase 3 (v0.3.0): Khata + Vendor read/write.**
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
4. **Phase 4 (this branch, v0.4.0): POS billing + print +
   expenses/closings/catalog.** Catalog search/add/edit (price,
   cost, stock, category, barcode; edit is ETag compare-and-swap
   merge), cart quantities, general items, discount, checkout with
   cash / online / khata split legs that must add to the bill
   (`payments` legs + `payment_method` single-or-`Split`, customer
   stamped; khata portion writes one sale-linked ledger entry, so
   the day engine counts it once), sale write server-verified under
   the Flutter `sale_tx` checkout-attempt claim, stock decrement
   per distinct product via ETag CAS clamped at 0 (attempted once,
   never double on retry; failures named, Flutter best-effort
   parity). Receipt preview with the exact `ss_mart_logo.png`
   asset copied byte-identical and the bill header/footer text
   unchanged; print on shop computer via the `print_requests`
   relay with real status polling, AirPrint PDF, share PDF/text/
   ESC-POS `.bin`, ESC/POS bytes ported from
   `usb_receipt_builder.dart` (80mm default, 58mm option) plus
   network-printer (IP:9100) send. Expenses add/list/search/edit/
   delete with today's-vs-yesterday's cash prompt, cash movements
   (deposit/withdrawal/owner draw, pool + cash source prompts),
   daily closing entry (counted cash + typed online, newest record
   wins) and drawer/saved-cash corrections, bills history
   search + reprint/share. All writes exact-key server-verified or
   durable outbox Pending with the same key/attempt id, counted in
   figures with amber Pending, Possible-duplicate hold on flush
   for expenses/movements/corrections. Unit tests
   (`Tests/PosCoreTests`, mocks only) cover catalog parse/search,
   split-leg validation, sale/khata-leg/print-request schemas,
   split day-engine counting, receipt text + ESC/POS bytes, money
   row schemas, transactions search, duplicates, outbox kinds.
   Known gaps vs Flutter: iOS cannot drive the shop USB-B printer
   directly (no USB host printing) — shop-computer relay is the
   thermal route; no barcode camera scan, no shelf-label printing,
   no WhatsApp receipt, no product delete, no counted-pile entry,
   no manual closing-sale, REST polling instead of live listeners,
   Google sign-in still blocked on an iOS OAuth client.
5. **Phase 5 (v0.5.0): parity audit + remaining feasible core.**
   Full matrix + cutover checklist in `docs/PARITY.md` — **no
   cutover**, Flutter stays live. Ask local rule entries with
   Confirm card (loan/wasool/bill/pay/kharcha/sold, Roman Urdu,
   duplicate guard, learned aliases), reports + search by words
   (scoped ports, range/method stated, never invented), Settings
   hub, background designs picker (full 153-entry catalogue port,
   same ids/fields/inks as Flutter) + pattern-in-cards toggle,
   allowed accounts + access requests (owner-only, verified;
   same Firebase Console node-rules gate as Flutter), backup
   export (same 13-node JSON) + import **preview only** (restore
   deliberately not built), photo khata via on-device Vision OCR
   + manual paste with the same review rules (handwriting OCR is
   weak — every line checked before Confirm; cloud vision is a
   named blocker, not faked), items to bring, setup checklist,
   licensing state explanation (activation not ported, no gate
   faked), speed timings, help/easy guide. Entry pill now opens
   Ask (batch paste + photo inside). Unit tests
   (`Tests/Phase5CoreTests`, mocks only) cover the parser,
   reports/search gates, catalogue parity/determinism, backup
   preview, items, access, photo lines, timings, checklist.
   Blockers named in the matrix: Google sign-in/Drive (iOS OAuth
   client), cloud AI keys, licensing port, USB printer on iOS.

## Build

CI: `.github/workflows/swift-ios-build.yml` (branch/manual only —
never on `v*` release tags, so it cannot interfere with Flutter
releases). XcodeGen generates the project; unsigned IPA artifact for
SideStore/LiveContainer sideload, same route as the Flutter IPA.

Local (Mac): `brew install xcodegen && cd swift_admin_app && xcodegen && open SSmartSwift.xcodeproj`
