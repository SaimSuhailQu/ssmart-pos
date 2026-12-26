# SSmart POS — Flutter vs Swift parity matrix (complete v1.0.0)

Audit date: 2026-12-26. Flutter = `flutter_admin_app` (live shop
app, v2.7.235). Swift = this preview (`com.ssmartpos.swift`),
installs beside Flutter on the same Firebase backend.

Complete Swift app v1.0.0: dashboard snapshot fix (no Rs.0-as-fact,
no per-render history recompute), brain cards with workings, barcode
camera, product delete, vendor bulk import + bill photo OCR, WhatsApp
receipt, shelf labels, printer settings, admin password (Flutter
algorithm), sale-linked edit/delete together, promote quick khata,
counted pile + manual closing total, restore-missing-only, access
request, deep links, demo, dashboard/layout/theme editing (wallpaper
on/off, card style, text size, section order/visibility, pill icons,
labels always), licensing activation/trial. Remaining external:
Google/Drive OAuth registration, USB-B direct from iPhone.

Status key: **Done** = in Swift, same backend/rules · **Partial** =
core in, named gap remains · **Gap** = not in Swift, feasible ·
**Blocker** = needs something outside this codebase (registration,
keys, hardware, owner decision).

## Core shop

| Feature | Flutter | Swift | Status |
|---|---|---|---|
| Dashboard hero TOTAL SALE + 4 PERFORMANCE tiles + Quick work | yes | Phase 1–2, unified day engine, Dec 7/8 golden fixtures | Done |
| Daily statement (opening, drawer+pile, closing cash/online) | yes | Phase 2 | Done |
| Total Sale history 30 days, tap a day | yes | Phase 2 | Done |
| Day udhaar / daily cash detail | yes | statement + Kharcha sections (no separate day-udhaar screen) | Partial |
| Transactions / bills history search + reprint | yes | Phase 4 | Done |
| POS billing: catalog, cart, general items, discount, split cash/online/khata | yes | Phase 4, sale_tx claim, stock CAS | Done |
| Barcode camera scan | yes | no (typed barcode in catalog only) | Gap |
| Catalog add/edit (price/cost/stock/category/barcode) | yes | Phase 4, ETag CAS merge | Done |
| Product delete | yes | no | Gap |
| Items to bring | yes | Phase 5 (same node/shape, verified writes) | Done |
| Receipt preview, logo/header unchanged | yes | Phase 4, byte-identical logo asset | Done |
| Print: shop-computer relay, AirPrint PDF, share PDF/text/ESC-POS, network 9100 | yes | Phase 4 | Done |
| USB OTG thermal printer direct | yes (Android) | iOS cannot drive USB-B printer | Blocker (hardware/OS) |
| Shelf-label printing | yes | no | Gap |
| Printer settings screen | yes | print options inline on receipt only | Partial |
| Khata list/search/detail, quick ledgers, tombstones | yes | Phase 3 | Done |
| Khata udhaar / cash loan (today vs previous) / wasool (Cash/Online + today/older) | yes | Phase 3, never silent defaults | Done |
| Batch paste with picks, duplicates flagged | yes | Phase 3 | Done |
| Khata/vendor edit/delete in 30-min grace | yes | Phase 3 | Done |
| Edit/delete older than 30 min (admin password) | yes | pointed to Flutter | Gap (admin password not ported) |
| Sale-linked khata edit/delete | yes | refused, pointed to Flutter | Gap |
| Promote quick khata / repair sheet | yes | no | Gap |
| WhatsApp receipt / helper | yes | share sheet only | Gap |
| Vendor list/detail, bill, payment (today/previous/online), new vendor | yes | Phase 3, PO ETag CAS | Done |
| Vendor bulk import | yes | no | Gap |
| Expenses add/list/search/edit/delete, today-vs-yesterday prompt | yes | Phase 4 | Done |
| Cash movements (deposit/withdrawal/owner draw) | yes | Phase 4 | Done |
| Daily closing entry, drawer/saved corrections | yes | Phase 4 | Done |
| Counted-pile entry, manual closing-sale | yes | no | Gap |
| Offline outbox: Pending counted, same-key retry, Possible-duplicate hold | yes | Phase 3–4 (items/access writes are direct verified, fail plainly offline) | Partial |
| Live listeners | yes | 45s REST polling + pull-to-refresh | Partial (Firebase SDK not added) |

## Brain / Ask

| Feature | Flutter | Swift | Status |
|---|---|---|---|
| Ask local rule entries + Confirm card (loan/wasool/bill/pay/kharcha/sold, Roman Urdu, k/rs, dates) | yes | Phase 5 port of command_parser rules | Done |
| Ask wasool channel + today/older asks | yes | Phase 5, never silent Cash | Done |
| Duplicate guard on Ask confirm | yes | Phase 5 (flagged, Add anyway) | Done |
| Corrections/alias memory | yes (secure store, seeded+learned) | local learned aliases only, not shared with Flutter store | Partial |
| Reports by words (sale window, biggest debtor, vendor paid, kharcha, cash taken, best day, outstanding) | yes | Phase 5 scoped port, range+method stated | Partial (fewer intents than Flutter) |
| Search by words (find bill/wasool/order, amount/date/type/name gates) | yes | Phase 5 scoped port, top 5 | Partial (results list; no tap-to-record deep link) |
| Cloud AI interpreter (Gemini/NVIDIA) + AI settings keys | yes | not wired, named on screen | Blocker (keys + owner decision) |
| Morning brief, anomaly alerts, due reminders, price watch, smart order, self-check cards | yes | no | Gap |
| Bill photo (vision read vendor bill) | yes | no | Blocker (cloud vision keys) |
| Photo khata | cloud vision + review card | Phase 5: on-device Vision OCR + manual paste + same review rules (checked lines, wasool picks, never guessed) | Partial — handwriting OCR weak, stated on screen |
| Quick Entry settings | yes | no | Gap |

## Settings / accounts / backup

| Feature | Flutter | Swift | Status |
|---|---|---|---|
| Background designs catalogue (100+, search, scheme filter) | yes | Phase 5: full catalogue port, same ids/fields/inks (153 entries) | Done |
| Pattern-in-cards toggle | yes | Phase 5, live | Done |
| Allowed accounts list/add/remove (owner only) | yes | Phase 5, verified writes | Done — needs the two Firebase Console node rules, same gate as Flutter |
| Access requests approve/deny | yes | Phase 5 | Done — same Console-rules gate |
| Request access from a non-allowed account | yes | store path exists; sign-in gate still refuses + names Flutter route | Partial |
| Email+password sign-in, owner/allowlist gate | yes | Phase 2 | Done |
| Google sign-in | yes | no iOS OAuth client for `com.ssmartpos.swift` | Blocker (Firebase/Google Cloud registration) |
| Export full data backup file (13 nodes) | yes | Phase 5, same shape, signed-in only | Done |
| Import backup | Drive restore | Phase 5 preview only (counts, failed/unknown sections) — restore deliberately not built | Partial / safety hold |
| Google Drive backup (manual + auto) | yes | needs Google sign-in | Blocker (same OAuth registration) |
| Admin password set/change | yes | no | Gap |
| Test/demo mode | yes | no (read-only preview is not demo data) | Gap |
| Dashboard section prefs | yes | no | Gap |
| Setup checklist | yes | Phase 5 (admin-password/backup steps honestly unjudgeable from Swift) | Partial |
| Speed timings | yes | Phase 5 (load/ask/export measured, in-memory) | Done |
| Help / easy guide | scattered | Phase 5 plain-words guide | Done |
| Deep links | yes | no | Gap |

## Licensing

| Feature | Flutter | Swift | Status |
|---|---|---|---|
| License state display | yes | Phase 5 explains; state is per-device in Flutter secure store, Swift cannot read it | Partial |
| Activation (Ed25519 key → device code), trial/grace/lockout gate | yes | not ported, no gate faked | Blocker for cutover (port + device proof) |

## Cutover checklist (all must be true, owner decides)

- [ ] Google sign-in: iOS OAuth client registered for
      `com.ssmartpos.swift`, sign-in proven on device.
- [ ] Drive backup working in Swift, or owner accepts export-only.
- [ ] Firebase Console node rules for `allowed_admins` /
      `access_requests` in place; approve/deny proven live.
- [ ] Licensing ported (activation, trial, grace, lockout) and
      device-proven, or owner waives licensing for Swift.
- [ ] Admin-password path for >30-minute edits, or owner accepts
      Flutter for those edits during transition.
- [ ] Cloud AI decision: wire Gemini/NVIDIA keys in Swift, or
      owner accepts local-rules-only Ask/photo.
- [ ] Brain cards (morning brief/anomaly/due/price/smart-order/
      self-check) ported or explicitly waived.
- [ ] Restore path designed + proven on a copy with a quiet
      window (never first-tried on live data).
- [ ] Device proof on the owner's phone, side by side with
      Flutter: dashboard figures match, bill+print, khata
      udhaar/wasool, vendor bill/payment, kharcha+closing,
      Ask entries, designs picker, backup export, items,
      airplane-mode Pending → lands once.
- [ ] Brother can do bill/khata/kharcha unaided in Swift.
- [ ] One full shop day run on Swift with Flutter as fallback,
      figures reconciled at closing.
- [ ] Owner says "cut over" — only then replace Flutter.
