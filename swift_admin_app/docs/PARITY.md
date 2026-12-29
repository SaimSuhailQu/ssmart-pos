# SSmart POS — Flutter vs Swift parity matrix (v1.6.0)

Audit: 2026-12-29. Flutter = `flutter_admin_app` v2.7.235.
Swift = v1.6.0 (28), bundle `com.ssmartpos` (replaces Flutter),
same Firebase backend, same day engine and write rules.
Every feasible Flutter feature/gesture found in the audit is
implemented below. The only named blocker is hardware/OS.

Status: **Done** = in Swift · **Blocker** = outside this codebase.

## Gestures

| Gesture | Swift |
|---|---|
| Pull-to-refresh (dashboard/khata/kharcha/bill/catalog/vendor) | Done |
| Hero long-press → Sale history | Done |
| Left-edge swipe-back (iPhone style, no Home buttons) | Done |
| Pinch zoom vendor bill photo | Done |
| Swipe-left delete: kharcha, catalog, vendor account, khata entry | Done (confirm first, server-verified) |
| Long-press Online/Offline tile → cash detail sheet, swipe day, drag-dismiss | Done |
| Long-press transaction → details + context menu | Done |
| Long-press catalog item → selection / bulk edit | Done |
| Long-press Brain card → hide (persisted, show again) | Done |
| Vendor four-tab horizontal swipe | Done |

## Pages and features

| Area | Swift status |
|---|---|
| Dashboard: TOTAL SALE hero, 4 PERFORMANCE tiles, histogram, Quick work, account row top, no footer, pill Bill/Entry/Khata/Kharcha/Vendor | Done, unchanged layout |
| Daily Statement collapsible (persisted) + copy daily summary | Done |
| History: Sale history page, day tap → detail, Daily Cash (date pick/prev/next, bills/kharcha/transfers/corrections, undo correction, copy summary), Day Udhaar (workings, link unlinked bill to customer/quick name) | Done |
| Closings: Daily/This Month/All History filter, date search, selected workings, copy closing summary, show-more | Done |
| Transactions: search, show-more, long-press details, Move to Khata, WhatsApp receipt with phone prompt, delete bill | Done |
| Bill/POS: catalog, cart, split cash/online/khata, barcode camera, discount, receipt logo unchanged | Done |
| Catalog: stock alerts counts, All/Out/Low + category filters, bulk-select, bulk edit (price/cost/stock/category, ETag CAS), swipe-delete, show-more | Done |
| Entry/Ask: khata loan/wasool, vendor bill/payment/order, kharcha incl. past-day, sale; reasoning + due/balance before→after; duplicate check; alias memory; question intents summary/debtors/due/brief/order/price watch/cash check/cash on hand/wasool/sale/out/pile/closing; search tap-to-record, nine kinds | Done |
| Khata: list/detail, quick ledgers, batch paste, photo khata, promote quick, swipe/context edit-delete, grace + admin password | Done |
| Kharcha: category chips, filtered-total hero, amount/logged-by token search, show-more, swipe-delete, today-closed → saved cash default + warning, saved-pile-negative warning | Done |
| Vendor: real four tabs Purchase Orders / Vendors Directory / Payment Ledger / Order Entries (tap + swipe), Pending/Received + payable/cleared filters, wide search (name/contact/category/notes/PO/items), global ledgers with workings + tap-through, profile edit/delete, Call, WhatsApp, Email statement, share statement, PO Pending↔Received, cost & margin check updating product cost (exact match only), photo attach, CSV import `date,kind,amount,method,note` with preview/duplicate flags/due projection | Done |
| Brain: anomaly alerts, due reminders with age, price watch, smart order (7-day sold), self-check, morning brief, why-on-figure, cash check, counted-pile prompt, hide/show cards | Done |
| Settings: layout/theme editing, wallpaper/ASCII, admin password + owner forgot-reset, allowed accounts/access requests, License Manager (list/create/activate/deactivate/reactivate/extend/delete), license activation/trial, demo sandbox (on-phone only), Google/Drive, cloud AI keys | Done |
| Backup: export, missing-only + full restore (safety copy first), auto backup after sale / after closing / nightly (toggles), backup history log | Done |
| Print: shop-computer relay, LAN/Wi-Fi 9100, AirPrint/share, auto-print after sale, paper width 80/58 saved, relay PIN/ping/forget, shelf + barcode labels | Done |
| Auth: email + Google (Flutter iOS client embedded), session restore, forgot-password reset email, password show/hide, access-request + waiting-for-approval guidance, read-only mode | Done |
| Sync: SSE live, offline outbox/pending counted + amber, server-verified writes, vendor payments essential/lightweight | Done |
| USB-B direct printing from iPhone | **Blocker** — iOS cannot drive the USB-B shop printer; relay/Wi-Fi/AirPrint routes provided |

Device proof is owed on the owner's phone; CI/simulator green is
not device proof.
