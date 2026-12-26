# Changelog

All notable changes to SSmart POS are documented here.
Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the
project uses [Semantic Versioning](https://semver.org/).

## [2.7.235] - 2026-12-26

### Fixed

- **Dashboard "Bad state: Stream has already been listened to" (user screenshot 2026-12-26, error card between the greeting and TOTAL SALE).** Regression from v2.7.234's lazy dashboard ListView: scrolling the items-to-bring banner out of the list cache disposed its StreamBuilder (cancelling the subscription), and scrolling back recreated it against the same stored single-subscription stream instance, which threw on re-listen. Root fix in the shared stream layer: `IncrementalCollection.stream` and `SharedReplayStream.stream` are now broadcast-with-replay views — every listen gets its own replay + live subscription, so a stored instance survives StreamBuilder dispose/recreate cycles and can serve simultaneous listeners. Same replay/no-empty-as-fact/detach-grace contract as before; new regression tests pin listen→cancel→listen-again and dual listeners on one stored instance for both classes. Figures, money math, write paths, bill logo/receipt, dashboard TOTAL SALE hero, 4 PERFORMANCE tiles and histogram untouched. Dec 7 locked (sale 28,330, closing 16,810 + 14,400 online); Dec 8 sale 27,770, closing 22,320 + 17,400 online.

## [2.7.234] - 2026-12-26

### Changed

- **Faster + easier (your messages: "the apps feels hangy", "Optimise flutter and also make the application user friendly my brother said its complex he cannot use it").** Perf: dashboard is now a lazy ListView (below-fold chart/statement/brain sections build only near the viewport instead of on every rebuild — the main hang), hero sheen sweeps once per appearance/revenue change instead of repainting forever, frosted-bar blur sigma 12→8, ASCII background repaint-bounded so scrolling never repaints the pattern. Easier: bottom pill shows plain words under icons (Bill / Entry / Khata / Kharcha / Vendor, was icon-only) and a **Quick work** section under Performance with four big plain buttons (New Bill, Khata — Udhaar/wasool, Kharcha, Vendor) opening the same screens. Bill logo/receipt unchanged; dashboard TOTAL SALE hero, 4 PERFORMANCE tiles and histogram untouched; money math, write paths and figures unchanged. Dec 7 locked (sale 28,330, closing 16,810 + 14,400 online); Dec 8 sale 27,770, closing 22,320 + 17,400 online.

## [2.7.233] - 2026-12-19

### Changed

- **Same theme in the Offline Cash / Online Cash sheets (your message: "Apply same theme in these screens as well", with screenshots of both sheets plain black).** Those two sheets were opaque plain black while the rest of the app carries your selected ASCII design behind graphite-gradient cards. They now recreate the app surface inside the sheet — your chosen design plus the shared card gradient — and respect the **Pattern inside cards** toggle: on, the artwork flows through the sheet like the cards; off, the denser look returns; design Off stays plain. Sibling audit: Daily Closing, Total Sale History and Day Udhaar screens and the expense/vendor detail sheets were already themed; the remaining plain-black sheets got the same treatment — customer khata detail, transaction detail, brain Ask sheet and its bill-photo picker, khata person picker (batch paste and photo review), khata photo picker, sync & backup sheet, promote-repair sheet and the product-key sheet. Display-only: figures, rows, wording and behaviour unchanged; amounts stay readable over every design; no new blur over scrolling content and the .232 performance fixes untouched (static/cached pattern). Bill logo and receipt unchanged; dashboard TOTAL SALE hero, the 4 PERFORMANCE tiles and histogram/sparkline layout/content untouched; money math and write paths unchanged. New tests pin the themed surface on both cash sheets, gradient alpha in both toggle states, design-Off plain, toggle rebuild on an open sheet, and figures unchanged. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.232] - 2026-12-19

### Changed

- **Hangs and delays refinement (same content as v2.7.231 below).** That tag's Android run failed one existing billing search widget test, which typed and expected the filtered result on the next frame — POS search now debounces 150ms, so the test pumps past the debounce. App code unchanged; **never install v2.7.231**.

## [2.7.231] - 2026-12-19

### Changed

- **Hangs and delays refinement, whole application (your messages: "Refine the application there is still hangs etc", "Delays", "Even the khatas payments etc doesn't lands instantly", "Vendor as well and thst message payment done is hangy as well", "Check throughly the application and refine").** Audit findings fixed: (1) the all-khata and quick-khata streams each attached their own whole-node listener per subscriber — dashboard, customers, batch sheet, POS picker each re-downloaded and re-parsed every ledger entry on every khata change; now one shared listener and one parse, latest value replayed instantly to new screens (cash movements and corrections shared the same way), parse cost timed in Settings → Speed timings. (2) Khata save: balance now moves on the tap, before any network step (pending-counts honesty unchanged — saving/pending banner still owns the verdict, never "saved" from a local copy; a server-refused write reverts the balance); the authoritative ledger re-read, stored-balance persist and legacy mirror sync run in the background after server proof instead of adding sequential round trips to the wait. (3) Vendor bill/payment: billed/paid/due move instantly via the same pure mutation the transaction runs, reverting on server refusal, pending keeps totals. (4) "Payment done" confirmation was a modal dialog route (280ms in, 1.1s tap-blocking hold, awaited by callers); now a non-blocking overlay — instant, taps pass through, auto-removes, replaces instead of stacking. (5) POS search debounced 150ms, search tokens split once, per-product search text cached (was rebuilt for every product per keystroke). (6) Startup: independent settings reads parallel, crash-reporting toggle no longer holds first frame. (7) Dashboard hero sheen repaint-bounded so its perpetual animation cannot dirty the whole dashboard layer. Deliberately left: backdrop blur stays restricted to the small floating bars (cards never blur); ASCII painter static/cached/bounded as before; designs page lazy grid. Bill logo and receipt unchanged; dashboard TOTAL SALE hero, the 4 PERFORMANCE tiles and histogram/sparkline layout/content untouched; money math and figures unchanged; minted-once keys, exactly-once flush and duplicate-hold behaviour unchanged. New tests pin shared-stream single subscription/replay/no-empty-as-fact and the non-blocking confirmation. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.230] - 2026-12-18

### Added

- **Pattern inside cards + background, with on/off in Settings (your message: "B with on off option in the settings", picking mockup B — artwork inside cards and background as one continuous picture — over A inside-only and C hero-only).** Same content as v2.7.229 below; that tag's Android run failed one of my own new tests (it asserted the catalogue at 153 entries; it is 154 including Off — app code unaffected, 1,892 tests passed), so **never install v2.7.229**, this release is that content with the count corrected.

## [2.7.229] - 2026-12-18

### Added

- **Pattern inside cards + background, with on/off in Settings (your message: "B with on off option in the settings", picking mockup B — artwork inside cards and background as one continuous picture — over A inside-only and C hero-only).** New **Pattern inside cards** switch in Settings → Appearance and at the top of the Background designs page, **on by default** (your pick), remembered on the phone, applies the moment it flips. On: every card surface app-wide (dashboard hero/tiles/chart, POS product cards, Customers, Expenses, Vendors, Quick Entry, Catalog, Settings lists) drops from 82% to 42% opacity, so the one screen-fixed ASCII artwork shows through the cards and flows continuously across card boundaries as a single picture — perfectly aligned by construction because it is the same layer, fixed to the screen while content scrolls over it, no per-card painting and no scroll cost. Works with all 153 designs, red and multi-colour included, at the same faint ink so figures stay readable. Off: exactly the v2.7.228 look — pattern behind the cards only. Sheets and dialogs keep the denser 90% modal treatment either way. Your current design is unchanged on update. Bill logo and receipt unchanged; dashboard TOTAL SALE hero, the 4 PERFORMANCE tiles and histogram/sparkline layout/content untouched; money math, write paths and figures unchanged. New tests pin the stored-value rule (absent = on, only explicit off = off), card alpha in both states across every shared decoration, scope rebuild on toggle, GlassCard following the toggle, the designs-page switch flipping it, and the catalogue still at 154 entries; the .217/.218 token tests now pin the off state explicitly. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.228] - 2026-12-18

### Added

- **153 ASCII background designs + multi-colour schemes (your messages: "Also with multi colour schemes", "Add at least 100 designs").** The catalogue is generated, not hand-written: 17 pattern fields (Waves, Scene, Rain, Skyline, Stars, Contour, Circles, Diamonds, Sunset Bands, plus new Spiral, Grid, Diagonal, Checker, Dots, Crosshatch, Zigzag, Mountains) in six colour schemes (Blue, Red, Teal, Amber, Green, Purple) = 102; picture art (Great Wave, Fuji, Pine Tree, Koi Pond, Mountain Valley) in blue, red, **Original** (Hokusai palette: warm beige, indigo, cream foam), **Sunset** (purple to pink to orange to pale gold) and **Multi** (indigo mountain, red sun band, cream snow) schemes — including **Great Wave Original Colours**, **Great Wave Sunset** and **Fuji Multi Colour** from the mockups you approved, coloured per character by brightness band; SS and Big S monograms in five schemes; plus the original 21 designs with their exact ids, labels and inks, so your current design stays selected on update, never silently switched. The Background designs page gains search and colour-scheme filter chips over three sections (Picture art, Patterns, Monogram) with lazy grids — previews are the real painter built on demand and cached, never 153 painters at once, page still previews your pick live. Same faint-alpha discipline throughout, static/cached painters, .219 gradient/blur/transparency tokens unchanged — performance cannot regress; bill logo and receipt unchanged; dashboard TOTAL SALE hero, the 4 PERFORMANCE tiles and histogram/sparkline untouched; money math, write paths and figures unchanged. New tests pin catalogue count at least 100 with unique ids, every entry deterministic/shaped/own-charset/degenerate-safe, old ids resolving to their exact legacy entries, ramp bands faint. v2.7.226 was tagged first; its Android run failed to compile the updated background test (one ValueListenableBuilder type left on the old design enum) — never install v2.7.226 or v2.7.227 (its Android run failed the catalogue charset test on the Text Repeat entry, whose letters are the design), this release is the same content with those test fixes. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.225] - 2026-12-18

### Changed

- **Great Wave redrawn to the Hokusai composition + red picture art (your message: "Also picture arts with red colour and the great tide on my screenshot is different from what you made").** The Great Wave background now follows the print in your screenshot: the wave mass dominates the left, the crest curls in an arc over the top with separated foam claw fingers reaching right, the hollow under the curl is carved clear, Mt Fuji sits small centre-right beneath the curl with its snowcap, a second smaller wave fills the right trough and layered sea bands run below — prototype-rendered and eyeballed against the composition before shipping, still procedural distance-field ASCII, no bundled image, faint blue on Noir. The Picture art section gains three red variants at the same faint alpha, so red amounts still read over them: **Great Wave (Red)**, **Fuji & Sun (Red)** (vermillion sun disc) and **Koi Pond (Red)** — 21 designs total on the dedicated Background designs page, live previews as before. Your current selection is preserved: a stored Great Wave stays on the redrawn blue wave, never silently switched to red. Static/cached painters and the .219 gradient/blur/transparency tokens unchanged — performance cannot regress; bill logo and receipt unchanged; dashboard TOTAL SALE hero, the 4 PERFORMANCE tiles and histogram/sparkline untouched; money math, write paths and figures unchanged. Tests updated: picker lists all 21, red ids resolve/persist, red variants share the base artwork with red-dominant faint ink, stored great_wave still resolves blue. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.224] - 2026-12-18

### Added

- **Five more ASCII background designs (your messages: "More designs ascii", then "Multiple" — all of them).** Settings → Appearance → **Background designs** now opens its own dedicated page (your message: "Also make an dedicated menu and page for this in settings") — a grid of all 18 choices with live previews, selected ringed and ticked, tap applies at once and the page background itself previews the choice live; the inline picker is gone so there is one home for it. The 13: the existing Off, Waves, Scene, Rain, Skyline, Stars, Contour and SS Monogram, plus **Circles** (concentric ripple rings, teal), **Diamonds** (amber diamond pattern), **Text Repeat** (tiny repeated SS MART rows, grey), **Sunset** (sun over horizon bands, orange) and **Big S** (single slant S watermark, green, pure ASCII). Live preview thumbnails from the real painter, tap applies at once app-wide, choice persists on the phone, and your current design is unchanged by the update. Every pattern is a pure deterministic function ported from the approved mockups, static/cached inside a repaint boundary — the .209 performance work and the .219 gradient/blur/transparency tokens cannot regress, and card text contrast is exactly as before. Bill logo and receipt unchanged; dashboard TOTAL SALE hero, the 4 PERFORMANCE tiles and histogram/sparkline untouched; money math, write paths and figures unchanged. New/updated tests pin every design deterministic/shaped/own-charset, picker lists all 18 in two sections, new ids resolve/persist, art pure printable ASCII. v2.7.220 was tagged first with the five pattern designs and dedicated page; its Android run failed one new widget test (tap on an off-screen preview label; 1,871 passed, 1 failed) — never install v2.7.220, v2.7.221, v2.7.222 or v2.7.223 (their Android runs each failed the same new page widget test — off-screen tap, lazy-grid count, ambiguous scrollable; app code unaffected), this release is that content plus the picture-art group with the test fixed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.219] - 2026-12-18

### Changed

- **One surface system — gradient, blur and transparency uniform app-wide (your message with the screen recording: "See This video and check if the same theme gradient blurness and transparency is applied overall").** It was not: card fills ran 70% flat (POS GlassCard), 88% flat (Customers) and 100% flat (Vendors, Expenses) against the dashboard hero gradient, the bottom pill sat at 45% while floating buttons and the POS cart bar sat at 55%, search fields and chips were opaque, Quick Entry's input had no hairline and its chips a bright white border, and nothing blurred. Now named tokens rule every surface: cards everywhere (hero, tiles, POS, Customers, Expenses, Vendors, Quick Entry preview, alert card) share the hero gradient stops at 82% alpha with the same hairline and radius, sheets/dialogs share 90%, search/input fields and unselected chips share 65%, and the bottom pill, every floating Add/Log/New button and the POS cart bar share one 50% transparency with backdrop blur (sigma 12, repaint-boundaried; list cards never blur, so scrolling and the .209 performance work cannot regress). Alert cards keep their red/amber accent border — warning semantics unchanged; green = good / red = bad kept. Display-only: layout, figures and behaviour unchanged; dashboard TOTAL SALE hero, the 4 PERFORMANCE tiles and histogram/sparkline layout/content untouched; bill logo and receipt unchanged. New token-consistency tests pin the shared gradient/alphas and the floating-bar blur; the .217 pill/GlassCard tests updated to the new tokens. v2.7.218 was tagged first and its Android run failed two dock tests still asserting the old no-blur rule (1,862 passed, 2 failed) — never install v2.7.218, this release is the same content with those assertions updated. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.217] - 2026-12-18

### Changed

- **Same theme throughout the application (your messages: "Make bottom pill also transparent to show the background", POS "Not marching the dashboard theme", Customers "This as well", "Same theme throughout the application").** One Noir Graphite theme everywhere, display-only. The dashboard bottom pill is now translucent graphite (45% fill, brighter hairline border, no blur — frame cost unchanged) so the ASCII background design shows through it while the white icons stay readable over every design and on plain Noir. The POS product cards read blue because the shared GlassCard surface was navy-tinted obsidian; it is now the dashboard graphite token at the same alpha (modal glass likewise), which unifies every GlassCard surface app-wide. The POS cart bar is translucent graphite like the pill. Customer cards keep the graphite surface with a neutral border — red stays only on the due amount and badge — and every floating Add button (Customers, Catalog, Expenses, Vendors, Items to Bring, Licensing) is translucent graphite with platinum text instead of an opaque white slab. Champagne-gold accents (Quick Entry, Printer Settings) are platinum now; vendor/PO cyan and orange chips use the theme's platinum/amber semantics; the old indigo/cyan scaffold ambience is graphite. Deliberately kept: green = good / red = bad semantics, WhatsApp green, Google sign-in colours, amber warnings. Bill logo and receipt unchanged; dashboard TOTAL SALE hero, the 4 PERFORMANCE tiles and histogram/sparkline untouched; layout, figures, stock labels and checkout behaviour unchanged. New tests pin the pill translucency, GlassCard neutral-graphite surfaces and the floating-button token. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.216] - 2026-12-18

### Added

- **Multiple ASCII background designs to choose from (your message: "Add multiple designs to choose from", after picking design C waves in v2.7.214).** Settings → Appearance replaces the wave on/off toggle with a picker: live preview thumbnails (the real painter at small size, not pictures) for **Off** (plain Noir Graphite), **Waves** (design C, unchanged), **Scene** (A: sun + mountains, teal), **Rain** (B: falling character columns, green, static — never animated), **Skyline** (D: buildings with lit windows, amber), **Stars** (E: night sky, pale), **Contour** (F: topographic lines, teal) and **SS Monogram** (slant SS centre watermark, pure ASCII). Tap one and it applies at once behind every screen; the choice persists on the phone, and the .214 toggle migrates (on = Waves, off = Off) so nothing resets on update. Every pattern is a pure deterministic function ported from the approved mockups, painted once per size inside a repaint boundary with cached lines — the .209 performance work cannot regress, and the same faint-alpha discipline keeps card text contrast exactly as before. Bill logo and receipt header unchanged ("Dont change the print bill logo keep it same as before" still stands); dashboard TOTAL SALE hero, the 4 PERFORMANCE tiles and histogram/sparkline untouched; money math, write paths and figures unchanged. 14 new/updated tests (every design deterministic/shaped/own-charset/variation, degenerate sizes, monogram pure printable ASCII, migration + persistence rule, every design paints at preview size, off renders plain). v2.7.215 was tagged first and its Android run failed on a compile error in the new painter (a `const` text span over a non-constant style; 1,810 tests passed, 4 test files failed to load) — never install v2.7.215, this release is the same content with that one word removed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.215] - 2026-12-18

### Added

- **Multiple ASCII background designs to choose from (your message: "Add multiple designs to choose from", after picking design C waves in v2.7.214).** Settings → Appearance replaces the wave on/off toggle with a picker: live preview thumbnails (the real painter at small size, not pictures) for **Off** (plain Noir Graphite), **Waves** (design C, unchanged), **Scene** (A: sun + mountains, teal), **Rain** (B: falling character columns, green, static — never animated), **Skyline** (D: buildings with lit windows, amber), **Stars** (E: night sky, pale), **Contour** (F: topographic lines, teal) and **SS Monogram** (slant SS centre watermark, pure ASCII). Tap one and it applies at once behind every screen; the choice persists on the phone, and the .214 toggle migrates (on = Waves, off = Off) so nothing resets on update. Every pattern is a pure deterministic function ported from the approved mockups, painted once per size inside a repaint boundary with cached lines — the .209 performance work cannot regress, and the same faint-alpha discipline keeps card text contrast exactly as before. Bill logo and receipt header unchanged ("Dont change the print bill logo keep it same as before" still stands); dashboard TOTAL SALE hero, the 4 PERFORMANCE tiles and histogram/sparkline untouched; money math, write paths and figures unchanged. 14 new/updated tests (every design deterministic/shaped/own-charset/variation, degenerate sizes, monogram pure printable ASCII, migration + persistence rule, every design paints at preview size, off renders plain). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.214] - 2026-12-18

### Changed

- **ASCII wave background only — bill logo unchanged (your correction: "Dont change the print bill logo keep it same as before").** v2.7.212 was already tagged when the correction arrived and a published tag is never moved, so this fix-forward release removes the slant ASCII receipt header entirely: printed and shared bills are byte-identical to before, header, shop name, phones and "THANKS FOR YOUR VISIT" footer exactly as they were. Never install v2.7.212 or v2.7.213 (its Android tag run failed one existing widget test asserting the splash screen background, which the wave pass had made transparent; the splash is plain graphite again here — 1,837 tests passed, 1 failed). What ships is design C alone: the soft ASCII character-wave background behind the main screens (dashboard, khata, vendors, sale/checkout, settings), static and cached inside a repaint boundary so scrolling and the .209 performance work cannot regress, with the Settings Appearance toggle "ASCII wave background" default ON, persisted on the phone and applied immediately; off is the plain Noir background. Dashboard TOTAL SALE hero, the 4 PERFORMANCE tiles and histogram/sparkline untouched; money math, write paths and figures unchanged. 6 new tests (wave pattern deterministic/shape/charset, widget paints behind content, toggle-off plain). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.212] - 2026-12-18

### Added

- **ASCII wave background + slant ASCII bill header (your messages: "Can you implement the ascii type theme send design?", "Like make the background ascii", "Ss monogram designs include thay bill one as well", "In ascii format", then your pick "C").** Design C ships: a soft character-wave pattern (faint grey `.:-=+*#%@` grid on the Noir Graphite base) behind the main screens — dashboard, khata, vendors, sale/checkout, settings — with cards floating over it exactly as before. It is static, painted once per screen size inside a repaint boundary and cached, never animated, so scrolling and the .209 performance work cannot regress; scaffolds went transparent and the app shell paints base + waves, so text contrast is never worse than the plain background. Settings gains an Appearance toggle, "ASCII wave background", default ON as picked, persisted on the phone and applied immediately; off is the plain Noir background. The printed and shared bill header now opens with pure-ASCII slant art (keyboard characters only, thermal-firmware safe) above the existing shop name, address and phones, footer "THANKS FOR YOUR VISIT" unchanged: 80mm paper (48 columns) gets the full SS MART banner (43 columns, centred as one block), 58mm (32 columns) and the 38-column shared text receipt get the compact SS art above the plain store name rather than a wrapped banner. Dashboard TOTAL SALE hero, the 4 PERFORMANCE tiles and histogram/sparkline layout and content untouched — background only; money math, write paths and figures unchanged. 9 new tests (wave pattern deterministic/shape/charset, widget paints behind content, toggle-off plain, receipt header fits 32/38/48 columns and is pure printable ASCII). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.211] - 2026-12-17

### Added

- **Robo scenario suite + selling-ready pass (your messages: "Make the application fast and ready for selling with no problem online offline nothing and check the application using any script like robo script sorta so that you can check and debug it as well using test data", then "Also implement new things you rhink are useful").** A scripted robo suite (`robo_scenarios_test.dart`) now drives whole shop days through the app's real money logic against an in-memory shop with test data — checkout cash/online/khata counting once in sale; wasool today vs older split; batch paste count-in-sale ON entering sale and OFF staying ledger-only; the .208 repair minting missing bills exactly once across re-runs; vendor bill/payment/delete with saved-cash bucketing (the Laal extra-payment end state); expense + closing + drawer/saved corrections; offline wasool counting in the displayed balance, surviving an app restart through the real outbox store, and flushing exactly once across repeated flushes; duplicate hold flagged by the real flush verdict with Send anyway landing once and Discard reverting the displayed balance; server-refused classification; empty-shop first-run figures. Sale, drawer/pile legs and balances are asserted after every scenario, and the suite stays as regression tests. Honest limit: FirebaseService has no injectable backend and CI has no device, so transport (RTDB writes, REST verify) is not exercised by the robo — the simulator applies writes with the same keys, queueing and duplicate rules; the phone remains the transport proof. The online/offline audit behind it confirmed every write path (checkout, khata money/leg, batch bills incl. repair, expenses, cash movements, vendor bill/payment/PO, closings, counted pile, corrections) queues durably offline, flushes same-key exactly once, never reports saved from a local copy, never queues a server refusal, and stays visible/decidable via the .205 banner/dialog; vendor edit/delete and corrections fail plainly offline rather than queueing a destructive change. Two defects found and fixed: raw exception wording (`Failed: $e`) reached the screen at five sites (licence deactivate/reactivate/extend/delete, quick-entry save) — all now plain words naming what did not happen and the next step, via a shared tested helper. New useful thing, chosen over candidates that already exist (low-stock/smart ordering, copy-note summary, backup status, data export): a **Setup checklist** in Settings for a new shop — products, khata customers, vendors, first sale, admin password, first backup — each step judged from the shop's real data, never stored separately, so it cannot disagree with reality. No paywall or subscription billing (price undecided), no money-math/sale-model/write-semantics changes, dashboard hero/tiles/histogram untouched, desktop out of scope. 16 new tests (10 robo scenarios, 3 plain-words, 3 checklist). v2.7.210 was tagged first and its Android run failed on one existing widget test whose fake service lacked the cached-list getters the new checklist reads (1,831 tests passed, 1 failed — the robo suite itself green); never install v2.7.210, this release is the same content with the test fake completed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.209] - 2026-12-17

### Changed

- **Performance refinement — the dashboard recompute no longer re-scans everything dozens of times (your message: "After this can you refine the application like the hanging slow etc").** Measured in code, not vibes: one dashboard recompute called the day engine about 53 times (7 chart days + 14 week-summary days + 30 history days + today/yesterday), and every call scanned the FULL sales, expenses, vendor and khata lists — all-history lists, since the dashboard sales stream stays unbounded until the ts backfill lands — plus built the cash/online flow events twice and re-summarised days the history had already summarised. Any data change anywhere (a sale, a khata entry, a vendor payment) therefore froze the UI thread re-adding the whole shop history dozens of times, worse every month. Now the inputs are bucketed by day once per snapshot and each day is computed once from its own slice (the day engine is day-scoped by construction, and order inside a day is preserved for the sale-link matching), shared by the hero, the LAST 7 DAYS chart, the week line and the Total Sale History; the flow events and Daily Cash summaries are built once and shared the same way. The cache lives for one snapshot only — a new emission always recomputes, so no figure can ever be served stale. Figures are byte-identical: 8 new golden tests compare every money leg (sale, bills, udhaar, wasool splits, outflows, vendor/expense totals, closing balances, history rows, chart rows, week line) against the old full-list computation on a fixture exercising cash/online/khata bills, sale-linked and manual loans, today/older/legacy wasool, saved-cash outflows, vendor methods including the Visa hole, deposits, corrections and closings, plus memo identity, opening-variant separation and new-snapshot invalidation. The whole bundle recompute is now timed as `dashboard.recompute` (the .199 timing covered only two summary calls), and Settings gains a "Speed timings" row — the diagnostics line deferred since .199 — showing this phone's real slowest-step numbers so the next slow screen can be reported with evidence. Audited and left alone deliberately: lists already build lazily (khata, customers, transactions, vendors, checkout, catalog), startup init is already bounded (.160), the pending-outbox flush stays FIFO-sequential because duplicate verdicts depend on order, and verified-write round trips stay sequential because each step is proof for the next. No money-math, sale-model, wasool/drawer/pile, verified-write, duplicate-check, pending-count, grace/gate or batch count-in-sale behaviour changes; dashboard hero/tiles/histogram visually untouched; desktop out of scope. Frame timings remain the phone's proof — CI green is not a feel check. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.208] - 2026-12-17

### Added

- **Batch khata paste udhaar now counts in the day's sale (your messages: "The batch add doesnt goes into the bills and gets calculated into the sale?", the Total Sale History screenshot showing Today Rs. 910 with your pasted 17 Dec batch udhaar of Rs. 3,130 absent, then "Build it witb defaulting on and also add for previous day amd today as well" and "So that i dont have to enter it again").** The paste sheet gains a "Count in sale" toggle, defaulting ON as you picked: each udhaar line also creates a khata bill (general items, 'Khata (Udhaar)', customer linked, stamped on the line's entry date — backdated lines move that past day's sale, as the goods left that day) with its sale-linked ledger leg, so it counts in udhaar bills and total sale exactly like a checkout khata bill, exactly once, no stock movement, no cash movement. Toggle off keeps the old ledger-only behaviour; wasool lines are unchanged either way. A one-time repair card at the top of the paste screen lists already-pasted batch udhaar still missing its bill — yesterday and today included, whatever the scan finds — with customer, date and amount per row and the per-day sale increase, for one Confirm: it creates the missing bills only, rewrites no entry, moves no balance, and is idempotent per entry (deterministic bill id from the entry key), so re-running it, retrying, or an offline flush can never double-count sale or ledger; the card is dismissible and disappears once nothing remains. Offline bills queue Pending with the same ids and are never reported saved from a local copy; duplicate warnings on a fresh paste work as before. Sale model, wasool rules, drawer/pile and dashboard hero/tiles/histogram unchanged; desktop parity is a follow-up. 10 new tests (candidate scan incl. already-billed/wasool/cash/photo exclusions, per-day totals, day-model counting exactly once incl. backdated, toggle-off counts nothing, repair bill not held as duplicate of its own entry while a fresh bill still duplicate-checks). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.207] - 2026-12-17

### Fixed

- **Vendor bill/payment edit-delete now locates the record from server truth, not the phone's cached copy (your 2026-12-17 16:03 screenshot: "Payment not deleted — that entry is no longer on this purchase order", about the extra Laal Traders Rs. 3,010 payment the server provably still held).** Undo responded after .206, but the delete's pre-read went through the RTDB SDK, whose latency-compensated cache can return an empty/stale purchase-order copy — so the app declared a present payment absent. That untrusted-read class was already removed from verified writes (.165), the khata link repair (.196) and already-linked checks (.198); vendor edit/delete locate was the leftover. Now payment delete, payment edit and bill delete locate via REST (direct node, then a whole-collection server scan for the node actually holding the record when the addressed copy is an empty duplicate, re-read before writing), the transaction addresses the exact located key instead of re-resolving through the SDK, and success is reported only after a fresh REST read proves the record gone and the paid/billed total recomputed — never from local state. Absence is declared only on a clean server read; an unreadable server says presence is unknown and changes nothing; if the server holds the entry but the write is refused anyway, the dialog says exactly that and keeps the diagnostic counts (looked-for id, rows seen, rows with IDs) so a screenshot identifies the mechanism. The PO re-read behind add-bill/record-payment verification is REST now too. No live data touched; duplicate check, smart dedup, verified writes, pending-counts, grace-window-from-entry and admin-gate hardening (.206), money math and dashboard hero/tiles/histogram unchanged; desktop out of scope. 14 new tests (REST locate direct/scan/id-field key resolution, genuine absence with counts, unreadable-is-unknown, bill locate, delete proof landed/still-present/stale-total/unreadable, failure wording incl. refused-is-not-absence). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.206] - 2026-12-17

### Fixed

- **Vendor bill/payment edit-delete grace now runs from when the entry was typed, not its backdated book date (your message: "Still can't delete that extra 3010 payment that discard option worked").** The extra Laal Traders Rs. 3,010 payment was entered on Dec 17 but carries a Dec 16 noon book stamp, so Undo treated it as old and demanded the admin password minutes after entry. New vendor bills and payments now stamp `created_at` (the real entry moment) on every write path — Add Bill, Record Payment, new/merged purchase orders, and each bulk-import row at import time — while `timestamp` keeps the picked book date for accounting. A pending flush/retry preserves the original `created_at`, never re-stamps it. Existing rows without `created_at` fall back to a plausible millisecond-epoch id (the already-recorded Laal payment's id carries its entry moment), then to `timestamp` for legacy/desktop rows. The same entry-time judgement drives the PO sheet and vendors-list Undo/Edit labels and countdowns, payment edit, bill/payment delete, and purchase-order edit/delete; a genuinely old entry remains admin-password gated exactly as before. Delete/edit failures now name the cause in plain words (entered over 30 minutes ago, entry no longer on the PO, server refused, server did not answer, PO changed while saving) instead of a raw exception or silent refusal. No live data touched; duplicate check, smart dedup, server-verified writes, pending-counts, money math and dashboard hero/tiles/histogram unchanged. Khata already runs its edit lock from recording time, so no khata change was needed. 12 new tests (backdated bill/payment young, old entry gated, id fallback, malformed/numeric created_at, countdown, plain failure messages, created_at preserved on re-apply and pending display rows). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.
- **Undo on an old vendor entry is never a dead tap again (your message: "Undo doesnt do anything").** The admin-password check read the phone's secure storage with no error handling, so a refused Keychain read on the sideloaded iPhone killed the tap silently — no prompt, no error, nothing changed. Now every password storage failure (read, save, clear) surfaces as a plain-words dialog above the sheet with a working next step (Try again, or reset from Settings with the Google owner check), the action is refused writing nothing, and a storage failure is never mistaken for "no password set" (which would have opened the setup sheet) or for a wrong password. Refused-gate and delete-failure messages inside the PO sheet were snackbars rendering underneath the modal sheet, invisible; they are dialogs above the sheet now, and success messages capture the messenger before the sheet closes. The vendors-list PO card Edit gate also judged age by the backdated book date; it uses entry time like everywhere else, and its refused gate now says so instead of returning silently. Settings no longer dies loading when the password cannot be read; the row says so and offers a retry. 9 more tests (storage read/write/delete throws, normal set/verify/clear round-trip, gate dialog + refusal on storage failure, young record no prompt, setup and verify sheets end to end).

## [2.7.205] - 2026-12-17

### Fixed

- **Stuck pending entries can be decided again (your messages: "Cant do anythung", "Nothing works", "Fix this").** The Laal Traders Rs. 3,010 bill was held by the duplicate check — an identical bill was already on the server — and every flush skips a held entry by design, so tapping the pending banner only retried into the same wall and reported "will send when you are back online" while the wifi was fine. Send anyway / Discard existed only behind a row tap, and a pending item could count in a PO's totals and the banner while rendering no tappable row at all (empty entry id, missing display row, or an entry id the server already held). Now: tapping any pending banner (vendors, khata, expenses, closings) opens the decision dialog directly, or a chooser list when several are pending, each row leading to Retry / Send anyway / Discard; banner and snackbar wording names a duplicate hold plainly ("held as a possible duplicate — tap to decide") instead of blaming the connection; one shared matcher decides which PO a pending vendor item belongs to for the totals, the PO sheet rows and the banner, so they can never disagree; every counted pending bill/payment renders a tappable row on its PO (a synthesised row when the stored one is missing), and the same no-skip rule applies to pending expenses, closings and cash movements; a pending copy of an entry that already landed (same id, same amount) clears itself as confirmed on the next flush instead of sticking forever, including after Send anyway, so it can never double-write; a discard during a flush can no longer be sent by that flush. The duplicate check itself, smart dedup, server-verified writes and the pending-counts rule are unchanged; no money math, figure, sale or balance changes; dashboard hero/tiles/histogram untouched. 25 new tests (shared matcher incl. numeric-id and push-key POs and empty-poId orphans, always-visible fallback rows, landed-clear incl. id-collision guard, held wording, discard totals-revert + restart persistence, banner-tap dialog/chooser/discard/send-anyway widget tests). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.204] - 2026-12-16

### Added

- **Batch khata paste — paste comma-separated lines to add many khata entries at once (your messages: the 2026-12-11 comma-separated entries request, restated 2026-12-16 "I Asked you to make the feature in which the there is a paste csv comma seperated so that i can add khatas multiple at once", then "Also add the date").** New "Batch khata paste" button on the Khata screen, under the search box. One entry per line: `Name, Amount, Date, Note` — positive is udhaar given, negative is wasool received (`MQ, -200`), the date is DD-MM-YYYY or YYYY-MM-DD and optional (no date means today; future dates are refused by line), and a third field that is not a date is the note (`MQ, -200, paid at counter`). Amounts with thousand separators are refused by line with the fix spelled out (`1,000` would otherwise silently write Rs. 1). Preview resolves every name with the photo flow's matcher — alias memory ("mamu" → Jamshad Mamu), fuzzy ("Shoaib" → Shoaib Ries), full customers and quick ledgers together — and an unknown name ("chachu") asks: pick the person (the pick is remembered as an alias) or start a new quick khata; it never guesses. Each row shows its date (backdated rows marked), its balance effect in paste order, and a "Possible duplicate" warning when the same person already has the same amount and direction on the entry's date, or the same line repeats inside the paste — warned rows stay included until removed by hand, never auto-skipped. Wasool lines ask Cash/Online and today's/older credit once for the whole batch, both unpicked until chosen; for a backdated wasool, "today's credit" means credit given on that entry's date, and older credit goes to saved cash, never the drawer. Udhaar lines write as goods on credit ('Khata (Udhaar)', no cash moves, as the photo flow does); cash loans still go in one by one. Nothing writes until Confirm; each line then goes through the existing server-verified khata path with its own minted-once key (backdated lines stamp noon on their date, so Daily Cash attributes them to that day), offline lines queue Pending and count in balances marked Pending, and a partial failure names exactly which lines did not land, with Retry re-sending only those. Bad lines are named by line number on the card and in the result, never silently dropped. 42 new pure tests (format, dates both ways, note fallback, bad lines by number, alias/fuzzy/quick resolution, unknown never guessed, duplicate by entry date and inside the paste, Confirm gate). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.203] - 2026-12-15

### Fixed

- **Card refinement, app-wide (your messages: "Refine the cards see for yourself the overfloeing widgets etc" and "Through out the app").** Display only — no figure, total, sale, balance or write path changes anywhere. The TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram are untouched, as always.
- **Vendor PO sheet (the Shani Wholesale screenshot):** invoice rows now put the title full-width first with the amount and Undo on their own row below (the pattern payment rows already had), so "Purchase order delivery / bill" no longer wraps into the amount; the export button's icon was white on a near-white button — a blank circle — and is now black like Record Payment beside it; the stat row (Total Billed / Total Paid / Delivery) gives each stat its own flexible space so large amounts like Rs. 172,470 ellipsize instead of overflowing; the delivery state is labelled "Delivery" in the money card and "Delivery Status" in the details (it was "Status", reading as payment pending on a cleared account — the value and colours are unchanged); long vendor names, contacts, product names and detail values ellipsize instead of pushing buttons off the card; a large balance or the pending note wraps instead of crowding the icon buttons.
- **Vendors list:** the three KPI cards (payable due, payments disbursed, deliveries invoiced) no longer overflow when the "Includes pending … not yet on the server" note shows; a long category plus phone number on a vendor card ellipsizes instead of overflowing beside Balance Due; the vendor card action buttons use 40dp targets so the row fits a narrow phone; the Add/Edit PO sheet header wraps instead of overflowing; two success messages ("Purchase Order created!", "Vendor profile saved!") were near-white text on a near-white background — invisible — and are now black on platinum.
- **Khata:** the customer sheet header name and phone ellipsize (a two-number phone overflowed the header); Items-mode line rows give quantity and line total wider one-line cells so six-figure totals no longer wrap mid-number.
- **Daily Cash / Day Udhaar / closing:** the Pool transfer and Adjust sheet titles wrap instead of overflowing beside the close button on long weekday names ("Adjust yesterday's saved cash · Wednesday, …"); on Day Udhaar linkable rows the amount now sits above "Link to customer" instead of crushing the name column; the late-closing Yesterday/Today chips take their natural width and wrap, so the date being chosen is no longer clipped.
- **Checkout / Transactions:** a long customer name with phone ellipsizes in the payment modal instead of overflowing beside Change; the Transaction Details title is no longer crushed to "Trans…" by its header buttons; transaction item rows wrap barcode + quantity/price instead of overflowing, and a long category chip ellipsizes instead of squeezing the product name.
- Every other screen was checked and already guards its cards (dashboard closing/statement cards, Offline/Online Cash sheets, daily closings, expenses, catalog, settings, khata photo review, repair sheet): no change needed there. 3 new widget tests pin the Delivery labels, the export icon contrast, and a narrow-sheet no-overflow layout with long names/titles and large amounts. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.202] - 2026-12-14

### Fixed

- **The Offline/Online Cash sheet now labels wasool so its rows reconcile with the total (your message: "Why is it showing 14510?").** On Dec 14 the counted drawer was Rs. 8,850 and the sheet showed Unbilled cash Rs. 14,510, Cash Khata Wasool Rs. 1,155 and Total Offline In Rs. 14,510 — correct money (8,850 counted + 5,660 paid out of today's drawer added back; the 1,155 was same-day wasool already inside the count), but the rows read as if they should add to 15,665. The wasool row is now split by the credit it repaid: same-day wasool reads "Cash wasool (today's credit — already counted in unbilled cash)" once the day is counted (before a count it is a plain recorded inflow in the total, so the label says only "today's credit"), and older wasool — which the sheet never showed before — reads "Cash wasool (older credit — to previous cash, not in total)". The online side mirrors it ("already counted in unbilled online" / "to previous online, not in total"). A leg shows only when non-zero; with no wasool the plain zero row stays. The column captions say the same in plain words. Display only — no figure, total, sale or balance changes anywhere. Desktop parity is a follow-up: the desktop Daily Cash view has the same unlabelled wasool rows beside its totals. 10 new widget tests (same-day only, older only, both legs, neither, and the before-a-count label, on both sides; totals pinned unchanged). The adversarial review verdict is CONCERNS (no BLOCK): no on-device proof yet, and the desktop labels follow. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.201] - 2026-12-13

### Fixed

- **Fix-forward of v2.7.200 (Android tag run 49104270828 failed, tag not moved): 3 of the new tests failed on the confirm/undo copy — it read "Add Rs. 1,200 to drawer" without the article. My copy bug, not app logic — the tests caught it.** The copy now uses a sentence-form bucket label ("to the drawer" / "from yesterday's saved cash"), with a regression test pinning the article. The v2.7.200 fixes ship here unchanged: the correction dialog targets yesterday's saved cash (the pile) as well as the drawer, and a correction save is server-verified before it reports saved. 11 new tests in total (10 from .200 + 1 regression test). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.200] - 2026-12-13

### Fixed

- **A correction can now target yesterday's saved cash (the pile), not only the drawer (your message: "Implement the feature for yesterday saved cash as well", after picking option A).** The correction dialog has a target picker — Drawer (the old behaviour, still the default) or Yesterday's saved cash. The confirm screen names the target ("Add Rs. 1,200 to yesterday's saved cash on Sunday, 13 Dec 2026"), the corrections list shows the bucket on every row, and the undo posts the opposite correction to the same bucket. A saved correction moves the pile by the same amount a drawer correction moves the drawer — the closing moves by the same amount either way, it carries forward into every later day, and the drawer and the sale never move: pile money is never in the counted drawer take, so it cannot enter the unbilled-sale inference, and it never pairs with a drawer deposit. The roll-forward on the closing section and the pile-availability guard both count the saved half, so they still reconcile exactly. Old corrections without a bucket still read as drawer corrections — no figure changes. Desktop parity is a follow-up: the desktop still folds every correction into the drawer (totals agree; the deposit cap and the label there will follow).
- **A correction save is now proven on the server before it reports saved.** The correction write used a bare save that could resolve from the phone's local copy while the server never got it — the same hole the khata and cash-movement writes had. It now uses the same server-verified guard (fresh server read proves the correction landed), and a retry after a stalled save reuses the same record so it can never add the correction twice; the undo does the same. No new Firebase rules were needed (the corrections node has no field whitelist — one new `bucket` field on the same node, nothing deployed).
- 10 new tests: saved correction moves pile not drawer, closing identical either way, carry-forward to the next day on open and closed days, saved correction never pairs with a drawer deposit, undo keeps the bucket, legacy no-bucket records read as drawer, the bucket rides into the list, confirm copy per target, and the undo dialog naming the pile. The adversarial review verdict is CONCERNS (no BLOCK): no on-device proof yet — the Rs. 1,200 Dec 13 correction still needs saving on the phone with "Yesterday's saved cash" picked; desktop parity is queued as a follow-up. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.199] - 2026-12-13

### Fixed

- **Whole-app sweep from the new skills (adversarial review of the whole app — verdict: CONCERNS). Checkout is faster on big bills.** The stock update ran one round trip per line item, one after another — a 20-line bill waited for 20 trips before the sale finished. Lines are now grouped by product and the stock updates run together, so a big bill costs about one trip instead of twenty. The safety is unchanged: each update is still an atomic transaction that retries on conflict (the review's "parallelisation is unsafe" worry was checked and disproved — concurrent transactions on different products cannot interfere, and grouping leaves exactly one transaction per product), and the phone/desktop stock-sync contract is untouched. A skipped update still names the product and never blocks the sale.
- **A stalled network can no longer hang a backup, a backup list, or a download forever.** None of the Google Drive calls had a time limit. Every Drive call now gives up after 30 seconds (15 for the tidy-up) with a plain-words message instead of spinning silently.
- **A brief network blip no longer makes a save report "could not verify".** The server-truth check that proves a write landed now retries once when the answer is a 429 or a server error, or when the network drops mid-read. A refused read (403) is still final and never retried.
- **Sign-in errors no longer tell anyone whether an email has an account.** "No account found with this email address" versus "Incorrect password" gave that away; both now say the same thing.
- **The Gemini key no longer travels in the web address.** It used to ride in the URL, where it can land in logs; it now travels in a header, like the NVIDIA key already did.
- **The dashboard now measures its own slowest steps instead of guessing.** The recompute time on every dashboard load and the checkout stock time are now recorded on the phone (a readable diagnostics line follows in the next update). Nothing about the figures changed — the dashboard recompute itself is untouched until real numbers come back from a phone.
- **The release process can't repeat the v2.7.197 miss.** A version-check script (`scripts/check_release_versions.sh`) now verifies the Flutter version, the desktop version and the SideStore feed all agree before any tag is created, and the Android workflow got the same feed-vs-tag guard the iOS workflow already had. The Electron workflow no longer tries to update the floating "latest-build" release on every push — that release had collected 1,000 files (every push added version-named files and nothing ever deleted them) and GitHub refused any more, which is why every Electron run on main failed while tag runs worked. Releases now happen from tags only; the phone and desktop install from tag releases as before. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

### Tests

- 24 new tests: stock grouping (duplicates summed, custom items skipped, a 20-line cart collapses to its distinct products), the timing recorder (slowest-wins, run counts, plain-words slowest line), the REST retry (500-then-200, 500-twice, 403 never retried, network failure then 200), the Drive timeout (a hung list times out instead of hanging forever), the auth messages (unknown-email and wrong-password identical), and the Gemini header (key in the header, never in the URL). The review also re-checked the money math (no figure or rule error), the backup prune (newest 30 kept, deletes up to 5 a run — sound), and the AI error paths (12s timeout, plain-words failures, keys in secure storage).

## [2.7.198] - 2026-12-12

### Fixed

- **Fix-forward of v2.7.197 (tag iOS run failed, tag not moved): the release commit bumped pubspec.yaml and package.json but not `livecontainer_source.json`, so the iOS version guard refused the tag ("feed version is 2.7.196 but the tag is 2.7.197"). My release-process miss, not app code — no app change in this version beyond the feed bump.** The .197 fixes ship here: the stale-read hole that could double a debt is closed (already-linked checks in the link, the move-to-khata and the khata save guard now read server truth first via REST, SDK fallback, never skipping the check; the leg matcher lives in one shared place in `khata_utils`); an empty sale re-read (zero total, no items, no payments) is treated as "not found", so the checkout retry can no longer cache it and skip the khata leg and the move can no longer write a Rs. 0 leg; khata saves run their two reads (tombstones + ledger) and the launch repair its three reads in parallel instead of one after another, with server verification unchanged. 10 new tests in `test/link_sale_to_customer_test.dart` (1,648 total, all passing on the .197 tag Android run — the only .197 failure was the iOS guard above). The review also checked the daily-cash money math (no figure or rule error found) and the auth/allowed-admins paths (no secret or access-control issue). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.197] - 2026-12-12

### Fixed

- **Refinement pass from the new skills (adversarial review of the link, outbox, money-math and auth paths — verdict: CONCERNS). The stale-read hole that could double a debt is closed.** The "already linked?" checks trusted the phone's own SDK read — the same read that returned an all-zero sale for Bablo's Rs. 2,310 bill on Dec 12. A stale snapshot hiding an existing leg would let the link, the move-to-khata, or a khata save mint a second leg for the same sale. All three checks now read server truth first (a direct REST read, the same proof the app already trusts for "saved") and fall back to the SDK read only when REST is unreadable — never to skipping the check. The leg-matching logic also moved into one shared place (`khata_utils`) instead of living in three copies, so the service, the link repair and the tests all read the same matcher. No money rule changed; Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.
- **A stale all-zero sale re-read can no longer skip the khata leg or write a Rs. 0 leg.** The same bad read could be cached by the checkout retry (its method defaults to Cash, so the leg step was skipped) or make "move to khata" flip the sale and write a Rs. 0 leg. An empty re-read — zero total, no items, no payments — is now treated as "not found": the retry finishes the write under the claimed id exactly as for a missing sale, and the move refuses plainly. A real bill always carries at least one figure (a fully discounted bill still has items), so no real sale is affected.
- **Khata saves are faster with no verification weakened.** The two reads on every khata save (deleted-entry tombstones + the ledger) and the three reads on the launch repair (customers, khata, deleted) ran one after another; they now run in parallel. Every write still needs its REST server proof before it reports saved — nothing about verification changed.

### Tests

- 10 new tests in `test/link_sale_to_customer_test.dart`: the empty-read detector (all-zero, Bablo stale-total, normal, discounted and payments-only bills) and the shared leg matcher (key-prefix, method-marker, no match, case-insensitive, null/empty/non-map ledgers). The review also checked the daily-cash money math for correctness and found no figure or rule error, and checked the auth/allowed-admins paths and found no secret or access-control issue.

## [2.7.196] - 2026-12-12

### Fixed

- **"Link to customer" still refused Bablo's Rs. 2,310 bill on .195, installed and confirmed: "Could not link: Bad state: Cannot link Rs. 2310 to a bill of Rs. 0."** The .195 guard corroborated the bill from items and payments, but it still trusted the one-shot SDK re-read in `getSaleById` — and that re-read returns an all-zero sale (total 0, no items, no payments) for 1797090829616, while the server holds the sale in full and the app's own sales stream parses it correctly (the Day Udhaar row itself shows Rs. 2,310). The link no longer depends on the re-read at all: the Day Udhaar row now carries the Sale as the stream parsed it (`UdhaarBreakdownEntry.sale`, set for unmatched-sale legs only), the screen passes it into `linkSaleToCustomer`, and the guard and the leg write use that sale. The re-read survives only as a fallback when no Sale is supplied. Guard logic unchanged (`linkAmountRefusal` + `Sale.corroboratedTotal`): still refuses a non-positive amount, an amount above the bill, a missing sale ("not found") and a second link for the same sale. The leg itself is unchanged (key `khata_sale_<saleId>_<ms>`, LOAN, the sale's date, no cash moves, the sale never rewritten). New tests: the breakdown carries the stream-parsed sale on unmatched rows (id, corroborated total 2,310, 11 items, 1 payment) and none on linked rows; the screen's link call carries the sale. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.195] - 2026-12-12

### Fixed

- **"Link to customer" refused Bablo's Rs. 2,310 bill on the phone: "Could not link: Bad state: Cannot link Rs. 2310 to a bill of Rs. 0."** The server holds that sale (1797090829616) at total 2,310 and the Day Udhaar row itself shows Rs. 2,310 — but the link guard trusted only the re-read stored total, and the phone's SDK re-read returned a Sale with total 0. The guard now validates the amount against the sale as corroborated by its own data: the stored total, the items sum (price × qty) and the payments sum, whichever is largest. A link is refused only when the amount exceeds every corroborating figure; a non-positive amount is still refused, a missing sale is still "not found", and a second link for the same sale is still refused. The leg itself is unchanged (key `khata_sale_<saleId>_<ms>`, LOAN, the sale's date, no cash moves, the sale never rewritten). New tests: the exact 1797090829616 shape (11 items summing to 2,310, one Khata payment of 2,310, stored total 0) links; stale-total, payments-only, discounted-bill and all-zero corroboration cases; over-bill and non-positive refusals. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.194] - 2026-12-12

### Fixed

- **Fix-forward of v2.7.193 (tag Android failed, 1,619 passed / 3 failed, tag not moved): the same three link-flow tests — and the app bug they exposed is real this time.** The handler awaited the alias-memory read (secure storage, a platform-channel call) BEFORE opening the picker; in the test environment that read never completes, so the picker never opened even after thirty poll pumps — the sheet was never the problem, the wait before it was. The picker now opens at once and the alias suggestions load into it when the read lands (a failed or slow read just means no alias suggestions; fuzzy matching still works). On the phone the read lands in milliseconds, so the picker behaves exactly as before, only it can no longer be held closed by a slow read. No behaviour change from .193 otherwise: the link-a-khata-bill repair and the cleanup hardening are exactly as built in .189. Tests: 1,622 (15 new in `test/link_sale_to_customer_test.dart`). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.193] - 2026-12-12

### Fixed

- **Fix-forward of v2.7.192 (tag Android failed, 1,619 passed / 3 failed, tag not moved): the same three link-flow tests, now fixed at the root, plus the app bug they exposed.** (1) The picker reused the screen's already-listened customer/quick-ledger streams — a single-subscription stream cannot be listened to twice, so the picker's list could never populate. The picker now subscribes to fresh streams from the service when it opens (the checkout picker's pattern); the screen keeps its own streams for its list. (2) The tests also waited wrong: the handler loads alias memory through a platform-channel read that completes without scheduling a frame, so `pumpAndSettle` alone returns before the picker opens — the tests now poll until the customer is on screen. No behaviour change from .192 otherwise: the link-a-khata-bill repair and the cleanup hardening are exactly as built in .189. Tests: 1,622 (15 new in `test/link_sale_to_customer_test.dart`). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.192] - 2026-12-12

### Fixed

- **Fix-forward of v2.7.191 (tag Android failed, 1,619 passed / 3 failed, tag not moved): three of my own widget-test failures, not app behaviour.** The link-flow tests tapped "Link to customer" and called `pumpAndSettle`, but the handler first loads alias memory through a platform-channel read, which completes without scheduling a frame — `pumpAndSettle` returned before the picker opened, so the customer was never found. The tests now give that read a turn (pump, then settle) before looking for the customer. No app behaviour change from .191 otherwise: the link-a-khata-bill repair and the cleanup hardening are exactly as built in .189. Tests: 1,622 (15 new in `test/link_sale_to_customer_test.dart`). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.191] - 2026-12-12

### Fixed

- **Fix-forward of v2.7.190 (tag Android failed, 1,607 passed / 1 failed, tag not moved): one of my own test errors remained.** The single failure was the new test file not loading: `const day = DateTime(2026, 12, 12)` does not compile in this toolchain — the same DateTime-in-a-const-context error that sank .189's `const DayUdhaarBreakdown` (both failures point at a `DateTime` inside a const expression). It is now `final`. No behaviour change from .190 otherwise: the link-a-khata-bill repair and the cleanup hardening are exactly as built in .189. Tests: 1,622 (15 new in `test/link_sale_to_customer_test.dart`). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.190] - 2026-12-12

### Fixed

- **Fix-forward of v2.7.189 (tag Android failed, 1,416 passed / 24 failed, tag not moved): two of my own compile errors, not app behaviour.** (1) I defined `saleIdFromKhataSaleKey` in `lib/models/daily_cash.dart`, but the helper already existed in `lib/core/utils/khata_utils.dart` — same key parsing, plus a 'Khata Bill #<saleId>' method-marker fallback — so `firebase_service.dart`, which imports both files, failed with an ambiguous import and 23 test files would not load. The duplicate is deleted; `dayUdhaarBreakdown` now reuses the shared helper (key + method), which also claims method-marked entries. (2) The new test file built `DayUdhaarBreakdown` with `const`, which does not compile there — now plain constructions, like the existing Day Udhaar tests. No behaviour change from .189 otherwise: the link-a-khata-bill repair and the cleanup hardening are exactly as built there. The .189 changelog's stated 1,621 tests was never achieved (the tag build failed at compile); .190 carries 15 new tests in `test/link_sale_to_customer_test.dart` (one more than .189's 14: the method-marker fallback case), 1,622 total. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.189] - 2026-12-12

### Added

- **Link a khata bill to its customer (user, 2026-12-12 20:56 PKT: "It saves the bill as walk in customer" / "Fix them").** On v2.7.185 a khata bill could land with no ledger entry: the post-sale cleanup threw "Cannot remove from an unmodifiable list" after the sale landed and aborted the sale before the khata leg, so the bill showed on Day Udhaar as "Bill, no khata entry" and the money was owed by nobody on paper. Six such bills were proven live (no leg in any of 29 ledgers, 2-pass scan): Rs. 2,310 sale `1797090829616` (2026-12-12 20:53:50 — the user confirms this one was Bablo's, record `1790573660955`) and five Rs. 30 sales `1797071921761`, `1797071943923`, `1797071961714`, `1797071985361`, `1797072028896` (two stamped 2026-12-12 15:39, three backdated to 2026-12-08 noon; the two 15:39 ones were separate people, NOT Bablo's — the five customers are unknown). Each "Bill, no khata entry" row on the Day Udhaar screen now offers "Link to customer": a picker with full customers AND quick ledgers (merged rows, same as checkout), a free-text quick-khata name, and the photo flow's alias/fuzzy matching ("mamu" -> Jamshad Mamu, "Shoaib" -> Shoaib Ries, unknown names picked once and remembered, never guessed). Confirm writes the missing leg — key `khata_sale_<saleId>_<ms>`, type LOAN, amount = the row's credit share (the sale total for a full-khata bill), name stamped as the sale's customer (`quick_name` for quick ledgers), book date = the sale's own date, so a backdated bill links onto its own day's Day Udhaar card (the three Dec 8 bills are reachable on Dec 8's card). Server-verified with REST proof, same discipline as all verified writes; an unconfirmed link reports Pending, never saved. The sale itself is NOT rewritten and NOT re-counted, and the day total never moves — the leg amount equals the row amount it replaces. **No cash movement:** the leg is goods on credit, NOT a Money loan — it touches no drawer, no pile, no cash-in, no cash-out; a manual Money loan must never be used to recover these bills (that would record cash leaving the drawer that never left). **Idempotent:** a sale that already has a linked entry is refused plainly and nothing is written — a second link attempt is a no-op, and the linked row shows the picked customer with no Link button. A partial-amount leg (the credit share of a split bill) claims its sale by the `khata_sale_` entry key, so the day never counts the leg twice. The .188 access-approval queue is untouched; the two small Firebase Console node-rule additions (`allowed_admins`, `access_requests`) are still needed before it works on his phone. Vendor payment edit/delete paths untouched (closed chapter). Closing/drawer/pile computation untouched (the drawer-vs-pile display question is still open with the user). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,621 (14 new in `test/link_sale_to_customer_test.dart`: key parsing, partial-amount leg claims its sale, full-amount link keeps the day total, backdated bill on its own day only, leg moves no cash/online/saved cash, cleanup helper never throws on an unmodifiable list, Link button fires with the entry, linked row names its customer, sale-linked rows offer no link, and the picker -> confirm -> link flow with success, refusal and pending outcomes). Honest limit: the live link flow is a device check, not CI — on his phone, link the Rs. 2,310 bill to Bablo on Dec 12's Day Udhaar card, link the two 15:39 Rs. 30 bills to their people, link the three backdated Rs. 30 bills on Dec 8's card, and a second link attempt on any of them must refuse plainly; new khata bills must land with their legs and report success.

### Fixed

- **Hardening: a post-sale cleanup failure can never again silently skip the khata leg (the .185 consequence).** `removePendingWriteByKey` (new pure helper in `lib/core/utils/pending_outbox.dart`) wraps the removal in try/catch and returns whether anything was removed; `_removePendingByKey` now delegates to it, so a throw in cleanup cannot abort `processMobileSale` before step 3. The helper is covered at unit level (an unmodifiable list returns false and never throws); the full end-to-end (a cleanup failure during a real `processMobileSale`) remains a device check, not CI, because no fake-Firebase-DB harness exists — the service wiring is proven on his phone, as with all verified writes.

## [2.7.188] - 2026-12-12

### Fixed

- **Fix-forward of v2.7.187 (tag Android failed, 1,603 passed / 4 failed, tag not moved): four of my own new-test bugs in the .187 access-requests code, not app behaviour.** (1) The two `watchStatus` live-transition tests approved/denied in the same microtask as subscribing, so the approval landed before the stream's initial check ran and the stream (correctly) never emitted `pending` — the tests now wait for the initial pending emission before the owner acts. (2) The two requester screens repeated their AppBar title as a body heading ("Waiting for approval" / "Not approved" twice on screen), so `find.text` found two widgets — the duplicated body headings are removed; the AppBar title is the heading. No behaviour change from .187 otherwise: the access-approval queue is exactly as built there. Tests: 1,607 (18 new in `test/access_requests_test.dart`).

## [2.7.187] - 2026-12-12

### Added

- **Access-approval queue for Allowed accounts (user, 2026-12-12: "Can you make it so that the account that accesses this application gets shown waiting for approval and in this screen it shows accounts waiting for my approval", with the Allowed accounts screen showing "Could not load the list: [firebase_database/permission-denied]").** A Google account that signs in and is not the owner and not on the allowed list is no longer signed out on the spot with a bare error: its sign-in records exactly one access request in the new `access_requests` node (key = the email, value `{email, requestedAt}` — a re-sign-in never duplicates it) and the session goes to a plain "Waiting for approval" screen instead of the shop. The requester sees no shop data: the dashboard never mounts for a non-allowed account, and the database rules refuse its reads. The owner's Settings > Allowed accounts screen gains a "Waiting for approval" section listing pending requests (email + when requested) with Approve and Deny per request: Approve adds the email to `allowed_admins` and clears the request; Deny clears the request only. Status on next app start / sign-in: allowed -> full access; request on file -> waiting screen; request gone and still not allowed -> plain "Not approved" screen with "Request access again" and Sign out. The waiting screen flips live — to the shop the moment the owner approves, to "Not approved" the moment the owner denies — no restart needed, because the gate watches the account's own request entry. A denied email is never silently re-requested by signing in again; it must ask again explicitly. A requester sees only their own status: the rules let an account read and write ONLY its own request key; the whole node is owner-only, and the service enforces the same at the call site. **Two small Firebase Console node-rule additions are still needed before this works on his phone (the repo `database.rules.json` is NOT deployed and this feature never depends on it):** `allowed_admins` owner-only read/write (`auth.token.email === 'saim.suhail.5@gmail.com'`) with an `$entry` read for the entry's own account, and `access_requests` owner-only read/write at the node with an `$entry` read/write for the entry's own account only. Until those two rules are pasted, the Allowed accounts screen keeps showing permission-denied and requests cannot reach the owner — a request whose write fails is remembered on the phone, so the waiting screen stays on "waiting" with a "could not be sent yet" note and a retry instead of flipping the account to "not approved". Vendor payment edit/delete paths untouched (closed chapter). Closing/drawer/pile computation untouched (the drawer-vs-pile display question is still open with the user). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,607 (18 new in `test/access_requests_test.dart`: one request per email, owner/allowed never write a request, failed write stays pending with retry, approve moves the email to the allowlist and clears the request, deny clears the request and never touches the allowlist, oldest-first listing, non-owner cannot list/watch/approve/deny, denied-then-sign-in does not re-request, force re-request works, watchStatus flips pending -> allowed and pending -> denied live, owner allowed / blank denied, and widget tests for the waiting screen, the not-approved screen and the owner-only pending section). Honest limit: the live approve-while-waiting flip and the Console-rules flow are device checks, not CI tests — a second Google account signs in and sees "Waiting for approval" with no shop data, the owner sees it in "Waiting for approval" and taps Approve, the requester's screen flips to the shop without a restart; a Deny flips it to "Not approved".

### Fixed

- **Regression in v2.7.185 (user screenshots 2026-12-12 18:01/18:02/18:05 PKT: "Adding bill failed", "Payment failed", "Khata entry failed" — all "Unsupported operation: Cannot remove from an unmodifiable list"): every verified write reported failed AFTER it had already landed on the server.** Root cause: the offline outbox handed the service unmodifiable lists — `mergePendingWrites` wrapped both of its branches in `List.unmodifiable`, and `PendingOutboxStore.load()` returned `const <PendingWrite>[]` when the file was missing or corrupt — so `_removePendingByKey`'s `removeWhere`, which runs after the write lands to clear its pending item, threw. Live proof: Shani Wholesale PO 1796483034803 — the "failed" bill (Rs 570, entry 4, 18:01:03) and the "failed" payment (Rs 570, payment 4, 18:02:45) both landed; the PO is now 12,210 billed / 12,210 paid, status Paid. Do NOT tap Retry on those two — they are already on the server. The khata entry that failed ~18:05 was not found on the server, so it most likely never landed — one Retry (same key, cannot double-add) once .186 is installed. Fix: the internal outbox list stays growable at all times (the merge returns a growable list; the store returns growable lists); the public `pendingOutbox` getter stays an unmodifiable view — the read-only boundary is unchanged. No change to the verified-write discipline: a write still reports success only after server proof; pending still shows Pending; duplicate guards unchanged. Vendor payment edit/delete paths untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,589 (6 new regression tests in `test/pending_outbox_test.dart`: merged/deduped lists stay growable under `removeWhere` and index assignment, store load with no file or a corrupt file returns a growable list, and a simulated verified write — load, enqueue, clear by key — returns success). Honest limit: the public getter's un_modifiability is verified by inspection, not CI, because the service needs live Firebase; the live land-then-clear path is a device check — a vendor bill, a vendor payment and a khata entry must each land AND report success with no banner, and a pending entry must still show Pending and clear on landing.

## [2.7.185] - 2026-12-12

### Fixed

- **Fix-forward of v2.7.184 (tag Android failed, tag not moved): the two scroll-test fakes of FirebaseService did not stub the outbox surface the .183 screens now subscribe to.** `VendorsScreen`, `CustomersKhataScreen` and `VendorPODetailsSheet` listen to `outboxVersion` and read `pendingOutbox` while building, so pumping them against the old fakes threw `NoSuchMethodError` in `_FakeFirebaseService.noSuchMethod` and the screens rendered nothing (11 widget tests failed: 6 in `vendor_khata_scroll_test.dart`, 5 in `vendor_po_details_sheet_scroll_test.dart`). Both fakes now answer `outboxVersion` (a `ValueNotifier<int>` at 0) and `pendingOutbox` (empty) — these scroll tests cover layout, not pending rows. No app behaviour change from .184 otherwise: the offline outbox extension and the pending-counts rule are exactly as built in .183. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,583 (42 new in .183: 13 pending-inclusive display-delta tests in `test/pending_outbox_test.dart`, 29 in new `test/pending_outbox_ext_test.dart`).

## [2.7.184] - 2026-12-12

### Fixed

- **Fix-forward of v2.7.183 (tag Android failed, tag iOS failed, tag not moved): one real compile error of mine in the .183 vendor PO sheet, plus two of my own new-test bugs.** (1) In `VendorPODetailsSheet.build`, the local `final po` (the pending-inclusive display PO) shadows the widget field `po` for the whole builder body, so the earlier `final serverPo = po;` was "referenced before it is declared" — it now reads `this.po`, and the local shadow below it is unchanged. This one error broke the Android unit-test compilation and the iOS build. (2) The cash-movement duplicate test expected the describe wording 'cash deposit already recorded', but the real wording is 'Rs 5000 cash deposit · cash already recorded (12 Dec 2026).' — the test was wrong, the wording was right. (3) The whole-PO duplicate test gave the server entry the same id (9) as the pending item's own entry id, so own-key exclusion correctly returned null — the server entry now carries id 10. No behaviour change from .183 otherwise: the offline outbox extension and the pending-counts rule are exactly as built there. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,583 (42 new in .183: 13 pending-inclusive display-delta tests in `test/pending_outbox_test.dart`, 29 in new `test/pending_outbox_ext_test.dart`).

## [2.7.183] - 2026-12-12

### Fixed

- **Offline outbox now covers expenses, cash movements, vendor writes and daily closings (user, 2026-12-12: "Fix where its weak", after .182 covered only khata + sales).** The four write paths .182 did not cover queue exactly like khata and sales do: a write that cannot be server-verified because there is no usable connection is stored durably on the phone with its minted-once key, shows at once as Pending (chip + amber border + banner, tap → Retry now / Discard / Close), auto-flushes FIFO on reconnect through the normal verified paths with the SAME key and REST server proof, and never double-adds. A server-refused write (permission-denied) still fails plainly and is never queued. **New rule (user: "a wasool should deduct even before it gets online"): a pending entry now COUNTS in the shown balance/total at once — a pending wasool deducts from the customer's balance right away, a pending loan adds, a pending sale counts in the day's figures, a pending expense adds to the expense total, a pending cash movement moves the pool nets, a pending vendor bill/payment moves the PO totals, a pending closing counts in its day's total — always with an amber "Pending" marker next to the figure (ledger detail, list, TOTAL UDHAAR and the equivalent figures), and NEVER reported as saved.** List and detail compute the pending-inclusive figure in one place (confirmed + pending delta), so they cannot disagree and landing never moves the shown figure (the pending row is removed at the same moment the server ledger gains it). Discarding a pending entry reverts the figure with a plain-words notice; it never silently stays deducted and never silently reverts. A "Possible duplicate" entry still counts (marked pending + duplicate) until the user decides; Discard reverts it, Send anyway keeps it once it lands. The stored/server balance is still only moved by confirmed writes. **Flush-time duplicate check extended to the new kinds (same rule as .182: check, flag, never silently drop):** expense = same day + same amount + normalized label; cash movement = same day + same amount + kind + source pool; vendor payment = same day + same amount + method; vendor bill = same day + same amount on the PO; daily closing = a closing for the same date already on the server → flag, never overwrite silently; a counted pile is idempotent and never flagged. Vendor payment edit/delete paths untouched (closed chapter). The v2.7.140 entry-card duplicate guard is unchanged. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,583 (42 new: 13 pending-inclusive display-delta tests in `test/pending_outbox_test.dart`, 29 in new `test/pending_outbox_ext_test.dart` — codec round-trips for the seven new kinds, flush-duplicate cases per new kind, malformed-payload handling, exception wording). Honest limit: this suite has no fake-Firebase-DB harness, so the live flush behaviours are device checks, not CI tests — airplane-mode expense/cash/vendor/closing → pending → back online → lands verified; force-close with a pending entry → still pending after restart; same entry on a second device → flagged as a possible duplicate, not sent; pending wasool deducts at once with the Pending marker, list and detail agree, discard reverts with notice, landing does not move the shown figure.

## [2.7.182] - 2026-12-12

### Fixed

- **Fix-forward of v2.7.181 (tag Android failed 1,538 passed / 3 failed, tag not moved): the last three of my own new-test bugs in the .178 outbox code.** (1) Two exception tests expected the substring 'will send when you are back online', but the message says "you're" (contracted) — the tests were wrong, the message was right. (2) `PendingWrite.fromJson` silently turned a present-but-not-a-map payload ('not-a-map') into an empty map instead of dropping the row; a corrupt payload now drops the row (a missing payload still defaults to empty) — the flush needs the entry/sale JSON inside the payload, so a row without a usable one can never send. No behaviour change from .178 otherwise: the offline outbox, the flush-time duplicate check and the pending UI are exactly as built there. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,541 passed (38 new in .178).

## [2.7.181] - 2026-12-12

### Fixed

- **Fix-forward of v2.7.180 (tag Android failed 1,538 passed / 3 failed, tag not moved): three of my own new-test bugs in the .178 outbox code.** (1) Two exception tests asserted `contains('Pending')` with a capital P, but the message says lowercase 'pending' — the tests were wrong, the message was right. (2) `PendingWrite.fromJson` silently turned a present-but-unparseable amount string ('not-a-number') into 0.0 instead of dropping the row; a corrupt amount now drops the row (a missing amount still defaults to 0.0). No behaviour change from .178 otherwise: the offline outbox, the flush-time duplicate check and the pending UI are exactly as built there. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,541 passed (38 new in .178).

## [2.7.180] - 2026-12-12

### Fixed

- **Fix-forward of v2.7.179 (tag Android failed, tag not moved): four more of my own compile errors in the .178 code, not app behaviour.** (1) The detail sheet destructured the named flush record positionally — `final (sent, stillPending)` — which Dart rejects for named records; now `final (:sent, :stillPending)`. (2) `await` on the synchronous `discardPending` (returns void) — the await is dropped. (3) One test `PendingWrite` was missing the required `createdAtMs`. (4) `const FirebaseException(...)` in three tests — that constructor is not const. No behaviour change from .178: the offline outbox, the flush-time duplicate check and the pending UI are exactly as built there. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,541 passed (38 new in .178).

## [2.7.179] - 2026-12-12

### Fixed

- **Fix-forward of v2.7.178 (tag Android failed, tag not moved): two of my own compile errors, not app behaviour — the tag's Android run failed in Unit Tests before any test ran.** (1) `recordKhataTransaction` calls `_enqueueKhataMoneyPending` on all three pending paths, but that helper was never written — only the `_khataMoneyPending` builder it wraps existed. The helper now exists (one call shape for the three paths). (2) The pending exceptions carry the queued write in a field named `pending`, but `sheet_completion.dart` and the photo sheet read `.item` — the field is now named `item` in both exception classes, matching all three call sites. No behaviour change from .178: the offline outbox, the flush-time duplicate check and the pending UI are exactly as built there. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,541 passed (38 new in .178).

## [2.7.178] - 2026-12-12

### Fixed

- **Offline stopped working after the verification fixes (user, 2026-12-12: "The offline functionality has been striped away from the app" / "it doesn't works offline anymore", with a khata entry failing at 10:55 PKT with the "may already have landed but the connection stalled" banner): he was right.** Since v2.7.151–v2.7.165 no write reports success without server proof, so offline or stalled the verify could not run and the write reported failure instead of saving — and there was no outbox at all, only the Firebase SDK's own queue, which live evidence proved can sit unflushed for 5+ hours and then vanish (the 2026-12-11 entry `khata_1796983845304_1904`, and the 2026-12-12 entry `khata_1797054923181_1815`, live-checked and nowhere on the server). **The offline outbox is built now — pending is a real state, saved is still server proof.** A write that cannot be server-verified because there is no usable connection is stored durably on the phone (one JSON file, atomic write, survives force-close and restart) with its key minted once and never re-minted, and the UI shows it at once as **Pending — will send when you're back online**: the ledger row carries an amber "Pending" chip, a thin amber banner under the balance card counts the pending entries (tap it to retry now), a pending row cannot be swiped away, and tapping it offers Retry now / Discard / Close. **Pending money is never counted as saved money**: balances and totals are computed from server entries only, so a pending udhaar does not raise the balance and a pending wasool does not lower it until the server confirms it. On reconnect the outbox flushes in order, re-issuing each write with its SAME key through the normal verified paths (guard read + REST verify), so a flush can never double-add — the idempotency keys are reused, and the sale-leg flush re-issues with the pending item's own key (a retry of a sale whose leg is already pending reuses that key too, instead of minting a second pending leg). A failed flush item stays pending with its attempts bumped, the loop stops after 2 consecutive failures, and items at 5 attempts wait for a manual Retry; a flush requested while one is running runs once more when it finishes, so an item queued mid-flush is never stranded while the phone stays online. The manual Retry button works exactly as before (same key, guard read + server check + re-issue). A write the server itself refused (permission-denied) fails plainly and is never queued. Checkout shows the pending sale in amber and clears the bill exactly like a saved sale (no receipt for a sale that has not landed); a khata sale whose leg is pending says so in amber; the photo sheet keeps writing the remaining lines when one line goes pending and reports "N of M saved; M pending" instead of the plain success. **Scope: khata Money mode, Items mode and sales.** Expenses, cash movements, vendor writes and closings share the same outbox shape but are NOT in this release — they are the follow-up. **Multi-device duplicate check (user: "What if same entry is done on multiple devices?"):** the idempotency keys stop the SAME attempt flushing twice, but not the SAME entry entered on two devices (each mints its own key). Before flushing a pending khata/sale entry, the server ledger is read (REST, never the SDK cache) and checked for the same customer, same day, same amount and same direction — the v2.7.140 duplicate-guard rule, applied at flush time, when the entering device was offline and could not see the other device's entry. A hit is flagged, never sent and never dropped silently: the row shows a red "Possible duplicate" chip, the banner counts it, and the tap dialog says an entry just like this is already on the server ("Rs 500 loan (udhaar) already on this khata (12 Dec 2026).") with **Send anyway** (a genuine repeat — two Rs. 500 loans to the same person on the same day do happen — sends once with the original key) or Discard. If the server entry that looked like a duplicate is gone, the flag clears on the next flush and the item sends normally; an unreadable server never blocks the flush. Cash/online sales are not duplicate-checked (no ledger entry to match, and identical cash sales in one day are routine). The entry-card duplicate guard (v2.7.140) is unchanged. Vendor payment edit/delete paths untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,541 passed (38 new in `test/pending_outbox_test.dart`: outbox codec, store save/load/corruption, merge ordering, flush duplicate decision for money/leg/sale incl. own-key exclusion and send-anyway, flag round-trips). Honest limit: this suite has no fake-Firebase-DB harness, so the live flush behaviours are device checks, not CI tests — airplane-mode khata entry → pending → back online → lands verified; force-close with a pending entry → still pending after restart; same entry on a second device → flagged as a possible duplicate, not sent.

## [2.7.177] - 2026-12-12

### Fixed

- **Fix-forward of v2.7.176 (tag Android failed, tag not moved): one missing import, not app code — the tag's Android run could not compile `promote_repair_sheet.dart` (`DriveBackupException isn't a type` at two `on` clauses).** The exception class lives in `core/backup_history.dart`, not `core/drive_backup.dart`; the sheet now imports both. No behaviour change from .176: the recursive garbage classification and the Ramzan restore step are exactly as built there. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,503 passed (11 new in .176: 5 recursion cases, 6 restore-helper cases).

## [2.7.176] - 2026-12-12

### Fixed

- **Restore Ramzan (user, 2026-12-12: "Restore ramzan"): the cleanup was blocked by a copy of a copy, and the restore step did not exist yet — both are built here.** The repair sheet refused to run because Ramzan's ledger holds one row that is neither a real entry nor a one-level wrong copy: child `1797010256957` (Naji's new key) is a node whose children are themselves whole ledgers, verified live 2026-12-12. `isLedgerShapedChild` now classifies recursively — a node counts as a wrong copy when any descendant at any depth is entry-shaped (or carries a customer key), bounded at 8 levels so a pathological nest stays unclassifiable and the guard still refuses instead of forcing. The sheet's cleanup can now run for Ramzan; Waleed, Naji and Imam are untouched in this release (their customer records and ledgers are gone as of the 2026-12-12 live check, and the user has not said what removed them). **Restore step (new, Ramzan-first, generic mechanism):** after a victim's cleanup succeeds, "Restore entries" checks the customer record exists (refuses in plain words when it does not — the Waleed/Naji/Imam situation), lets the user pick a Drive backup (the Dec 8 file `ssmart-pos-backup-20261208-1229-phone.json` by default) via the existing download path, and shows a read-only preview — the victim's entries from the backup under their quick key (original keys kept, backup-tombstoned rows excluded) plus the paper-book rows (Ramzan Dec 9: 70, 40; Dec 10: 35, 50, 10; Dec 11: 70 — Rs. 275, all udhaar, noon book-date timestamps, one fresh key per row minted once and reused on retry) — before anything is written. Confirm calls the existing `restoreKhataEntries` (presence-checked first, never double-adds, server-verified per row), then shows per-row outcomes and the fresh balance. Nothing is invented; a row the preview did not show is never restored. Vendor payment edit/delete paths untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,503 passed (11 new: 5 recursion cases, 6 restore-helper cases).

## [2.7.175] - 2026-12-12

### Fixed

- **Drive backup list still fails after allowing everything (user, 2026-12-12: "I allowed everything" on v2.7.174): the cause was never the permission — it was the missing `spaces` parameter.** The `files.list` calls in `listDriveSnapshotsWith` and `_prune` built the URL as `drive/v3/files?q='appDataFolder' in parents and ...` and never passed `spaces`, so the request defaulted to the `drive` space — and a token carrying only `drive.appdata` has no access to that space, so Google answered exactly "The granted scopes do not give access to all of the requested spaces." That is why the upload worked (creating a file with `parents: ['appDataFolder']` never queries a space), why removing the app's third-party access changed nothing, and why the .174 freshly-prompted-token retry still failed. Both list URLs now pass `spaces=appDataFolder` (the `q` filter is unchanged — it narrows within the space). The .174 `driveGetWithScopeRetry` retry is kept as-is as a safety net; no auth redesign — the sign-in initialisation and `authorizeScopes` flow were checked in .174 and are correct. The download path (`files/<id>?alt=media`, fetches by ID, no space query) and the upload path are untouched. Vendor payment edit/delete paths untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,492 passed (1 new: list request carries `spaces=appDataFolder`); the prune URI is not reachable in tests (`_prune` is private and calls `http.get` directly).

## [2.7.174] - 2026-12-12

### Fixed

- **Fix-forward of v2.7.173 (tag Android failed, tag not moved): three of my own new tests were wrong, not the app code — the tag's Android run reported 1,488 passed, 3 failed.** All three were the `accessNotConfigured` cases: the test bodies used a humanised `"message": "Access Not Configured. ..."` string, but Google's real error body carries the camelCase reason field (`"errors": [{"reason": "accessNotConfigured", ...}]`), which is what both the app code and `isDriveScopeError` match — so the tests saw a scope retry (or the generic error) where the code correctly saw the API-disabled case. The three bodies now carry the real `reason` field. No app-code change in this release; the scope-403 retry and the plain-words `drive-scope-denied` error are exactly as in .173. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,491 passed.

## [2.7.173] - 2026-12-12

### Fixed

- **Drive backup list still fails after a successful backup (user, 2026-12-12: "It backs up successfully but same issue in read" + "Failed" after removing the app from the Google account's third-party access):** "Back up now" worked — its token carried the `drive.appdata` scope, so the upload to appDataFolder landed — yet the list kept failing with "Could not list the Drive backups (403). Google Drive says: The granted scopes do not give access to all of the requested spaces." The read path (`_readAccessToken`) trusted the saved silent login whenever it yielded a token and only then fell back to the prompting path, so a stale saved login that lacked the scope failed the list forever without ever asking Google again — and removing the app's third-party access did not fix it either, so the stale-token hypothesis alone does not explain the device behaviour. The fix is robust to both causes: the list and download reads now go through `driveGetWithScopeRetry` — on a scope/permission 403 (conservatively, any 403 except `accessNotConfigured`, which is a Cloud-project config problem no sign-in can fix) the read retries ONCE with a freshly prompted token (`_driveAccessToken`, explicit `authorizeScopes([driveAppdataScope])` plus the owner-account check), never a loop; when the first attempt already prompted, a scope failure is returned as-is instead of prompting twice. If the prompted token also fails with the scope wording, the error now says so in plain words — "Google Drive still did not give this app permission to open its backup folder, even after signing in again. Make sure the owner account is the one signed in, and that Drive permission is allowed for this app in the Google account, then try again." (code `drive-scope-denied`) — instead of a bare status. A non-scope failure (server error, unreachable, cancelled sign-in, declined permission, wrong account) is never retried through prompting, and a storage or rate-limit 403 still reports its own reason after the retry. The read-token resolution is unit-testable like the manual path already was (`listDriveSnapshotsWith` / `downloadDriveSnapshotWith` / `driveGetWithScopeRetry` with injectable token providers and HTTP fetch; no token value is ever logged or exposed). Also checked the sign-in initialisation: `GoogleSignIn.instance.initialize(serverClientId: ...)` is called with no scopes everywhere (auth service and Drive flows alike), so sign-in requests only the default scope and `drive.appdata` is requested incrementally via `authorizeScopes` — that is the correct v7 pattern and the successful upload proves the prompting path can obtain a scoped token, so no auth redesign; the defect was the read path never re-asking. Backup/upload flow, restore full-replace semantics, and the `drive.appdata`-only scope are unchanged. Vendor payment edit/delete paths untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,491 passed (21 new: scope-error classifier, scope wording, 8 retry-behaviour tests, 5 list tests, 2 download tests).

## [2.7.172] - 2026-12-11

### Fixed

- **Fix-forward of v2.7.171 (tag Android failed, tag not moved): two of my own new tests were wrong, not the app code — the tag's Android run reported 1,459 passed, 2 failed.** (1) `promote_repair_test.dart` expected the garbage keys in ledger-insertion order, but `buildPromoteRepairPlan` sorts them — the expectation is corrected to the sorted order. (2) `customer_identity_test.dart` read `row.customer.name`, but `mergeRows` returns rows that carry `name` directly — corrected to `row.name`; the same file also failed to load on that error, so its 10 tests never ran on .171. No app-code change in this release; the promote guard, repair sheet, identity rule and Drive surfacing are exactly as in .168/.171. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,470 passed.

## [2.7.171] - 2026-12-11

### Fixed

- **Fix-forward of v2.7.168 (tag Android failed, tag not moved): my repair code added a second `_persistKhataBalance` in `firebase_service.dart` without noticing one already existed (the save paths' best-effort persist) — the tag's Android run failed to compile with "'_persistKhataBalance' is already declared in this scope" and 24 test files failed to load on that same error.** The repair/restore persist is now `_persistKhataBalanceVerified` (server-verified via `runWriteWithVerify`, as the repair requires) with both repair call sites updated; the save paths' `_persistKhataBalance` is untouched. No change to the promote guard, the repair sheet, the identity rule, or the Drive surfacing — the .168 code is otherwise exactly as tagged. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: the tag's Android run reported 1,459 passed, 2 failed — two of the new tests were wrong (see v2.7.172), so the suite first passed whole there at 1,470.

## [2.7.168] - 2026-12-11

### Fixed

- **Making a quick ledger a full customer wiped its history (user, 2026-12-11: "When i made them a full customer the record went away" + "Zero" + "There are others as well"):** promoting Waleed, Naji, Ramzan and Imam (22:30–22:31 PKT) copied other customers' whole ledgers under each new customer and deleted the real one — each new ledger held 16–19 nested copies of other people's ledgers (e.g. Ramzan's held Sahib Khan's full 7 entries), each parsing as a 0-amount entry, so the sheet showed rows of +Rs. 0 and balance 0. The promote code read correctly, so the exact runtime trigger is unproven — the fix holds regardless: `promoteQuickKhata` now validates the ledger snapshot before building any write — every child must look like a khata entry (amount + type + timestamp, key starting with `khata_` or otherwise plausible), and ANY ledger-shaped child (a Map whose own children are entries, or a key that is a customer key / starts with `quick_` / is a bare numeric customer key) makes it REFUSE with a plain-words error and change nothing — no copy, no delete, no tombstone, no customer record. It also refuses when the read entry count disagrees with the count the promote dialog showed (passed in as `expectedEntryCount`). The same shape check guards `deleteQuickKhataLedger`, so a whole-book-shaped read can never tombstone customer keys as if they were entries. The four victims' real entries are still gone from the server — this release does not invent them back. It ships the cleanup as a deliberate, user-triggered repair (Khata screen menu → "Repair promoted ledgers"): it first plans read-only (per victim: wrong copies + junk tombstones to delete, real entries added since to keep), then on Confirm deletes ONLY the nested garbage children under `customer_khata/<newKey>` and the junk tombstones under `deleted_khata_entries/<victimQuickKey>/`, leaves the four customer records in place, and server-verifies every delete (REST) before reporting it cleaned; a ledger holding rows that are neither real entries nor wrong copies blocks its own cleanup for review. The restore path for the real entries (`restoreKhataEntries`) re-adds entries with their ORIGINAL keys/amounts/dates from the Dec 8 Drive backup or the paper book, never double-adds (REST presence check first — already present is left untouched), and server-verifies every write. No repair write runs on its own — the parent takes the plan to the user first. Also in this release, the Drive list/download failures now show the reason Google Drive gave (parsed from the error body, e.g. API disabled / grant gone / storage full) instead of a bare "(403)" — the Dec 8 backup file is the restore source, so the list must say why it fails; the backup/restore flow itself is unchanged. Vendor payment edit/delete paths untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 38 new (17 promote-guard validator tests incl. the whole-book snapshot refusal, 8 repair-plan tests incl. the four-victim registry, 10 identity tests, 3 Drive error-detail tests) — the tag's Android run failed to compile on a duplicated `_persistKhataBalance` (see v2.7.171), so the suite first passed there at 1,470.

- **No number written, the app confuses people (user, 2026-12-11: "there is a glitch if no number is written the app confuses people — fix that as well, make name and uid primary key sorta"):** a customer is now identified by (record key + name) and phone is NEVER an identity key anywhere — no matching, merging, dedupe or lookup by phone (the desktop already encoded this; the phone app now matches it). The Add Customer dialog no longer blocks saving without a phone — a name is the only requirement; the phone field is labelled optional, and the placeholder-phone warning only fires for a non-empty phone that does not look real. A nameless record now renders as 'Unnamed' instead of 'Customer' (`CustomerModel.unnamedLabel`), and the quick-name guard rejects both the legacy 'Customer' poison value and 'Unnamed', so neither can be stamped as a name or outrank a real one. Two phoneless customers with different names — or the same name — stay two distinct people and are never merged. (The promote mix-up itself was the snapshot bug above, not phone matching — but the name+UID rule is the right design and is what this release builds.) Vendor payment edit/delete paths untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Firebase rules NOT deployed.

## [2.7.167] - 2026-12-11

### Fixed

- **Khata photo error hides the real reason (user, 2026-12-11: screenshot "Could not read the page — Instance of 'GeminiFailure'"):** `GeminiFailure` already carried a plain-words `message` (timeout / offline / bad reply / empty / HTTP status + provider detail) but had no `toString()` override, so the two photo-error sites (`customers_khata_screen.dart`, `customer_khata_details_sheet.dart` — both `'Could not read the page — $failure'`) interpolated the raw exception and showed the Dart class name instead of the reason. Now `toString()` returns the plain-words message, so the banner says e.g. "Gemini timed out after 12 seconds — try again." or "The phone looks offline — Gemini needs internet." instead. `AiAuthException` had neither `message` nor `toString()` — same leak if a key is rejected — so it now carries both, naming the provider and pointing at Settings → AI Settings. No change to the error sites themselves, the Retry behaviour, or the Gemini → NVIDIA fallback. Vendor payment edit/delete paths untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,432 passed (2 new toString tests: GeminiFailure timeout/offline/bad_response/empty/http-with-status-and-detail/http-with-status-only/unknown, AiAuthException Gemini + NVIDIA).

## [2.7.166] - 2026-12-11

### Fixed

- **App faster overall (user, 2026-12-11: "make the app faster cause there is alot of dekag and lag in this application overall"):** diagnosed first — a khata save ran 6–7 sequential network round-trips (guard read, set, REST verify, quick-key existence read, optimistic balance write, full-ledger authoritative re-read, persist balance write, plus a mirror lookup for string-id customers), and every app launch re-downloaded the customers, khata and tombstone nodes over REST for the stored-balance repair even when the books were already clean. Three safe cuts, none of which touch the server-verification guarantees (a save still reports success only after REST server proof, v2.7.165 unchanged): (1) the optimistic balance step no longer writes to the server — it only moves the in-memory cache, so the card still updates at once, and the authoritative persist one step later was already writing the same node and fields; the optimistic value is now passed as the persist fallback when the ledger cannot be re-read, so the failure case lands exactly the same server state as before, with one fewer round-trip on every khata save (Money mode, Items mode, and both sale khata legs). (2) the quick-key existence read (`_isUnpromotedQuickKey`) is cached per key per session — a key's customers-row existence cannot change within a session, so the bounded read runs once per key instead of once per save; only successful reads are cached, a failed read still fails closed every time. (3) the startup stored-balance repair is gated behind the drift the SDK-side data already shows: the ledger balances are in the cache warmed by the bulk load and the stored balances come from one cheap read of the small, keepSynced customers node — no drift means no REST downloads at all on a clean launch; drift runs the full REST repair unchanged. Deliberately NOT changed: the full-ledger authoritative re-read stays (it guards against concurrent edits), the sales full-history background sync stays gated behind the `ts` backfill decision (user's word + quiet window still required), the mirror lookup stays (deliberately untouched area), and the full-node khata streams still re-parse on each change (the incremental-stream refactor is a bigger job than this release). Vendor payment edit/delete paths untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,430 passed (10 new repair-gate decision tests).

## [2.7.165] - 2026-12-11

### Fixed

- **Server verification hardened — the verify itself could be faked by the phone's own memory (user, 2026-12-11: "Saved message appear but it doesnt gets saved" + video of the fresh Rs. 330 wasool):** v2.7.164 fixed only the alreadyWritten skip, but the fresh-entry path had the same hole — the verify was still an SDK `get()`, and with disk persistence on the SDK applies latency compensation, so reads reflect pending local writes. Proven case: at ~21:16 PKT the user re-entered a wasool FRESH (Sahib Khan, Rs. 330 Cash, Today's credit — new key, not a retry) and the app showed "Khata entry saved", but live data minutes later showed his ledger still at 6 entries / Rs. 330, zero entries landed anywhere after 21:00 PKT, no tombstone, not under any other customer. The entry `set()` had resolved from the local queue and the verify's SDK `get()` read the same pending copy back as "landed". The same save's balance write DID land (21:17:23), leaving the server with a 0 stored balance against a 330 ledger. Now every "landed" verdict rests on a direct server read: `_verifyNodeOnServer`, `_verifyNodeGoneOnServer` and `_verifyNodeMatches` verify through the RTDB REST API (new `RtdbRestReader`, plain HTTPS GET with the user's ID token) instead of the SDK — REST never touches the SDK cache, so a 200 holding the node proves the server has it and a 200 holding `null` proves it does not; anything unreadable (no token, no URL, network failure, timeout, non-200) is unknown, never success. This hardens ALL server-verified writes at once (khata .151, sales .153, expenses/cash/closings .154, vendors/customers/products/khata-edit .157), because they all verify through these three helpers. The guard reads in `recordKhataTransaction` and `_recordKhataSaleEntry` are unchanged and need no change: they are hints only — the decision goes through the REST verify (`.164`'s `decideAlreadyWrittenAction` now decides on a cache-proof check). `_authoritativeKhataBalance` keeps its SDK ledger read by audit: every save-flow caller runs it only after a REST-verified write, so the entry it must contain is server-confirmed by then, and the mustContainKey + knownEntryDelta + floor guards cover a stale read missing it. The stored-balance repair (`repairStoredKhataBalances` + `_freshKhataBalance`) now reads through REST too, so it sees true server state: on the next launch it raises Sahib Khan's stored 0 back to the ledger 330 (a raise, so the lowering guard does not apply) and the list stops showing 0 against a detail of 330. The missing wasool itself is NOT written by this fix — the user re-enters it himself. One honest open item: why the queued entry write never flushed while the later balance write landed is not fully explained from the client code — the write may still be queued and flush late, or it was dropped; what would settle it is Firebase sync-state logging on the device during a save, or watching whether the entry appears on the server in the coming hours. If the 21:16 queued write ever flushes late, Sahib Khan would show two Rs. 330 wasools (the late one plus the re-entered one) — the duplicate guard will warn on re-entry. Vendor payment edit/delete paths untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: new REST-verify tests (server holds the node, server null, 403, 500, network failure, client exception, no token, no database URL, request path + auth token, path encoding, scalar false/0 presence) plus the REST-decision regression tests (REST null is notLanded even though the phone cache holds the pending copy) and `restBodyAsMap` tests; 1,420 tests passed (20 new).

## [2.7.164] - 2026-12-11

### Fixed

- **Khata retry false success (user, 2026-12-11: "Saved message appear but it doesnt gets saved" and the red-banner report "Khata entry failed: The entry may already have landed but the connection stalled..."):** `recordKhataTransaction` used to skip BOTH the write and the server verify when its guard read found the entry key already present and the phone reported online — but the guard read can return the locally-queued copy of an entry from a stalled first attempt, and `.info/connected` can say online on a dead socket. Proven case: entry `khata_1796983845304_1904` (attempt ~15:11 PKT) — the retry saw the entry in the phone's own memory, skipped the real write, showed "Khata entry saved", and the entry is nowhere on the server (live check: all 32 ledgers + 17 tombstones; zero wasools landed that day). Now the already-written branch never reports success without server proof: a guard hit earns a fresh server check — server has it, skip the write; server lacks it, re-issue `set()` with the SAME idempotency key and verify; server unreadable, plain-words unconfirmed with safe retry. A retry still cannot double-write. The same hole is closed in the Items-mode khata leg (`_recordKhataSaleEntry`): a guard hit now server-verifies the linked entry by its own key before returning success, and a missing one re-issues `set()` on the same key instead of minting a fresh one. Vendor payment edit/delete paths untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: 1,400 passed (new branch-decision tests for the retry guard (server-landed skips, server-missing rewrites with the same key, unreadable stays unconfirmed) and linked-entry-key tests).

## [2.7.163] - 2026-12-11

### Fixed

- **Fix-forward of v2.7.162 (tag Android failed, tag not moved): my v2.7.161 test edit dropped the second duplicate-guard test ("a different day, amount or direction is no duplicate") and the duplicate-guard group's closing brace, so `brain_khata_photo_test.dart` did not compile — 1,354 tests passed, the whole file failed to load.** The test and the group close are restored; the app code is unchanged from v2.7.161/162. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.162] - 2026-12-11

### Fixed

- **Fix-forward of v2.7.161 (tag build failed, tag not moved): the store JSON the v2.7.161 commit wrote was invalid — the new version description and news caption contained unescaped double quotes around "mamu", "Shoaib" and "chachu", so `livecontainer_source.json` failed to parse and the tag iOS run failed its "Guard release version consistency" step before building anything.** The quotes are escaped now and the file parses; the app code is unchanged from v2.7.161 (multi-person khata photo + AI name matching, as in the v2.7.161 entry below). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.

## [2.7.161] - 2026-12-11

### Added

- **Multi-person khata photo + AI name matching (user: "What if multiples khatas are written? On the same page?" and "Yesss also use ai to match names like if chachu is written or shoaib it automatically adds it to shoaib ries and similar for mamu etc"):**
  - **A page can carry several people now:** the vision prompt splits the page by person heading — one group per person, each with that person's entries — and the confirm card groups the entries under each person, each group writing to its own ledger. A one-person page behaves exactly as before (one group, same card, same write path). Gemini's token budget for the read is 4096 (was 2048), so a long multi-person page is not cut off.
  - **Names are matched app-side, deterministically — the vision only returns names verbatim, it never decides who someone is:** alias memory first, then the same fuzzy scorer as the bill photo and the word-based sale (exact 1.0, substring 0.85, bar 0.55, clear at 0.75+ with no rival within 0.10). Seeded from proven record only: "mamu" → Jamshad Mamu (his own word for his maternal uncle). "Shoaib" resolves to Shoaib Ries by substring, no alias needed. "Chachu" has no record anywhere, so it never guesses — the card asks him to pick the person, and that pick is recorded as the alias for next time, so the next photo with "chachu" resolves automatically. A correction is remembered on-device and applied next time, exactly as the brain's corrections memory promises. The seed also flows to the Ask bar and Quick Entry through the same corrections store they already read (`BrainCorrections.aliases()` merges the seed; a stored alias overrides it on collision).
  - **Confirm card, grouped by person:** each group shows the name as written on the page next to the matched customer, the entries under it, and "?" on unsure figures. The person can be changed per group (tap the name — search + the full customer list, the ledger the photo was taken from pinned first); a hand pick records the written name as that person's alias on Confirm. Confirm stays blocked until every person is resolved and every "?" is tapped "Checked". Nothing is written until Confirm. One entry id per entry; the duplicate guard runs per person's own ledger. Wasool rules per entry (Cash/Online and today's/older asked on the card, never a silent default). Paper dates become book dates. Unreadable lines are named as not added, never guessed. Opened from a detail sheet, a group that resolves to someone else says so plainly on the card ("Opened from X's ledger — this group goes to Y instead") without blocking.
  - **List-screen entry point:** a camera button in the Customer Khata AppBar — a multi-person page has no single person known there, so every group is matched or picked on the card. The detail-sheet flow is unchanged for one-person pages. The photo picker is now one shared helper (`khata_photo_picker.dart`) both screens use; the detail sheet's inline picker was replaced by it with no behaviour change.
  - Known edge: two groups on one page that resolve to the same customer write to that customer in page order (one balance chain) — the card shows both groups; they are not merged. The vendor payment edit/delete paths are untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. No ledger entries created/edited/deleted/moved except the user's own confirmed photo entries. No money moved without Confirm. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: new multi-person parse fixtures (three people on one page, old single-person shape, skipped empty group, nameless group, empty people list), matcher tests (seeded "mamu", substring "Shoaib", exact, "chachu" unknown never guessed, learned alias resolves next time, two close rivals stay ambiguous with both as picks, alias to a deleted customer falls through, empty name unresolved), group-gate tests (unresolved person blocks, ledgers loading blocks, unsure unchecked blocks, wasool blocks until channel and age picked, a group with nothing writable needs no person, two resolved groups pass together), and seed-alias store tests (seed present before anything is learned, stored alias overrides the seed, a broken store still returns the seed).

## [2.7.160] - 2026-12-11

### Fixed

- **Production-readiness program, batch 4c (user: "Make the app fast remove hanging and make it production ready") — stale stream reads, the last snackbar leak, crash reports, and a bounded startup:**
  - **Stale `.first` reads can no longer hang a screen (7 sites, each `.timeout(5s)`):** the Ask executor's vendor-PO read and khata-customer read (`command_execution.dart`), Quick Entry's name load (customers/vendors/products) and its four fail-open duplicate checks (khata/expenses/sales/POs), and `getTodaysRevenue`. A stream that never emits — offline with no cache — now fails the entry plainly within 5 seconds instead of hanging it: the executor throws a plain error the card shows, Quick Entry's name load clears its loading state, the duplicate checks fail open exactly as they do on any other error, and the revenue read still returns 0.0. Already bounded, verified not redone: the PO detail sheet, the manual-closing prompt load and the closing anomaly load (8 streams under one `Future.wait(...).timeout(5s)`), and the cash-source picker. After this change a full audit finds **zero unbounded stream `.first` calls** on user-facing paths.
  - **Balance-source verification (no code change — the guarantees hold):** every khata balance on screen comes from the one `khataBalanceFromEntries` function (list decorator, detail sheet, khata screen, service recompute, write guard — the v2.7.151 single source); every vendor PO figure comes from the one model (`po.totalCost` / `po.paidAmount` / `po.balanceDue` — the detail sheet renders the model, never a local sum, and the vendors header only folds the same PO list); the dashboard hero, statement, closing and chart all read the one `todayTotals` object, and `dashboard_metrics.totalSale` is a pass-through getter to `accounting.totalSale`, not a second computation. The counted-pile storage follow-up (a full-record closing `.set()` can wipe `counted_pile`) is still open and still NOT in this batch — it needs a shop-quiet window and his word.
  - **Snackbar verification (last two `hideCurrentSnackBar()` calls gone):** the cart toast in the checkout screen now replaces itself by closing its own held controller (`_showCartToast`), never `hideCurrentSnackBar()` — which hides whatever snackbar is current, and during a retried khata save that is the "Saving khata entry…" indicator (the v2.7.151 bug in miniature: the indicator would vanish early while the save still runs). A full grep now finds **zero live `hideCurrentSnackBar` / `removeCurrentSnackBar` calls** in the app; the save indicator itself already closes via its own controller (v2.7.151). The vendor payment edit/delete paths are untouched (closed chapter).
  - **Crashlytics (same Firebase project, no new account):** `firebase_crashlytics` added (`^5.0.0`, matching the `firebase_core` ^4 generation); after Firebase init succeeds, framework errors are recorded via `FlutterError.onError` (console dump kept alongside the report) and async errors via `PlatformDispatcher.instance.onError`. Guarded in its own try/catch — a reporting failure can never block launch or the dashboard. Honest limit: iOS crashes are reported, but dSYMs are not uploaded by the build (no upload-symbols phase yet), so native frames stay unsymbolicated; Dart stack traces are readable.
  - **Startup timeout (no pre-warm needed):** every `Firebase.initializeApp()` await is now `.timeout(10s)` — a stalled init hung the splash forever; on iOS a timeout on the native attempt skips the explicit-options fallback and goes straight to the existing error screen with Retry, because the fallback would stall the same way. The init itself normally resolves in under a second (local SDK configuration, no network), so 10s only bites a genuine stall. Pre-warm evaluated and skipped: collections already warm lazily through the streams the dashboard subscribes to, and an extra warm-up read would only add launch work. `DemoMode.load()` and `dotenv.load` are local reads and stay as they are.
  - No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. No money moved without Confirm. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: the existing suite (1,373) is the regression net for this batch — the changes are one-line bounds, a controller swap, an init guard and a new dependency, all compiled and exercised by CI; the `.first` audit and the balance-source audit are grep-verified in the commit.**

## [2.7.159] - 2026-12-11

### Fixed

- **Production-readiness program, batch 4b (user: "Make the app fast remove hanging and make it production ready") — a double-Confirm of the same bill can no longer add it twice: the Ask sheet now carries the bill's merge entry id across Confirm taps (closes the known limit recorded in the v2.7.157 CHANGELOG).** Before this, the executor passed no id to `saveVendorPurchaseOrder`, so every Confirm minted a fresh `DateTime.now().millisecondsSinceEpoch` and the v2.7.157 merge path's skip-if-recorded guard never saw the same id twice — the v2.7.140 duplicate guard warned on the card first, but the write itself had no defence. Now `ParsedCommand` carries `billEntryId`, minted once when the entry is born — the photo read (`billPhotoToParsedCommand`) or the typed parse — carried across every rebuild (`copyWith`, `withMethod`, `withBillVendor`, `withBillNewVendor`, `withBillTotalFromLines`) and every Confirm tap, and passed through by the executor as the merge `entryId`; a second Confirm of the same card reuses the id, the merge finds the entry already recorded, and neither the entry, its payment nor its amount is added twice. A typed bill gets the same protection (the parser mints it once per parse, so Quick Entry typed bills are covered too). Legacy callers without an id are unchanged — the service still mints per call, as before. The vendor payment edit/delete paths are untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. No money moved without Confirm. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: new `production_batch4_bill_entry_id_test.dart` (photo and typed mint, id survives every rebuilder, double-Confirm passes the same id through the executor twice — photo and typed — legacy command still passes null).**

## [2.7.158] - 2026-12-11

### Fixed

- **Production-readiness program, batch 4a (user: "Make the app fast remove hanging and make it production ready") — the remaining reads and transactions on user-facing paths are now bounded, the remaining full-collection reads on write paths are now targeted queries, and the stock loop has a deadline.** Audit (council greps): 58 `.get()` calls — most were already bounded (the `.timeout(...)` sits on the next line, so a plain grep overcounts); the genuinely unbounded ones now carry their own timeout inside the 25s UI bound: the launch master-claim read/write (5s), the khata cache bulk load (15s), paginated sales (10s), the connection test (5s), the quick-key existence check on the khata write path (5s), promote/delete quick ledger reads and multi-path updates (10s), items-to-bring edit read (5s) and save/toggle/delete writes (10s), the move-sale-to-Khata ledger read (5s), re-bucket update and ledger write (10s) and rollback (5s), the full-data export per-node reads (30s each, concurrent so one timeout of wall time), the allowed-admins list/add/remove (10s; the sign-in read was already service-bounded at 8s), the license remote read and trial-days read (8s), and the license-manager screen load (10s). Two sites stay unbounded deliberately: the `_boundedGet` / `_resolvePoRef` null-deadline fallback — the vendor edit/delete locate path, a closed chapter — and every production caller was verified to pass a deadline, so that path is unreachable from the app. `runTransaction`: 3 real sites, all bounded (checkout claim 6s in v2.7.152, vendor transaction deadline-capped in v2.7.148, stock below); `.once()`: none in the app. Full-collection reads: the legacy mirror scan that downloaded ALL of `customers` on every khata save now asks the server for the mirror row with a targeted `orderByChild('id')` query (string form, then int form — RTDB `equalTo` is type-sensitive; the .157 vendor pattern), 5s per form, and the mirror write is now a bounded fire-and-forget instead of an unawaited unbounded set — the value written is unchanged; `getTransactionCount` is deleted (dead code, no callers in lib or test — it downloaded all of `sales` just to count); the PO name scan was already bounded at 10s in v2.7.157 (verified, not redone); the PO resolve fallback is the closed chapter above, untouched. Stock loop: the per-item decrement in `processMobileSale` kept its 10s transaction timeout but had no TOTAL deadline, so a 20-line cart could stall the checkout for 200s — the loop now shares one 15s budget (`stockLoopBudget`, pure `stockTxSlice` helper), an item whose slice is exhausted is skipped and named in the warning instead of holding the sale (the sale itself is already written and verified by then, and a skipped decrement is the same best-effort outcome as a failed transaction today). `clearAllKhataRecords` now resets all customer balances with one multi-path update (10s) instead of one unbounded update per customer, and the recalculate-on-delete balance write is bounded (5s). The remote-print poll read is bounded at 2s inside its 30s wait (a stalled poll keeps waiting, as before) and the print-request write at 10s. The vendor payment edit/delete paths are untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. No money moved. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: new `production_batch4_bounds_test.dart` (stock-loop slice cases incl. exhausted budget, mirror query values incl. int form).**

## [2.7.157] - 2026-12-11

### Fixed

- **Production-readiness program, batch 3 (user: "Make the app fast remove hanging and make it production ready") — vendors, customers, products and khata edit/delete are now verified on the server before success is shown, the same guarantee sales got in v2.7.153, khata in v2.7.151, and expenses/cash/closings in v2.7.154.** `saveProduct` / `deleteProduct`, `saveCustomer` / `deleteCustomer`, `saveVendor` / `deleteVendor`, `updateKhataTransaction` / `deleteKhataTransaction`, `deleteVendorOrderEntry`, `deleteVendorPurchaseOrder` and the `saveVendorPurchaseOrder` fresh/edit path all run through the shared `runWriteWithVerify` guard (bounded 12s attempt + fresh server read, inside the 25s UI bound): an add verifies the node exists, an edit verifies the row holds the new fields (existence alone would prove nothing — the pre-edit row would satisfy it too), a delete verifies the node is gone, a khata edit verifies the entry holds the new amount, a PO edit verifies the totals and vendor name. Landed reports success, not landed throws a plain failure with a safe retry, unreadable throws `WriteUnconfirmedException` in plain words instead of claiming success. The `saveVendorPurchaseOrder` merge path (one PO per vendor) now carries the 16s deadline and the .148 stall verify, and skips the append when an entry with the same id is already recorded — so a retried save can never double-add the bill. The no-id PO lookup asks the server for the vendor's PO by `vendor_id` first (targeted query, the `_queryPoKeyById` shape) and only falls back to a name-matching scan, now bounded at 10s instead of unbounded — a full-collection download on a slow connection is what stalled vendor writes in .148. Idempotency: the product, customer and vendor dialogs each mint one id/key per dialog for a new record (a retry writes the same node, never a duplicate), and the PO dialog mints one entry id per dialog. The khata edit/delete balance recomputes and the vendor auto-sync are bounded (5s reads) and stay best-effort, so a stall there cannot hold a verified write past the bound. `recordVendorPayment` and `addVendorOrderEntry` were already bounded and verified in v2.7.148 — verified, not redone. The vendor payment edit/delete paths are untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. No money moved. Firebase rules NOT deployed. Known limit: the brain-bill path (Ask bar / bill photo) still mints its merge entry id per call, so a manual double-Confirm of the same bill could add it twice — the v2.7.140 duplicate guard warns on the card before that happens, and closing it properly needs the Ask sheet to carry the bill's entry id across Confirm taps (a separate change, not smuggled into this batch). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: new `write_verify_batch3_test.dart` (all five new row-match predicates, incl. integer-vs-double amounts, server-timestamp-not-compared, method-not-touched, total_amount fallback, malformed rows).**

## [2.7.156] - 2026-12-11

### Fixed

- **Supersedes v2.7.155 — do not install that version; install this one instead.** v2.7.155's tag Android build failed on 4 test files (1,316 passed) and its tag iOS build failed on the same error: `khata_photo_review_sheet.dart:534` passed the photo bytes as `List<int>` to `Image.memory`, which takes `Uint8List` — a one-line compile error in the new confirm card's photo thumbnail (the `Analyze` step passed; the test compilation caught it). The fix wraps the bytes with `Uint8List.fromList`. App code otherwise unchanged from v2.7.155 (same khata photo feature). The v2.7.155 tag was not moved. The vendor payment edit/delete paths are untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. No money moved without Confirm. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.155] - 2026-12-11

### Added

- **Khata photo (user, 2026-12-11 01:17 PKT: "Implement the functionality of analysis the picture and adding the udhar written of person on copy in their respective ledger confirm before adding") — photograph a person's paper khata page, read the udhaar written on it, add the entries to that person's ledger, confirm before adding.** A camera button sits in the customer detail sheet next to "+ Add Khata Entry": take a photo or pick one from the gallery, and the app reads the page with the vision models — Gemini `gemini-3.6-flash` first, NVIDIA `nemotron-3-nano-omni-30b-a3b-reasoning` fallback, the same pipeline as the v2.7.134 bill photo — then opens a confirm card. The card shows the photo, the name read from the page (with a red banner and an acknowledgement tap when it clearly differs from the ledger's person), and every entry with date, amount, Udhaar/Wasool chip and note; unsure figures carry a "?" that must be tapped "Checked" before Confirm works, and unreadable lines are named as not added, never written as a zero or a guess. A wasool line asks Cash or Online AND today's or older credit on the card — never a silent default — with the online-method picker (Bank Transfer / JazzCash / EasyPaisa / Card) when Online is picked. Nothing is written until Confirm: the sheet then pops at once and each line is written through the existing `recordKhataTransaction` Money-mode path (paper entries are money amounts), one entry key per line minted once and reused by a retry so a retried Confirm can never double-write, and the server-verified post-save balance chains from line to line. A LOAN writes with 'Khata (Udhaar)' — goods on credit, no drawer cash moves. Paper dates become book dates (backdating, as the entry dialog does); a line with no readable date books today and is marked unsure. Photographing the same page twice warns on every line via the v2.7.140 duplicate guard (same day + same amount + same direction + same customer) — a warning, never a block. A failed read leaves an error banner with Retry that re-reads the kept photo, and no saved AI key is a plain message, never a silent nothing. The vendor payment edit/delete paths are untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. No money moved without Confirm. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: new `brain_khata_photo_test.dart` (parse fixtures incl. two-digit-year and yyyy-MM-dd paper dates, comma'd string amounts, unreadable amount/direction not added, type words, person consistency, all Confirm gates, duplicate-page warnings).**

## [2.7.154] - 2026-12-11

### Fixed

- **Production-readiness program, batch 2 (user: "Make the app fast remove hanging and make it production ready") — expenses, cash movements and daily closings are now verified on the server before success is shown, the same guarantee sales got in v2.7.153 and khata in v2.7.151.** `addExpense` / `updateExpense` / `deleteExpense`, `addCashMovement`, `saveDailyClosing` / `deleteDailyClosing` / `saveCountedPile` all run through the shared `runWriteWithVerify` guard (bounded 12s attempt + fresh server read, inside the 25s UI bound): an add verifies the node exists, an edit verifies the row holds the new fields (existence alone would prove nothing — the pre-edit row would satisfy it too), a delete verifies the node is gone, the counted pile verifies the field holds the count. Landed reports success, not landed throws a plain failure with a safe retry, unreadable throws `WriteUnconfirmedException` in plain words instead of claiming success. Idempotency: the expenses dialog already minted one id per Confirm (v2.7.141) and the brain now passes the parsed command's `clientTxId` (minted once per entry, v2.7.122) as the expense id, so a retried brain expense can never record twice; the cash-movement sheet mints one movement id per sheet (method-frame variable, survives rebuilds) instead of a fresh push key per tap; the manual closing dialog mints one closing id per dialog for a new closing instead of a fresh time-based id per save tap (an edit reuses its id). The closing backup announcement now fires only after the verify passes. The vendor payment edit/delete paths are untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. No money moved. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: new `write_verify_batch2_test.dart` (expense/closing/pile row-match predicates, incl. integer-vs-double amounts and the method-not-touched case).**

## [2.7.153] - 2026-12-11

### Fixed

- **Supersedes v2.7.152 — do not install that version; install this one instead.** v2.7.152's tag Android build failed on 1 test (1,297 passed): my new khata floor rule said the floor applies ONLY when the just-written entry is missing from the ledger read, but the pinned v2.7.141 test `guardedKhataBalance (v2.7.141) floor holds the optimistic balance when the snapshot computes lower` calls the guard with a floor and NO entry named, and expects the floor to hold (80, not the snapshot's 50). The refined rule keeps that pinned case: the floor applies when no entry is named (legacy v2.7.141 behaviour) and when the named entry is missing (the stale-read case); it does NOT apply when the named entry IS present in the read, because then the ledger figure is authoritative — every production floor call names its entry, so the open caveat from v2.7.151 (a stored 31,770 clamping a true 27,020 upward) stays closed, and the two new v2.7.152 floor tests still pass. App code otherwise unchanged from v2.7.152 (same server-verified sales, same bounded checkout claim, same write guard). The v2.7.152 tag was not moved. The vendor payment edit/delete paths are untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. No money moved. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.152] - 2026-12-11

### Fixed

- **Production-readiness program, batch 1 (user: "Make the app fast remove hanging and make it production ready") — sales are now verified on the server before success is shown, the same guarantee khata got in v2.7.151.** A sale's `set()` resolving is not proof the server has the sale (2026-12-10 MQ case: a khata entry resolved, the receipt showed, and the server never got it). `processMobileSale` now runs the sale write through the new shared `runWriteWithVerify` guard (`core/utils/write_guard.dart`, generalizing the .151 khata verify and the .148 vendor verify): bounded 12s write + a fresh server read of `sales/<id>` — landed reports success, not landed throws a plain failure with a safe retry (same `clientTxId` makes the retry return the existing sale and finish a missing ledger leg instead of double-writing), and an unreadable verify throws `WriteUnconfirmedException` in plain words instead of claiming success. The checkout claim transaction is bounded (6s; a timed-out claim may still have committed, and the retry re-claims with the same id and reads the winner, so it can never produce a second sale), `getSaleById` reads are bounded (5s), `deleteSale` is bounded (10s), and the manual daily-closing sale uses the same verified write. The khata balance floor no longer trusts a possibly-drifted caller balance: `guardedKhataBalance` applies the floor ONLY when the just-written entry is missing from the ledger read (the stale-read case it exists for) — when the read contains the entry the ledger figure is authoritative, so a stored 31,770 can no longer clamp a true 27,020 upward (the open caveat from v2.7.151, now closed and proven by a test). The vendor payment edit/delete paths are untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. No money moved. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: new `write_guard_test.dart` (verify outcomes, all six runWriteWithVerify outcomes incl. the MQ case, unconfirmed message wording) and two new floor tests in `khata_write_guard_test.dart` (drifted floor ignored when the entry is present; floor still applies when the entry is missing).**

## [2.7.151] - 2026-12-10

### Fixed

- **Supersedes v2.7.150 — do not install that version; install this one instead.** v2.7.150's tag Android build failed on 1 test (1,283 passed): my new snackbar-queue widget test asserted the stale "Please choose Cash or Online" error was gone 50ms after the sheet closed — but `clearSnackBars()` removes a snackbar with its 250ms exit animation, and the text stays in the tree while animating out, so the finder still saw it. The test now pumps 300ms past the dismiss before asserting (still under the 600ms "Saving…" timer). App code unchanged from v2.7.150 — the `clearSnackBars()` + controller-close fix itself was correct and the other 1,283 tests passed. The v2.7.150 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.150] - 2026-12-10

### Fixed

- **Supersedes v2.7.149 — do not install that version; install this one instead.** v2.7.149's tag Android build failed on a compile error in my own fix: `sheet_completion.dart:155` — `await indicatorController?.close()` — but `ScaffoldFeatureController.close()` returns `void`, not a `Future`, so awaiting it is a compile error ("This expression has type 'void' and can't be used"). 14 test files failed to load for the same reason; the 1,211 tests that did run passed, including all 14 new `khata_write_guard_test.dart` tests. The `await` is dropped in both the success and failure paths (`close()` is synchronous); the dismissal itself is unchanged — the "Saving…" snackbar is still closed via its own controller, never `hideCurrentSnackBar()`. App code otherwise unchanged from v2.7.149 (same server-verified khata save, same receipt balance, same tombstone-aware list cache, same two-way stored-balance repair). The v2.7.149 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.149] - 2026-12-10

### Fixed

- **Video 2026-12-10 ~23:24 PKT (khata entry hang) + "the cash given udhaar out does the same" + "The cash inside and outside is different" (screenshots 23:29 PKT) — khata saves now only report success once the server has the entry, the "Saving…" indicator dismisses at once, the receipt shows the true new balance, and list and detail agree.** Live-data proof, read-only against Firebase RTDB `ssmart-c6e43`: (1) MQ's Rs. 60 Cash wasool (Older credit) NEVER reached the server — `customer_khata/5` holds 137 entries, ledger 6,903, no Dec-10-23h key, newest key `khata_1796879202008_...` (~10:07 PKT); the entry is not under another customer and not tombstoned. The app had shown "Khata entry saved", asked about a WhatsApp receipt, and the list card had moved 6,903 -> 6,843 — all optimistic-only; on reopen MQ was back at 6,903 with no wasool row. Root cause: `recordKhataTransaction`'s `set()` resolves when the write is locally queued, and the save reported success on that — a write future resolving is not proof the server has the entry. Fix: after the `set()`, the entry is verified on the server by key (two bounded reads, `_verifyKhataEntryOnServer`, mirroring the v2.7.148 vendor verify) BEFORE any optimistic write, persist, success message or receipt — landed proceeds, not landed throws a plain failure with a safe retry (the idempotency key is reused, so a retry can never double-write), and an unreadable verify throws `KhataWriteUnconfirmedException` in plain words instead of claiming success. The same verify covers the Items-mode ledger leg (`_recordKhataSaleEntry`) and the retry guards (an offline guard read can only return the locally-queued copy, so it is unconfirmed, never success). `recordKhataTransaction` now returns the verified post-save balance (`Future<double>`); the LOAN Money-mode flow shares the same path, so the cash-given hang is fixed with it. (2) "Saving khata entry…" spun 13+ s after the save landed: `runSaveWithFeedback` dismissed it with `hideCurrentSnackBar()`, which hides whatever snackbar is CURRENT — the validation-error snackbar ("Please choose Cash or Online", from the earlier Confirm tap before Cash was picked) was still current, so it hid the ERROR and the queued "Saving…" surfaced afterwards and lingered its full 30s. Fix: the indicator is dismissed via its own `ScaffoldFeatureController.close()`, never `hideCurrentSnackBar()`; stale snackbars are cleared at attempt start, so a validation error cannot linger into/over the save result or appear after a successful save. (3) Receipt said "New balance: Rs. 6,903" (the pre-save figure) instead of 6,843: `onSaved` overwrote correct snapshot arithmetic with `khataBalanceFromEntries(await getCustomerKhataStream(...).first)` — `.first` returns the pre-save cached snapshot. Fix: the receipt uses the verified post-save balance returned by the save itself; the stream re-read is gone. (4) Jamshed Mamu list card 26,770 vs detail 27,020: the server ledger sums to 26,770 over all rows but 27,020 once the tombstoned Rs. 250 PAYMENT (2026-09-28, `khata_1790618700426_5791`, resurrected by a stale push) is excluded — the detail stream excludes tombstones, the in-memory khata balance cache (which the list decorates from) did not. Fix: the cache keeps a live per-customer tombstone map (listener on `deleted_khata_entries`, bulk load sequenced after the tombstone read, recompute on tombstone change), so list and detail read the same balance; TOTAL UDHAAR follows the list, so it is fixed too. His stored `customers/7` balance was a third number again (31,770, +5,000 old drift the raise-only repair could never lower): `repairStoredKhataBalances` now reconciles in BOTH directions — a lowering is only written from a fresh, online re-read of that customer's ledger that agrees with the bulk figure (offline, lowerings wait for the next session). Ledger entries are never touched. The vendor payment edit/delete paths are untouched (closed chapter). No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. No money moved. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: new `khata_write_guard_test.dart` (verify outcome incl. offline-never-landed, receipt balance 6,843 not stale 6,903, Jamshed tombstone balance 27,020 not 26,770, unconfirmed message wording) and a snackbar-queue widget test in `sheet_completion_test.dart` (stale error shown before the save -> "Saving…" still dismisses on completion, error never resurfaces).

## [2.7.148] - 2026-12-10

### Fixed

- **Supersedes v2.7.147 — do not install that version; install this one instead.** v2.7.147's tag Android build failed on 2 tests (1,267 passed), both in my new `vendor_write_guard_test.dart` — and both were test bugs, not app bugs: my "adds the bill once" and "adds the payment once" tests expected the recomputed status to be `'partial'`, but `poPaymentStatus` returns `'Partially Paid'` (as the existing `vendor_utils_test` already proves). The expectations now say `'Partially Paid'`; the app code is unchanged from v2.7.147 (same bounded vendor write path, same server verify + reconcile, same targeted `id` query). The v2.7.147 tag iOS run also failed, but on infrastructure, not code — the macOS arm64 job was never acquired by a runner ("capacity constraints"); the v2.7.148 tag run re-exercises iOS on the same code. The v2.7.147 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.147] - 2026-12-10

### Fixed

- **Three screenshots, no text, 2026-12-10 21:15–21:20 PKT (Vendors & Purchase Orders) — vendor bill-add and vendor payment-record hanging / falsely reporting failure.** The writes had LANDED in live data while the app said otherwise: Shani Wholesale bill Rs. 4,980 landed 21:13:40 + payment Rs. 4,980 landed 21:14:06, yet the 21:15 screenshot showed "Adding bill failed: TimeoutException after 0:00:25.000000: Future not completed"; Coca Cola Falak Naz payment Rs. 3,000 landed 21:19:55 while "Recording payment…" was still spinning at 21:20; Laal Traders bill Rs. 500 "cigarettes" landed 21:20:26 while "Adding bill…" was still spinning. Root cause: the write itself was fast but the confirmation never came back inside the 25s UI bound — `_resolvePoRef` did an unbounded direct `.get()` and, on a key miss, an unbounded FULL-COLLECTION `.get()` on all of `purchase_orders` (33 POs with full entry/payment history, on a slow connection, on every key-miss vendor write), then an unbounded `runTransaction`. Worse, after a stall the app and the server disagreed: screenshot 3 showed paid Rs. 746,939 while the server had Rs. 746,439 (a Rs. 500 Laal payment the app counts but the server lacks) and screenshot 1 showed Shani billed Rs. 11,940 vs Rs. 11,640 on the server — the card/header showed locally-applied (pending) writes as if landed. Fix: (1) every step of the add-bill / record-payment path is now bounded — resolve gets and the transaction each get a timeout, the transaction gets a bounded retry budget (at most 2 attempts, never a second transaction stacked on a timed-out one that may still land), whole call 16s + 4s verify = 20s, inside the 25s UI bound; (2) after any stall the PO is re-read from the server and the truth is reported — landed means the user sees success, not a false failure; genuinely not landed rethrows the original error with a safe retry (the idempotency ids are unchanged, so a retry can never double-add); an unreadable server read reports the outcome as unknown in plain words instead of claiming failure; (3) after a stall the displayed PO (and the header totals, which fold over the list) is reconciled to the server read, so the card stops showing a pending local write the server lacks; (4) the `_resolvePoRef` key-miss fallback is now a targeted server-side `orderByChild('id')` query (int form first, then string form — RTDB `equalTo` is type-sensitive) instead of a full-collection download — the old scan stays ONLY in the vendor edit/delete locate path, which is a closed chapter and is untouched. The PO mutations moved verbatim into pure, unit-tested functions (`applyVendorBillToPo` / `applyVendorPaymentToPo` — same totals, same idempotency guards, same `verifiedPaid <= 0` fallback). The vendor payment edit/delete paths are untouched. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. No ledger entries created, edited, deleted or moved except the vendor writes the user himself initiated; no money moved. Firebase rules NOT deployed. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: new Flutter `vendor_write_guard_test.dart` (bill/payment mutation idempotency, landed check incl. keyed-map rows, query-value + query-result helpers, verify orchestration — landed reports success, not-landed rethrows the original error, unreadable read reports unconfirmed) and `applyServerValue` tests in `incremental_collection_test.dart` (server value overwrites the pending local value and re-emits; later child events still apply on top; no-op before ready).

## [2.7.146] - 2026-12-10

### Fixed

- **Supersedes v2.7.145 — do not install that version; install this one instead.** v2.7.145's tag Android build failed on 2 tests (1,245 passed). (1) My own `allowed_admins_test.dart` caught a real bug: `OwnerConfig.encodeAdminEmailKey` took a supposedly-normalized email and only replaced `.` with `,` — it never lowercased, so `Test.User@GMail.com` encoded to `Test,User@GMail,com` instead of `test,user@gmail,com`. The service always normalized first, so the app worked, but any caller passing a raw email built a case-sensitive key that the rules' `auth.token.email.replace('.', ',')` would not match — an allowed admin could pass the app check and still be denied at the rules layer. `encodeAdminEmailKey` now normalizes internally (trim + lowercase, then `.` → `,`), the same as the desktop helper, so every caller builds the same key. (2) The new Settings "Allowed accounts" entry read `AuthService` in `build`, which throws `ProviderNotFoundException` wherever the screen is pumped without an `AuthService` above it (the Settings → All Transactions test does exactly that). The owner check now runs once in `_load()` behind a `ProviderNotFoundException` guard and the tile reads a state bool — no auth context means not provably the owner, so the entry stays hidden (fail closed). App code otherwise unchanged from v2.7.145: same multi-account allowlist, same rules-file update (NOT deployed). The v2.7.145 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.145] - 2026-12-10

### Added

- **"Can you implement the functionality to let me allow the google accounts that can sign in to ssmartpos admin and access mu data? Right now only i saim.suhail.5@gmail.com can access it." + "Yes, full access — build it." (2026-12-10 19:54/20:01 PKT) — multi-account admin access.** The allowed list moves out of hardcoded code into Firebase data at `allowed_admins/<key>` (key = email lowercased/trimmed with `.` → `,`). The owner manages it from Settings > Allowed accounts (owner-visible only): add a Google account by email, remove it with confirm; adding the same email twice is one entry; removing the owner himself is refused. An added account signs in with its own Google account and gets full access to the same shop data — the only exception is managing the list. Phone enforcement: `AuthService` checks the list at both sign-in points (email+password and Google) and the startup gate signs a removed account out on next app start; the check reads live with an 8s timeout and falls back to a cached last-known copy, and the hardcoded owner always gets in even offline (fail open only for the owner, fail closed for everyone else). Desktop enforcement: interactive Google sign-in checks the same node before persisting the session, and the sync identity re-checks on every launch (a removed account is signed out and falls back to anonymous sync). The dashboard's `tenantOwners/master` claim is now owner-only, so an allowed admin can never claim master. `database.rules.json` now admits the allowed uids alongside the master uid on every master-locked node and adds the `allowed_admins` node (master-only read/write at node level; an allowed account may read only its own entry) — **the rules file is updated only; it is NOT deployed, and the deploy still waits on the existing sign-in/sync gate.** Stays owner-only: license self-provisioning/master gates in `license_service.dart` (all four `_isOwner` sites), Drive backup (phone + desktop), the admin-password forgot flow (`verifyOwnerGoogleIdentity`), and the allowed-list management itself. The vendor payment edit/delete paths are untouched — that chapter stays closed. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. No ledger entries created, edited, deleted or moved; no money moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: new Flutter `allowed_admins_test.dart` (owner offline, non-owner rejected offline, cache fallback, add dedup, remove-owner refused, non-owner cannot manage, null email rejected) and desktop `allowedAdmins.test.ts` (normalize/encode, decision matrix, fake-fetch read matrix, timeout abort); desktop suite 242 tests pass, `tsc --noEmit` clean.

## [2.7.144] - 2026-12-10

### Fixed

- **Supersedes v2.7.143 — do not install that version; install this one instead.** v2.7.143's tag Android build failed on 3 tests, all the same teardown failure: "A Timer is still pending even after the widget tree was disposed." The assertions inside the tests passed; what was left pending was the success overlay's own 1100ms auto-dismiss `Future.delayed` — a raw Dart timer that outlives the widget tree, so the test harness fails teardown on it. The three tests that end with the overlay up now pump 1500ms past it before ending. App code unchanged from v2.7.143. The v2.7.143 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.143] - 2026-12-10

### Fixed

- **Supersedes v2.7.142 — do not install that version; install this one instead.** v2.7.142's tag Android build and tag/main iOS builds all failed to compile: `ModalRoute.animation` is nullable (`Animation<double>?`) in this Flutter version, and my dismiss-wait read `.status` and called `addStatusListener`/`removeStatusListener` on it without a null check. One-line fix: a null animation now falls back to the 300ms beat instead of touching it. App code otherwise unchanged from v2.7.142 (the dismiss-animation wait itself, the khata balance fix, the 24-site close fix). The v2.7.142 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.142] - 2026-12-10

### Fixed

- **Supersedes v2.7.141 — do not install that version; install this one instead.** v2.7.141's tag Android build failed on 4 tests, all in my new sheet-close tests — and the first failure exposed a real bug in the shared helper, not just a test bug: the helper waited on `Route.popped` to know the dismiss had finished, but `popped` completes when `didPop` is called, on the pop frame itself, before the reverse animation has run — so the save still started on the same frame as the pop, reproducing the exact jank the fix exists to kill. `dismissSheetPromptly` now waits on the route's transition animation actually reaching `dismissed` (status listener, 2s bounded fallback), and falls back to a 300ms beat when there is no route. The tests are fixed the same way the code was: the close test now pumps in 50ms steps and asserts the save never starts while the sheet is still up (one frame of removal-timing slack); the error assertions use `textContaining`, because the error snackbar reads "$failedMessage: $e"; and the tests use explicit pumps instead of `pumpAndSettle` after a save, because the 30s "Saving…" snackbar timer trips `pumpAndSettle`'s `!timersPending` assertion and the fake clock races past the 10s error snackbar before it is asserted. Everything else is unchanged from v2.7.141: the khata balance fix, the 24-site close-pattern fix, the sale-linked edit carry, the idempotent retries, and the guarded-balance and refresh tests. The v2.7.141 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.141] - 2026-12-10

### Fixed

- **"Fix this" (video, 2026-12-10 ~10:12 PKT), "The problem is the entry hangs when completing" (10:21 PKT), "It hangs while closing. Like look at that detail at how it closes you will feel sluggish etc." (10:23 PKT), and "The same problem is all over the app." (10:24 PKT) — two linked faults, fixed together. (1) The khata balance that did not move: a Rs. 1 "misc" udhaar put on Saim via the Khata Entry dialog Items mode landed in the ledger (sale 1796879565677, entry khata_sale_1796879565677_1796879568308, LOAN Rs. 1, live) but Saim's card still showed "Rs. 0, Cleared", because `processMobileSale` wrote the entry and then recomputed the balance with no optimistic write — unlike Money mode, which writes the cache and the customers node optimistically — and the recompute's `get()` missed the just-written entry and persisted 0 three seconds after it landed. Items mode now gets the same optimistic treatment (cache + customers node move at once, from the known new balance), the authoritative recompute never persists a lower balance when the just-written entry is missing from its snapshot (one bounded re-read, then snapshot plus the known entry, never below the optimistic balance), and khata cache updates now re-emit the customers list, so a fresh ledger entry moves the card without waiting for another customers-node write. A repair pass (`repairStoredKhataBalances`) runs once per session and raises the 18 already-stale stored balances back in line with their ledgers (raise-only — it never lowers a balance, never touches a ledger entry); Saim's stored balance now reads Rs. 1 from the ledger, and the next Rs. 1 udhaar shows Rs. 2 at once. (2) The sluggish close, app-wide: the Confirm handler popped the sheet and then did the save on the same frame while the keyboard was still up, and the success overlay and error snackbar sat behind a `context.mounted` guard on the sheet's own (already unmounted) context, so they were dead code — the sheet froze half-closed for about a second and the user got zero confirmation, zero error, ever. One shared helper (`core/utils/sheet_completion.dart`) now serves every sheet and dialog: dismiss the keyboard first, pop at once, start the work only after the dismiss completes, and deliver the result on the live underlying screen — a brief "Saving…" indicator while the save runs, "saved" when it lands, or an error with a Retry action when it fails or times out (every save await is now bounded, 25s by default, so a stalled write surfaces instead of hanging). The same broken pattern was fixed at 24 sites: khata entry dialog (Money and Items), khata customer/quick-khata/promote/delete/clear-all dialogs, khata details edit, vendor record-payment / edit-payment / add-bill dialogs (double-pop), vendor PO and vendor save dialogs, vendor delete, checkout finalize and the cart sheet, catalog product save, items-to-bring add/edit and delete, expense add/edit, the two WhatsApp receipt dialogs, the header backup-screen push, and the brain search-result tap. There was no single shared helper before — each of ~50 sheets hand-rolled `showModalBottomSheet`, which is why the same bug was re-typed in 18 files; the helper is the single root cause fix, plus the missing keyboard dismiss app-wide and the stream-rebuild amplifier (each save fans out into several collections re-emitting ~100ms later, mid-dismiss — the work now starts after the dismiss, so it cannot steal frames from the close). Saves are idempotent where a retry could double-write (Items-mode sales keep their per-attempt clientTxId, Money mode mints one khata entry key per attempt, vendor payments/bills and expenses mint one id per attempt; vendor payment edits, PO/vendor/product saves and deletes are upserts or removes by id). Secondary findings from the same live data: (a) sale 1796879258183 totals Rs. 25 but its Ramzan entry reads Rs. 35 — no app creation path can produce that (entry amount and sale total both derive from the same `total`), so it came from a later edit of the entry amount, which used to leave the sale untouched; `updateKhataTransaction` now carries a sale-linked edit onto its sale (total, payment leg, subtotal and single line price). (b) Four of 2026-12-10's khata sales have entries created then tombstoned — no app auto-delete path exists; entries are deleted only by the user's own swipe-to-delete with confirm, so those were deleted deliberately on the phone this morning. The vendor payment edit/delete paths are untouched — that chapter stays closed. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. Tests: new widget tests for the shared close path (sheet closes promptly with the keyboard dismissed before the save starts, success shown on the underlying screen, failed save shows an error with Retry and the retry succeeds, a stalled save times out and surfaces instead of hanging, a slow save shows "Saving…" while it runs, `dismissSheetPromptly` alone pops and unfocuses); guarded-balance unit tests (the 2026-12-10 Rs. 1 stale-snapshot case never persists 0, the missing entry's delta is added, an entry present in the snapshot is never double-counted, a missing PAYMENT subtracts, the optimistic floor holds, tombstones stay excluded); `IncrementalCollection.refresh()` re-emits the current state and is a no-op before ready; `saleIdFromKhataSaleKey` and `newKhataEntryKey` unit tests.**

## [2.7.140] - 2026-12-10

### Fixed

- **Supersedes v2.7.139 — do not install that version; install this one instead.** v2.7.139's tag Android build failed on 1 test: my new Ask-sheet duplicate-warning test tapped Confirm while it sat below the fold of the 800x600 test viewport — the warning row makes the card taller, and the tap missed (Offset 603 outside the 600-high root). The test now scrolls Confirm into view first, as a shopkeeper would on a small phone (the sheet scrolls). App code unchanged from v2.7.139: duplicate guard, step 13 of the deep-AI program. The v2.7.139 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.139] - 2026-12-10

### Added

- **"Also add more ai capabilities" (2026-12-09 23:18 PKT), "Other than the voice add all and add more important as well" (23:21 PKT), and "last" (23:25 PKT) — duplicate guard, step 13 of the deep-AI program (the last item of the extended program, completing the authorised program). The brain now spots a sale or payment that looks like a duplicate BEFORE it saves: when the owner confirms an entry, the brain checks the live records and, when an identical or near-identical record already exists, warns on the understood-entry card — "This looks like the one you already entered" — showing the existing record (who, what, amount, when) and letting the owner choose Save anyway or Cancel. Design, stated plainly: (1) what counts as a duplicate — a sale is the same calendar day + the same items (catalog product id, else the normalized name, same quantity on every line) + the same total + the same khata customer when the sale is on credit + the same method when the entry names one, a khata loan or wasool is the same day + the same amount + the same direction + the same customer, a vendor payment is the same day + the same amount + the same method on the same vendor's purchase orders, a vendor bill is the same day + the same amount on the same vendor's orders, and an expense is the same day + the same amount + the same normalized label, while a vendor order is NOT guarded — an order is a new commitment, not a payment, and a repeat order of the same amount is a genuine second order, and Quick Entry already left it unguarded; (2) the day compared is the day the write will stamp — khata and expense writes stamp now, so their check always compares today, while vendor payments, vendor bills and sales honour the entry's book date, so their check compares that date, and the guard never compares a date the write cannot honour; (3) the lists are the dashboard's live lists — the same ones the search by words reads (sales from the dashboard sales stream, the rest from the dashboard inputs) — so the guard never fetches and never disagrees with the screen, a record whose day cannot be read never matches, and an ambiguous sale item (a product not yet picked) never matches; (4) a hit is a WARNING, never a rejection — the card shows it in amber and Confirm still writes, a genuine repeat must always be saveable and saving it writes exactly one more record (the sale's clientTxId idempotency is per Confirm, not per entry, so a repeat Confirm is a second sale, never a merged one), the warning is computed once when the card appears and names the existing record's full details — amount, method, when — so the owner can tell whether it still applies after an edit on the card, while the Quick Entry path re-checks on every reparse so its warning stays fresh, and the Quick Entry sale case that step 4 explicitly left empty is now filled — same-day same-item same-total, through the same shared module, with the existing "Add anyway" tick gating Confirm; (5) no payout action exists in the parser — payouts (owner draws) are entered from the dashboard, not the brain — so there is nothing to guard there, and the guard covers every entry type the brain can write except a vendor order. It never moves money, writes an entry or deletes anything — it only warns, and the owner decides. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. The vendor payment edit/delete paths are untouched — that chapter is closed. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. This completes the authorised deep-AI program; nothing beyond it is built unless he asks. Tests: the same wasool twice warns with the existing record named, a different amount, day or customer stays silent, a loan of the same amount is not a wasool duplicate, a quick-ledger name matches its own entries and never another customer's, the same sale twice warns with item, amount and method named, a different quantity, total, day, item or customer stays silent, a backdated sale matches the sale from that day, a different method stays silent when the entry names one, no method named matches any method, a paisa of rounding dust does not hide the duplicate, an ambiguous item never warns, a sale whose day cannot be read never matches, the same vendor payment twice warns with the PO named, a different method or vendor stays silent, the same vendor bill twice warns, the same expense twice warns, a different label stays silent, a vendor order is never a duplicate, an unconfident entry or one with no amount never warns, no records means no warning, the sale describe() names the items, method and day and the khata customer for a credit sale, and the Ask-sheet card shows the warning with the record named while Confirm still saves it anyway, with no warning when nothing matches.**

## [2.7.138] - 2026-12-10

### Fixed

- **Supersedes v2.7.137 — do not install that version; install this one instead.** v2.7.137's tag Android build failed on 2 tests: (1) the dashboard did not compile — the BrainDayData I built inside `_buildDashboardContent` read `allSales`, but that list lives in the StreamBuilder's builder in the caller, not in `_buildDashboardContent` or `DashboardInputs`; the method now takes the sales list as a parameter and the caller passes it; (2) my correction-search test expected the amount as `Rs. -3,000`, but the app formats a negative amount as `-Rs. 3,000` — the test expectation was wrong, the search itself had found the correction. The search-by-words behavior is unchanged from v2.7.137: search by words, step 12 of the deep-AI program. The v2.7.137 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.137] - 2026-12-10

### Added

- **"Also add more ai capabilities" (2026-12-09 23:18 PKT), "Other than the voice add all and add more important as well" (23:21 PKT), and "last" (23:25 PKT) — search by words, step 12 of the deep-AI program (the eighth item of the extended program). The brain now finds any record from words: "find the Lays bill from last week", "find Jamshad's payments", "find the 5000 sale on Tuesday", "where is the Falak order?" Design, stated plainly: (1) records searched — sales, khata entries (loans and wasool), vendor orders and vendor payments, expenses, cash movements (owner draws and transfers), and drawer corrections, every list one the dashboard already holds (sales from the dashboard sales stream, the rest from the dashboard inputs), so the search never fetches and never disagrees with the screen — one known limit: the dashboard sales stream covers the full history until the sales-ts backfill lands and the last 7 days after it, so a sale older than the stream cannot be found and the answer never claims it was searched; (2) the question is parsed, never guessed — a search verb (find / search / where is / show me / look for), an amount word (a number — "5000", read off whole tokens so "2nd" never reads as 2 and "5,000" reads as one amount), a date word (last week, this month, last month, yesterday, today, or a weekday — the most recent day with that name), a record-type word (sale, bill, wasool, udhaar, khata, payment, order, vendor, expense, payout, correction, transfer), a method word (cash / online), and the name words that are left, and a question with no search verb is not a search — the caller falls through to the other intents; (3) a record matches only when EVERY filter the question named passes — the amount is exact, the day is in the named window, the method matches when one was named, and a name word scores at or above the bar (0.55, the same bar the reports use) against the record's names with the same scorer the sale branch matches customers with, so one matcher never drifts from another, a number longer than 7 digits is an id (a PO id, a sale id) and matches by substring because the shared scorer strips digits, a record whose day cannot be read is never matched when a date was named, and a search naming a person never returns another person's records — the name filter is a hard gate, not a ranking; (4) results are most recent first, at most 5, each carrying the kind, the title, the date and the amount, and where it opens — a sale opens the Transactions screen filtered to that sale's id, a khata entry opens the customer's ledger filtered to their name, a vendor order or payment opens the Vendors screen filtered to that order's id, and an expense, a movement or a correction opens Daily Cash on that day, so a tap lands on the record, never a dead list; (5) no match says so plainly, never an invented record, never a zero quoted as a fact. The dispatch checks the search before the reports and before the sale/out intents — a "find" verb means find the record, not a total — and the dashboard skips the entry attempt for a search question, because "find the 5000 sale" has a digit and the word 'sale' and the parser would otherwise offer to WRITE a sale. It never moves money, writes an entry or deletes anything — it only finds. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. The vendor payment edit/delete paths are untouched — that chapter is closed. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Duplicate guard follows after it, in its own build. Tests: "find the Lays bill from last week" returns that sale with date and amount; "find Jamshad's payments" returns his wasool most recent first, no loans, no other customer; "find the 5000 sale on Tuesday" returns that sale only, a same-day same-amount wasool kept out by the type word; "where is the Falak order?" returns that vendor bill with the due named; "find Falak's payments" returns the vendor payment row; an expense, a payout and a correction are found by name; a cash sale is found only among cash sales; a PO id reads as an id, not an amount; an amount with a comma reads as one amount; at most 5 results, most recent first; no match says so plainly with an empty list; a search naming a person never returns another person's records; a date word keeps out-of-window records; what is not a search stays not a search — a report question, "where is the cash?", a bare "find", and an entry ("sold 2 atta for 500 cash") are all not searches; dispatch tests for all four brief examples, a report question staying a report, and the 5000-sale search beating the sale intent.**

## [2.7.136] - 2026-12-10

### Fixed

- **Supersedes v2.7.135 — do not install that version; install this one instead.** v2.7.135's tag Android build failed on 6 tests, all in my new code or my new tests: (1) the price-watch test file failed to load — `const result = brainPriceWatch(...)` called a function in a const context, now a plain `final`; (2) my "what do we owe vendors" dispatch test built a brain with no shop context, so the vendor-dues answer was the not-loaded line instead of the totals — the test now carries vendor dues, the code is unchanged; (3) the new "Did any vendor raise prices?" suggestion chip made the Ask sheet one row taller and pushed the Confirm button off-screen in the widget tests, failing four entry-confirm tests — the chip is removed, the question still answers when typed. App code for the price watch itself is unchanged from v2.7.135. The v2.7.135 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.135] - 2026-12-10

### Added

- **"Also add more ai capabilities" (2026-12-09 23:18 PKT) and "Other than the voice add all and add more important as well" (23:21 PKT) — vendor price watch, step 11 of the deep-AI program (the seventh item of the extended program). The brain now flags when a vendor raises a price. Design, stated plainly: (1) last price per vendor per item, from the purchase orders — the vendor is their normalized name (vendorId can be 0 for desktop push keys, so the name is the stable key, the same convention as smart ordering's last-supplier lookup), the item is its catalog product id when the line carries one, else its normalized name, and the price is the line's unit cost (cost_price / costPrice / unit_cost / unitCost via the cost guard's readers), with lines carrying no unit cost or zero quantity skipped; (2) chronology — orders walked in bill-day order, an unreadable day counting as the oldest, ties broken on the order key, and lines for the same item on one bill collapsing to the first line's price; (3) a raise is the latest change only — the newest order's unit price against the previous order's for that same vendor and item, so an old raise that stayed high is not re-flagged, and a newer order at the same or a lower price clears it; (4) threshold — the new price must be more than 5% above the previous AND at least Rs. 5 more, so neither cheap items nor big ones nag on dust (Rs. 100 → Rs. 120 flags; Rs. 100 → Rs. 103 stays silent); (5) severity — amber for a raise, red at 25% or more; (6) first price is not a raise, and a different vendor charging more is never blamed on the first vendor — the comparison is strictly the same vendor and the same item; (7) surfaces — BrainFlags after the smart ordering (a price rise is the least urgent thing the brain flags), reaching the watch banner and the statement flags footer, at most 5 flags, biggest rise first, each naming the vendor, the item, the old price, the new price, the rise and the bill date, and the brain answers "did any vendor raise prices?" from the same list (checked before the vendor-due intent, so "what do we owe vendors" still answers with the vendor totals). The morning brief's flags section picks the raises up automatically through brainFlags. It never moves money, writes an entry or messages a vendor — it only flags, and the owner decides. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. The vendor payment edit/delete paths are untouched — that chapter is closed. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Search by words and duplicate guard follow after it, each in its own build. Tests: a vendor charging Rs. 100 then Rs. 120 is flagged with vendor, item, old and new price named; the same price stays silent; a small rise below the threshold stays silent (both the 5% and the Rs. 5 floor); a first price stays silent; a different vendor charging more is not blamed on the first vendor; a price drop clears an earlier raise; a 25%+ hike is red; items match by product id across a renamed line; lines with no unit cost or zero quantity carry no price; no orders means no raises, never an invented one; raises sort biggest first and cap at five; the answer lists vendor, item, old and new price, and no raises says so plainly; dispatch tests for the question, the vendor-dues question keeping its answer, the flag reaching the watch banner after the smart ordering, a steep hike flag being red, and Dec 7 staying locked.**

## [2.7.134] - 2026-12-10

### Fixed

- **Supersedes v2.7.133 — do not install that version; install this one instead.** v2.7.133's tag Android build failed on one test: the ambiguous-vendor test read the exact vendor name 'Falak Naz', which is a clear 1.0 match, not an ambiguous one — the test was wrong, the code was right. The test now reads 'Falak', a substring of both vendors at 0.85, so the ambiguity is real. App code unchanged from v2.7.133: bill photo, step 10 of the deep-AI program. The v2.7.133 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.133] - 2026-12-10

### Added

- **"Also add more ai capabilities" (2026-12-09 23:18 PKT) and "Other than the voice add all and add more important as well" (23:21 PKT) — bill photo, step 10 of the deep-AI program (the sixth item of the extended program). Photograph a vendor bill and the brain enters it as a purchase order — through the understood-entry card, nothing written until Confirm. Design, stated plainly: (1) pipeline — photo → vision model → structured JSON → pure parse → vendor match → ParsedCommand (vendorOrder) → the understood-entry card → Confirm → the EXISTING vendorOrder write path (saveVendorPurchaseOrder), no second write path; a photographed bill accumulates into the vendor's open purchase order when one exists, exactly as a typed order does; (2) vision — Gemini gemini-3.6-flash first (inline image data), NVIDIA NIM fallback (OpenAI-style image_url to nemotron-3-nano-omni-30b-a3b-reasoning), both asked for STRICT JSON with a "certain"/"unsure" confidence on every field and told never to guess a figure, vision calls get 30s instead of the 12s text timeout, and the NVIDIA vision call is implemented but NOT verified on the device yet — the key lives in the user's Settings, so only photographing a bill on his phone proves it, and a failure there shows the real error; (3) fields read — vendor name, bill date, lines (item, quantity, line total), and the bill's own total; a line whose amount cannot be read keeps a null amount and is named on the card as not added, never guessed; (4) total reconciliation — the lines are added up and shown next to the bill's own total, a difference over Rs. 1 is flagged on the card and never silently adjusted, the total written is the bill's READ total, and when the bill shows no total the total is the lines added up and the card says so; (5) vendor match — the same scorer as the typed paths (exact 1.0, substring 0.85, token-overlap + edit-distance blend, bar 0.55), clear at 0.75+ with no rival within 0.10, ambiguous otherwise with candidate chips, and no match leaves the read name for the shopkeeper to confirm as a new vendor, never guessed; (6) uncertain fields — marked with "?" on the card, and Confirm stays blocked until the shopkeeper taps "Checked"; (7) offline — the photo is kept in the Ask sheet while it is open and the read can be retried from the kept bytes, and no AI key saved refuses plainly; (8) the photo rides along as a base64 data URL on the purchase order (the same shape the vendor PO sheet stores in bill_url), the lines ride as the PO items, and the bill date becomes the book date — so a backdated bill books on its own date, and a typed vendor order now also carries its picked book date through, aligning it with the vendor Pay / Add Bill dialogs. It never moves money, writes an entry, places an order or messages a vendor before Confirm. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. The vendor payment edit/delete paths are untouched — that chapter is closed. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Vendor price watch, search by words and duplicate guard follow after it, each in its own build. Tests: a full certain read parses vendor, date, lines and total; an unsure field stays unsure; an unreadable line amount stays null and is named, never a zero; no total read means the total is the lines added up; nothing read at all keeps a null total, never a silent zero; a lines-vs-total gap over a rupee flags a mismatch while the read total is written; a one-rupee rounding difference is not a mismatch; fenced JSON is extracted and no JSON returns null; exact and substring vendor names match clearly; two close vendors are ambiguous, never guessed; a weak best match is ambiguous; nothing close is no match; a matched vendor and a total make a confident vendor order; an ambiguous vendor reaches the card for picking; no total means not confident; the Confirm gate blocks a missing total, an unresolved vendor, an unreadable vendor name, and an unchecked unsure read, and passes a resolved, checked bill and a vendor confirmed as new; lines map to PO items with unit cost to the paisa and unread lines skipped; the bill sentence names the lines, the mismatch and the unread lines; Gemini reads the bill with the photo as inline data; Gemini failing falls back to NVIDIA with an image_url; no keys returns null; a rejected key throws AiAuthException; a reply with no JSON is a bad reply, never an empty bill.**

## [2.7.132] - 2026-12-10

### Added

- **"Also add more ai capabilities" (2026-12-09 23:18 PKT) and "Other than the voice add all and add more important as well" (23:21 PKT) — smart ordering, step 9 of the deep-AI program (the fifth item of the extended program). The brain now tells you what to order, from whom, when items run out — from sales speed. Design, stated plainly: (1) sales-speed window — the last 7 days (today + the previous 6, the LAST 7 DAYS chart's window and the dashboard sales stream's guaranteed window), speed = units sold in the window ÷ 7, and every flag and answer states the window; (2) reorder point — fewer than 7 days of stock left (days left = stock ÷ speed), stock 0 is 0 days left and the most urgent; (3) suggested quantity — enough to cover the next 14 days (ceil(speed × 14 − stock), at least 1), a suggestion only, stated as "order about N", and the owner decides; (4) vendor — the last supplier, the most recent purchase order whose items contain the product (productId first, then the normalized name), and no PO ever carrying it says "no supplier on the books", never invented; (5) speed unknown — no sales in the window means the item is not flagged and its speed is never guessed, and the catalog's own low-stock rule (stock < 15) already flags slow movers, so this module names the unknown-speed low items in the answer instead; (6) matching — a sale item matches the catalog by productId, then by normalized name, and a sale item matching nothing or a sale whose day cannot be read is skipped, never attributed; (7) surfaces — BrainFlags after the due reminders (money owed outranks ordering), reaching the watch banner and the statement flags footer, red when out of stock and amber otherwise, at most 5 flags, fewest days left first, and the brain answers "what should I order?" and "what is running out?" from the same list, while "what is low on stock?" keeps the low-stock answer; the Ask sheet gains a "What should I order?" suggestion chip, and the cloud snapshot carries the order list so the fallback answers with the same figures. It never moves money, writes an entry, places an order or messages a vendor — it only recommends. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. The vendor payment edit/delete paths are untouched — that chapter is closed. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Bill photo, vendor price watch, search by words and duplicate guard follow after it, each in its own build. Tests: an item selling 2 a day with 6 in stock is flagged with about 3 days left, its last vendor named and 22 to order; an item with 30 days of stock stays silent; exactly 7 days of stock stays silent; an out-of-stock item with sales is most urgent at 0 days left; no supplier is said plainly, never invented; the vendor is the most recent order carrying the item; a sale item matches by name when it carries no product id; sales outside the 7-day window do not count; a sale item matching no catalog product is skipped; at most 5 flags, fewest days left first; a low item with no recent sales is named as unknown speed, never flagged with a guessed speed; a well-stocked item with no recent sales stays silent; the catalog not loaded yet says so, never a zero; the answer lists items with days left, speed, quantity and vendor, and names unknown-speed low items separately; the check never moves a figure; "what should I order?" and "what is running out?" answer from the list, nothing running out says so, no stock list says so, "what is low on stock?" keeps the low-stock answer, the order flag reaches the watch banner after the due reminders, and an out-of-stock order flag is red.**

## [2.7.131] - 2026-12-10

### Fixed

- **Supersedes v2.7.130 — do not install that version; install this one instead.** v2.7.130's tag Android build failed 8 test files on two compile errors in the new reports code: the windowed-sale branch passed a nullable window to `reportSaleWindow` (Dart does not promote through the `||` chain as written — now an explicit null check first), and three `const BrainReportDay(...)` test literals used `DateTime(...)`, which has no const constructor (the same trap as v2.7.126's non-const defaults). Both are fixed; the behavior is unchanged from v2.7.130: natural-language reports, step 8 of the deep-AI program. The v2.7.130 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.130] - 2026-12-10

### Added

- **"Also add more ai capabilities" (2026-12-09 23:18 PKT) and "Other than the voice add all and add more important as well" (23:21 PKT) — natural-language reports, step 8 of the deep-AI program (the fourth item of the extended program). The brain now answers any question about the shop's numbers, from the figures: "how much did I sell last week?", "who is my biggest debtor?", "how much did I pay to Falak?", "what was my best day this month?", "how much cash did I take yesterday?", "how much did I spend on vendors this week?" Design, stated plainly: (1) on-device intents first, deterministic code over the figures, never LLM arithmetic — every answer states the figure, the date range it covers, and how it was counted; (2) two sources, each one the dashboard already shows — sale, cash taken and best day read the Total Sale history rows (the same unified day model as the hero), vendor spend and vendor-paid read the purchase orders directly, because a vendor payment on a day with no sale and no closing has no history row and the rows would silently drop it; (3) windows — last 7 days (today + the previous 6, the LAST 7 DAYS chart's window), this month, last month, today, yesterday, with "last week" and "this week" both meaning the last 7 days and the range always stated; (4) partial coverage — the history only goes back 30 days, so a last-month question says when its window ran past the history ("from 10 Nov, as far back as I have") instead of quoting a short total as the whole month; (5) vendor names are matched the same way the sale branch matches customers (exact 1.0, substring 0.85, token-overlap + edit-distance blend, bar 0.55, a rival within 0.10 is ambiguous and the answer names both, never guesses); (6) cash taken is a flow, not a balance — what came into the drawer (cash bills + unbilled cash + same-day cash wasool), with the legs stated for today and yesterday; (7) not duplicated — the biggest debtor is the existing debtor ranking (only new words: "biggest debtor"), the morning brief and due reminders are reused where a question overlaps them, and a question with no data says the figures are not loaded yet, never a zero as a fact. The Ask sheet gains a "How much did I sell last week?" suggestion chip, and the cloud snapshot carries the last-7-days and this-month sale totals so the fallback answers with the same figures. It never moves money, writes an entry or messages anyone. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. The vendor payment edit/delete paths are untouched — that chapter is closed. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Smart ordering, bill photo, vendor price watch, search by words and duplicate guard follow after it, each in its own build. Tests: last-7-days sale totals 143,310 with the range stated; this month totals the month to date; last month is partial (20,000 from 10 Nov) and says so; best day this month is Dec 7 at 28,330; vendor spend last 7 days is 26,580 from the orders; Falak this month totals both payments (13,520); a short name matches by substring; an unknown vendor says so; two vendors sharing a name are ambiguous, never guessed; cash taken today (5,000) and yesterday (19,980) read the day totals; cash taken last 7 days sums the rows (114,380); no recent days means no report, never a zero; dispatch tests for all six questions, the biggest-debtor words, an unknown vendor, no-history, and "yesterday sale?" keeping the old short answer.**

## [2.7.129] - 2026-12-10

### Added

- **"Also add more ai capabilities" (2026-12-09 23:18 PKT) and "Other than the voice add all and add more important as well" (23:21 PKT) — morning brief, step 7 of the deep-AI program (the third item of the extended program). Each morning the brain gives a short plain-words brief at the top of the dashboard, above the watch banner: yesterday's close, who owes, what's low, what's due, and any live flags — and it answers "morning brief" and "how was yesterday?" from the same brief. Design, stated plainly: (1) a summary, not a new calculation — every figure is one the dashboard already computed (yesterday's close from the history row, split drawer + pile the same way the yesterday answer does; who owes and what's due from the due reminders; what's low from the shop context; the flags from brainFlags), so the brief can never disagree with the screen it came from; (2) it appears on the first dashboard load of the day, once per day, dismissible with the ✕, never a push — the date it was last shown is stored in secure storage and recorded when it first appears, so a restart the same morning never shows it twice, and the session flags reset when the business day rolls over; (3) order — yesterday's close, who owes (past-due khata, worst first, top 3), what's low, what's due (vendor dues, total and biggest), flags; a section with nothing to say says so plainly ("Nothing is past due", "Nothing is low", "Nothing owed to vendors", "The figures all check out"); (4) no duplication — the flags line names only the flags the owes/due sections did not already name (self-check, anomaly alerts, shortage, pile), so a due reminder appears once, never twice; (5) it never moves money, writes an entry or messages anyone. The Ask sheet gains a "Morning brief" suggestion chip. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. The vendor payment edit/delete paths are untouched — that chapter is closed. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Natural-language reports, smart ordering, bill photo, vendor price watch, search by words and duplicate guard follow after it, each in its own build. Tests: a seeded morning (Dec 8 close, one past-due debtor, one low-stock item, one vendor due) produces a brief naming all four with the right figures; a quiet morning says so plainly section by section; a vendor past-due is not listed under who owes and its flag is dropped; no yesterday figures says so, never a zero; a sale with no closing says the closing wasn't counted; a counted pile that disagrees is stated apart, never added (Dec 7: 6,000 counted vs 4,490 app, 1,510 gap, never 22,810); an unloaded stock list says so; the brief never moves a figure; the self-check flag is kept first; the once-a-day rule (never shown, shown today, shown yesterday, the date key); the adapter reads the same brief the card shows with the corrected Dec 7 online 14,400; "morning brief" and "how was yesterday?" answer from the brief; "yesterday sale?" keeps the old short answer; "morning brief" with no yesterday says the figures aren't loaded yet.**

## [2.7.128] - 2026-12-10

### Added

- **"Also add more ai capabilities" (2026-12-09 23:18 PKT) and "Other than the voice add all and add more important as well" (23:21 PKT) — due reminders, step 6 of the deep-AI program (the second item of the extended program). The brain now watches what is owed and reminds before it is late, as a BrainFlag reaching the watch banner and the statement flags footer (the same surfaces the self-check and the anomaly alerts use), and it answers "who owes me?" and "what is due?" from the same data. Design, stated plainly: (1) khata — a customer balance still unpaid, aged by its OLDEST unpaid credit (payments apply to the oldest loans first, FIFO, so a part-payment never hides how long the remaining money has been owed); (2) vendor — a purchase order with a balance still due, aged from the bill date; (3) bands — past 7 days amber, past 30 days red, 7 days or less stays silent as normal shop credit; (4) floor — only balances above Rs. 100 are reminded, so a Rs. 40 balance never nags; (5) one flag per debtor or order, at most 5 per run, worst first (red, then oldest, then biggest), computed on dashboard load inside the memoized bundle — a passive reminder, never a push, never spam. All detection is deterministic code over the live ledgers, never LLM guessing; every reminder names the person, the amount and the age in plain words; it NEVER moves money, writes an entry or sends a message to anyone. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. The vendor payment edit/delete paths are untouched — that chapter is closed. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Morning brief, natural-language reports, smart ordering, bill photo, vendor price watch, search by words and duplicate guard follow after it, each in its own build. Tests: an 8-day-old khata balance is reminded with person, amount and age named; a 2-day-old balance stays silent; a 7-day-old balance stays silent; a 31-day-old balance is red; a Rs. 40 balance never nags; a settled khata stays silent; a part-payment does not hide the age of the oldest unpaid credit; a payment repays the oldest loan first; an 8-day-old vendor due is reminded; a settled vendor order stays silent; a 2-day-old vendor due stays silent; at most 5 flags, worst first; the check never moves a figure; "what is due?" answers from the reminders with person, amount and age, and says so plainly when nothing is past due.**

## [2.7.127] - 2026-12-10

### Fixed

- **Supersedes v2.7.126 — do not install that version; install this one instead.** v2.7.126's tag Android build failed 1 test file: the new anomaly-alerts test used non-const default lists and missed the dashboard_metrics import, so brain_anomaly_alerts_test.dart failed to load (993 tests passed, 1 file failed to load). Both are fixed; the app code is unchanged from v2.7.126: anomaly alerts, step 5 of the deep-AI program. The v2.7.126 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.126] - 2026-12-10

### Added

- **"Also add more ai capabilities" (2026-12-09 23:18 PKT) and "Other than the voice add all and add more important as well" (23:21 PKT) — anomaly alerts, step 5 of the deep-AI program (the first item of the extended program). The brain now watches the shop's figures and flags anything off-pattern as soon as it appears, as a BrainFlag reaching the watch banner and the statement flags footer (the same surfaces the self-check uses). Design, stated plainly: (1) a big drawer gap — counted more than Rs. 500 below what the recorded flows say should be in the drawer (the Dec 5 gap was Rs. 5,960 short); the overage direction is deliberately not flagged, because a counted drawer above the books is the unbilled cash sale the day model infers (Dec 8's 19,980 is exactly that). (2) a big pile gap — counted pile more than Rs. 500 from the app's pile, either direction (the Dec 7 gap was Rs. 1,510). (3) a sale off-pattern — on a closed day, more than double or less than half the median of the previous 7 days' sales. (4) a payout off-pattern — on a closed day, more than double the median cash out and at least Rs. 5,000 above it. (5) a vendor overpayment — paid more than the order cost with a payment in the last 7 days, worst first, max 3. Pattern rules need at least 3 prior days and run only on closed days, so a normal morning never flags. All detection is deterministic code over the figures, never LLM guessing; every flag names both figures and the reason in plain words; it never moves a figure or writes an entry. Not duplicated: reconciliation is the self-check's job; small gaps are already flags; duplicate detection is the later duplicate-guard step. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. The vendor payment edit/delete paths are untouched — that chapter is closed. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Step 6 (due reminders) follows in its own build. Tests: drawer gap above Rs. 500 flagged with both figures named; small gap silent; overage not an anomaly; pile gap flagged; sale above/below the usual flagged; payout above the usual flagged; ratio-met-but-excess-not silent; pattern rules need history and a closed day; overpaid vendor payment flagged; paid-in-full silent; old overpayment silent; overpayment capped at 3 worst first; normal and reconciled days silent; Dec 7 locked figures silent; anomalies reach brainFlags after the self-check flag.**

## [2.7.125] - 2026-12-09

### Fixed

- **Supersedes v2.7.124 — do not install that version; install this one instead.** v2.7.124's tag Android build failed 1 test: a credit sale with no customer ("sold 2 atta udhaar 500") parsed as a sale instead of being refused. Root cause: the sale branch's window search tried the bare quantity window "2", which normalises to "" — and every string contains "", so it scored 0.85 against every customer and the first one won. The shared match scorer now returns 0 for an empty query. The v2.7.124 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.124] - 2026-12-09

### Fixed

- **Supersedes v2.7.123 — do not install that version; install this one instead.** v2.7.123's tag Android build passed compilation but failed 4 tests, all in the new word-based sales entry: (1) a credit sale ("sold 2 atta udhaar to jamshad 500") parsed as unknown — the customer match ran on the whole text including the item words ("atta jamshad" scores 0.33 against "Jamshad Mamu", below the bar), so no customer was found. The sale branch now tries every contiguous run of words against the customers and takes the best run (highest score, then longest, then latest), removing the winning run by position so the item match sees only the item. (2) `ParsedCommand.copyWith` had no `preview` parameter, which the Quick Entry candidate override passes — added. (3) Quick Entry's duplicate-check switch was not exhaustive for the new sale action — a sale case is added (no duplicate warning for sales yet; that belongs to the duplicate-guard step). The v2.7.123 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.123] - 2026-12-09

### Fixed

- **Supersedes v2.7.122 — do not install that version; install this one instead.** v2.7.122's tag Android build failed on 2 compile errors in the new word-based sales entry: (1) the step-7 preview switch in `command_parser.dart` was not exhaustive — the new `CommandAction.sale` had no case there (sales return from the sale branch before that switch, so the case is a defensive unreachable guard); (2) the dashboard's new catalog loader collided with the existing `_loadBrainProducts` stock loader of the same name — the entry-parse loader is renamed `_loadProductsForEntry`. The app code is unchanged from v2.7.122: word-based sales entry, step 4 of the deep-AI program. The v2.7.122 tag was not moved. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online.**

## [2.7.122] - 2026-12-09

### Added

- **"Also add more ai capabilities" (2026-12-09 23:18 PKT) and "Other than the voice add all and add more important as well" (23:21 PKT) — word-based sales entry, step 4 of the deep-AI program. The gap (from the v2.7.116 audit): no parser sale action existed, so the brain could understand wasool, loans, orders and payments but not a sale said in words. Now it can. (1) A new parser sale action: "sold 2 atta for 500 cash" and "sold 3 Lays 150" parse into a sale — items fuzzy-matched against the catalog on the same scorer as people, quantities, amounts, payment method. The amount rule, stated on the card: a named amount is the TOTAL ("for 500" = Rs 500 for the lot; "250 each" = Rs 250 per piece); no amount means the catalog price × quantity. An ambiguous item (two close rivals, or a weak fuzzy hit) is shown as a pick on the card — never guessed into the wrong product — and Confirm stays blocked until it is picked; an unmatched item is refused, never written. "atta 5kg" never reads its 5 as a quantity. A spoken total that does not divide evenly (500 / 3) rounds the unit price to the paisa and shows Rs 500.01 on the card before Confirm, never silently after. (2) The write goes through the existing `processMobileSale` path — idempotency claim on a checkout-attempt id minted once per entry before Confirm, sale record, stock transaction per item, khata ledger entry for khata methods — exactly as a manual checkout writes; no second write path. The understood-entry card (Confirm/Change/Cancel) shows the parsed sale with its reasoning — the price source ("as you said" vs "catalog price"), the stock count with a warning when the sale takes it below zero, the customer's due before/after for a credit sale — and nothing is written until Confirm. A ledger failure is reported plainly ("Sale recorded, but the Khata entry failed…"), never swallowed. (3) The method ask follows the wasool rules: Cash or Online asked explicitly (no silent Cash default), khata/udhaar when the words say so ("sold 2 atta udhaar to Jamshad 500" is a credit sale to Jamshad, with the customer matched first and their name tokens removed before the item match); the today/older question does not apply to sales. Change can re-price a sale (the new total re-prices the item) and switch its method, but never to 'Cash (Previous Day)' — a sale is paid now — and never to khata, which needs a customer Change has no picker for. (4) The sale consults the shared corrections memory (`brain_corrections_v1`) like the Ask and Quick Entry paths: an item alias taught once ("aata" → Atta) applies here too, and a corrected khata sale stores its customer with the phrase so the credit side is never lost. Quick Entry gets the same sale in its preview — item line, stock, Cash/Online chips, candidate picker — with Confirm dimmed until the item is picked and the channel is chosen. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. The vendor payment edit/delete paths are untouched — that chapter is closed. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Step 5 (anomaly alerts) follows in its own build. Tests: parser sales (spoken total, catalog price, per-unit, khata sale, no-customer refusal, JazzCash channel, no-channel → null, unmatched refusal, 5kg quantity rule, paisa rounding, no catalog refusal); executor sales through `processMobileSale` (exact sale written, khata customer + zero tendered, attempt id carried, ambiguous/method-less/item-less refusals before any write, ledger failure reported); corrections memory (item alias applies, khata sale keeps its customer); sentence tests (price source, catalog price + low-stock warning, khata due); Ask-sheet widget tests (sale blocks Confirm until Cash/Online picked; ambiguous sale asks which item and writes the picked product).**

## [2.7.121] - 2026-12-09

### Added

- **"Is the ai fully integrated?" (2026-12-09 23:15 PKT) — Quick Entry consults the corrections memory, step 3 of the deep-AI program. The gap (from the v2.7.116 audit): Quick Entry never read BrainCorrections, so a correction the user taught the brain on the Ask bar — a name, an amount, an interpretation — was ignored in Quick Entry and the same mistake was repeated there. Fixed three ways. (1) Quick Entry now parses through the shared lookup (new `parseEntryWithCorrections`, used by the Ask path too, same code, no drift): stored name aliases rewrite the text first, then the rule parser, and a stored phrase correction overrides when the parse is not confident (the corrected command is synthesised and re-parsed through the same fuzzy matcher, so the correction can never mis-resolve). (2) Corrections are recorded on Quick Entry Confirm — the confirmed interpretation for the typed words, with the method actually written (wasool channel chip / method dropdown, saved-cash folded in exactly as the executor writes it) — into the same store (`brain_corrections_v1`), so the Ask bar applies it next time. (3) The cloud fallback in Quick Entry applies the same wasool rule as the Ask path (v2.7.120): a wasool whose words name no channel carries no method, so the cloud's Cash default can never leak into the preview or the recorded correction. Nothing is written before Confirm; the lookup itself never writes (a failing store still parses). Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online; Dec 9 opens 22,320 cash / 17,400 online. The vendor payment edit/delete paths are untouched — that chapter is closed. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Step 4 (word-based sales entry) follows in its own build. Tests: an alias taught on the Ask path is applied in Quick Entry; a stored phrase correction resolves a parse that is not confident; a correction recorded on Confirm is visible to the next parse on either path; with no corrections the parse is exactly the rule parse; the lookup never writes.**

## [2.7.120] - 2026-12-09

### Added

- **"Are you integrsting the deep ai as well?" (2026-12-09 16:11 PKT) — the brain wasool channel ask, step 2 of the deep-AI program. The gap: the Ask-bar brain path passed `entry.method ?? 'Cash'`, so a brain-entered wasool silently defaulted to Cash — the understood-entry card showed the method with a Change picker, but it was never asked. Fixed two ways. (1) The card now asks Cash or Online explicitly for wasool, like the khata dialog does since v2.7.116: a "Wasool received as" Cash/Online toggle, unpicked until tapped, Confirm blocked until picked (disabled button plus a guard that refuses the write), with the online-channel picker (Bank Transfer / JazzCash / EasyPaisa / Card) under Online. A channel the words named arrives pre-picked, and Change can still fix it. (2) The parser detects channel words: "by JazzCash", "through EasyPaisa", "bank transfer", "by card", "online", "cash", "in hand" and similar all map to the canonical channel, including preposition variants ("… 5000 by JazzCash" parses — the preposition is stripped before the amount is read), and a channel named before the amount is detected too; no channel words means no method, and the card asks. 'Cash (Previous Day)' is never a wasool channel (it is a money-out source; wasool today/older is asked separately), and vendor payments keep the six-method canon ("pay 3000 by card" still parses as Cash). The understood-entry sentence no longer claims Cash when no channel was named, the cloud interpreter is told to leave the method empty for a wasool with no channel, and the brain clears any method a cloud parse carried when the words name none. The sale rule (v2.7.99) and the wasool today/older bucketing (v2.7.114) are unchanged. Dec 7 locked (sale 28,330, closing 16,810 cash + 14,400 online); Dec 8 sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online. The vendor payment edit/delete paths are untouched — that chapter is closed. No dashboard redesign; the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. Steps 3 (Quick Entry consults corrections memory) and 4 (word-based sales entry) follow in their own builds. Tests: parser channel tests (no channel → null; by JazzCash / through EasyPaisa / bank transfer / online / by card / in hand / cash; channel before the amount; previous day is not a channel; vendor by card stays Cash); sentence tests (no channel → no Cash claim; JazzCash shown); Ask-sheet widget tests (Confirm blocked until Cash or Online is picked; Online then JazzCash writes JazzCash; a detected channel arrives pre-picked and confirms).**

### Fixed

- **Your screenshot 2026-12-09 15:09 PKT — two fixes. (1) The brain's answer leaked the prompt: asking "much cash should i have right now?" showed "Evaluate Question against Snapshot:** * Question:" with an "Answered by Gemini" label instead of a figure. Root cause: no on-device intent covered "how much cash should I have", so the question fell through to Gemini, and Gemini echoed meta text instead of answering — and the Ask sheet showed the raw reply unchecked. Fixed three ways: the brain now answers cash-on-hand on-device (new `cashOnHand` intent: the carried-forward balance split drawer + pile — Dec 7: Rs. 16,810 = drawer 12,320 + pile 4,490; an empty morning answers from the opening + today's flows, so Dec 9 answers Rs. 22,320), the Gemini/NVIDIA fallback now rejects prompt-echo replies ("Evaluate Question", "against Snapshot", "Snapshot:", instruction echoes) as empty so the other provider is tried instead of showing leaked prompt text, and the question prompt now tells the model to answer directly with no restating, evaluating or headings. (2) The Daily Statement header read "Opening Rs. 0" for Dec 9. Root cause: `dashboardDayTotals` never received an opening, so the day model defaulted it to 0.0 on every day — the header read that field. The dashboard now passes the Daily Cash summary's pool-chain opening into today's (and yesterday's) totals, the same call the history rows use, so Dec 9 opens at Dec 8's closing 22,320 (and Dec 9's opening online at 17,400). No other figure moves: no day-model getter reads the opening, and sale/in/out come from today's flows alone. Dec 7 stays locked (sale 28,330, closing 16,810 cash, closing online 14,400 — the live-data online diagnostic of 2026-12-09 proved 14,400, not the 11,880 asserted Dec 8 and repeated in the .117/.118 notes); Dec 8 stays sale 27,770, pile 2,340, closing 22,320 cash + 17,400 online. The red "Failed" badge (Drive backup 403) is untouched; vendor payment edit/delete paths untouched; hero, PERFORMANCE tiles and histogram untouched; no dashboard redesign. Tests: cash-on-hand intent on a closed day, an open day and an empty morning; the "is the cash right?" check still takes the check, not the balance; prompt-echo replies rejected on both providers with fallback; the question prompt carries the direct-answer line; opening passthrough into the day model with sale/in/out untouched.**

## [2.7.118] - 2026-12-09

### Fixed

- **Supersedes v2.7.117 — do not install that version; install this one instead.** v2.7.117's tag Android build failed on 1 test-file compile error: the new self-check test used `const DateTime(...)` (DateTime's constructor is not const — the same trap as v2.7.115's date gate) and omitted the required `sales` list in the empty-day inputs, so `brain_self_check_test.dart` failed to load (923 tests passed, 1 file failed to load). Both are fixed; the test file now uses `final` dates and passes `sales: const []`. The app code is unchanged from v2.7.117: the brain self-check plus the pool-chain fix (Dec 9 opens at Dec 8's closing 22,320). Dec 7 locked (sale 28,330, closing 16,810, online 11,880); Dec 8 reads sale 27,770, pile 2,340, closing 22,320. The v2.7.117 tag was not moved.**

## [2.7.117] - 2026-12-09

### Added

- **"Yes do that" + "Implement it as deeply as possible" (2026-12-09 00:08/00:12 PKT) — the brain self-check, step 1 of the deep-AI program. The brain now re-adds the day's figures from the raw entries (sales, wasool legs, payouts, counts, adjustments, movements) with its own accumulation and formulas in a new pure module (`core/brain/brain_self_check.dart`), independently of the day model, and compares sale, cash in, cash out, closing cash, drawer and pile against the screen — plus the opening against yesterday's closing minus yesterday's shortage. On any mismatch it raises a red BrainFlag ("My own adding disagrees with the screen", question "Is the cash right?", detail naming both figures, e.g. "the screen says closing 16,220, my own adding says 22,320"), which reaches the watch banner and the statement flags footer, and the "Is the cash right?" intent answers from it. It runs on dashboard load (inside the memoized bundle, once per snapshot) and when asked. It NEVER moves a figure — it only flags. Agreement is silence. Tests: Dec 7 locked figures agree (sale 28,330, closing 16,810, drawer 12,320 + pile 4,490, online 11,880); Dec 8 restated figures agree (sale 27,770, pile 2,340, closing 22,320); seeded closing/sale/opening disagreements are flagged with both figures named; the opening check is skipped on the 1st of a month; a shortage lowers the next opening by exactly that much.**

### Fixed

- **Pool chain dropped the older wasool from the next opening (found while building the self-check): Dec 8 closed 22,320 but Dec 9 opened 16,220, 6,100 short. The v2.7.115 change took older wasool out of the counted take (it goes straight to the pile), but `summarizeDailyCash`'s closed-day chain contribution is take-based and never added it back. The chain now adds the day's older wasool cash for days from 2026-12-08 onward (before that day the take held it, so nothing is added back); the online chain needs no such term. Dec 9 now opens at Dec 8's closing 22,320. Dec 7 is locked and unchanged (its take held the older wasool). The desktop mirror has the same chain shape — desktop parity is a follow-up, not in this build. The vendor payment edit/delete paths are untouched — that chapter is closed. No dashboard redesign in this release (the Daily Closing + Daily Statement merge is a separate unpicked design); the TOTAL SALE hero, the 4 PERFORMANCE tiles and the histogram widget are untouched. The later deep-AI items (brain wasool channel ask, Quick Entry corrections memory, word-based sales entry) follow in their own builds.**

## [2.7.116] - 2026-12-09

### Fixed

- **Supersedes v2.7.115 — do not install that version; install this one instead.** v2.7.115's tag Android build failed on 1 Dart compile error: the new date gate in `daily_cash.dart` was declared `const DateTime _olderWasoolLeavesDrawerOn = DateTime(2026, 12, 8)`, but Dart's local `DateTime` constructor is not const (only `DateTime.utc` is) — 403 tests passed, 39 failed to load. The gate is now a `final`. The v2.7.115 tag was not moved. The app code is unchanged from v2.7.115: counted drawer pure today's cash (Dec 8 sale 27,770, unbilled 19,980, pile 2,340, closing 22,320), wasool asks Cash or Online explicitly, Dec 7 locked (sale 28,330, closing 16,810, online 11,880).**

## [2.7.115] - 2026-12-09

### Fixed

- **"No they werent in todays cash those 6060 thats what i asked you million times to show useful information make the dashboard useful" (2026-12-08 23:49 PKT) + "the wasool sometimes is online so ask that as well if its online or offline" (2026-12-08 23:51 PKT) — two wasool fixes. (1) The counted drawer is pure today's cash: older wasool cash goes straight to the pile and is NEVER in the drawer, so the count-time unbilled figure (`drawerCashUnrecorded` / `DayAccounting.fromParts`) no longer subtracts older wasool from the counted drawer and no longer removes it from the pile. Dec 8 restates: unbilled 13,880 → 19,980, total sale 21,670 → 27,770 (bills 7,790 + unbilled 19,980), cash in 19,980, pile −3,760 → 2,340, closing 16,220 → 22,320 (drawer 19,980 + pile 2,340). The 40 in the app's 6,100 older-wasool total is Sahib Khan's Rs. 40 wasool, recorded 2026-12-08 17:26 PKT — the 15:19 screenshot showed 6,060 before it landed; it no longer affects the unbilled figure. Gated to days from 2026-12-08 onward: Dec 7 is locked and unchanged (sale 28,330, unbilled 21,650, closing 16,810 = drawer 12,320 + pile 4,490, online 11,880) because on Dec 7 the older wasool cash WAS in the drawer and its subtraction was correct then. The brain's unbilled why-text and the drawer caption now say the same, date-aware. (2) Wasool entry now asks Cash or Online explicitly, next to the today/older question it already asks: the khata dialog shows a "Wasool received as" Cash/Online toggle (starting unpicked, save blocked until picked) with an online-channel picker (Bank Transfer / JazzCash / EasyPaisa / Card) when Online is chosen, and Quick Entry shows the same Cash/Online chips on the wasool preview with Confirm blocked until picked. Cash wasool goes to the cash buckets, online wasool to the online buckets — never silently defaulted to Cash (the parser returns no method for wasool, so Quick Entry always used Cash before). The brain's understood-entry card already shows the method with a Change picker, so it is unchanged. The sale rule (v2.7.99) and the wasool today/previous bucketing (v2.7.114) are unchanged. The vendor payment edit/delete paths are untouched — that chapter is closed. Desktop parity is a follow-up (the desktop mirror still uses the old inference). Tests: Dec 8 and Dec 7 `fromParts` fixtures pin both sides of the gate; the Dec 8 summarize restatement (sale 27,770 via fromParts, pile 2,340, closing 22,320); the today/older leg test rewritten so the split moves the take, not the inference; an online older wasool lands in online buckets only; the drawer caption omits the older-wasool term from Dec 8 on.**

## [2.7.114] - 2026-12-08

### Fixed

- **Supersedes v2.7.113 — do not install that version; install this one instead.** v2.7.113's tag Android build failed on 1 Flutter unit test: the "wasool buckets by its own method" test in `dashboard_day_totals_test.dart` still expected legacy (older) wasool to land in today's cash in (250 online / 100 offline), which v2.7.113's rule deliberately no longer does — older wasool is previous cash. The test now marks those entries same-day (method bucketing for today's cash in, unchanged) and adds the older-wasool case (both totals 0). The app code is unchanged from v2.7.113: wasool follows the today/previous selection for cash in, the sale rule is unchanged, no Dec 7 figures move. The v2.7.113 tag was not moved.**

## [2.7.113] - 2026-12-08

### Fixed

- **"the wasool i told you should get counted in the previous cash if previous is selected todays only if todays selected" (2026-12-08 15:22 PKT) — wasool now follows the selection for cash in, not just for the sale. The bug: `khataReceived` summed ALL wasool, so the today/previous selection only drove the sale rule (v2.7.99) and never the cash bucketing — Dec 8 wasool 6,060 entered as previous still showed in today's CASH IN (Wasool 6,060, Total in 6,060) and in "Today's drawer cash". The rule now: wasool marked today counts in today's cash in as before; wasool marked previous/older counts in previous cash (the Cash Pool / pile) — never in today's cash in, drawer cash or cash total. Same for online wasool. The sale rule is unchanged (v2.7.99): same-day wasool counts in today's sale, older wasool is subtracted from the unbilled inference — and the carried-forward balances keep the older wasool whole, so no money is lost by the re-bucketing. Dec 8 restated (all 6,060 wasool was previous): today's cash in 0, today's drawer cash 0, pile +6,060 (pile 10,470); closing cash balance unchanged at 10,470; total sale stays 0. The older wasool now rides the closing roll-forward as its own line ("Wasool to previous cash") so the roll-forward still reconciles exactly, and the brain's why-text and the inflow line say the same in plain words. Regression tests: previous wasool excluded from cash in and drawer cash; same-day wasool included; online same; sale figures unchanged for both legs; pile gains the previous wasool. No Dec 7 figures move (sale 28,330, closing cash 16,810, closing online 11,880). Known: the closing count check still expects older wasool in the drawer at count time, so closing Dec 8 may flag a 6,060 gap — the money is in the pile, not missing; that check is the next step, not this release. Separate open item, not changed by this release: Dec 8's opening cash shows 22,810 while Dec 7 closed at 16,810 — the counted-pile double-count from v2.7.112, now sitting in live data. Desktop parity is a follow-up (the desktop mirror still counts all wasool in today's cash in; the shared parity fixture carries desktop overrides until then). The vendor payment edit/delete paths are untouched — that chapter is closed.**

## [2.7.112] - 2026-12-08

### Fixed

- **"Not that good assistant" (2026-12-08 14:46 PKT) — the alive brain's yesterday-cash answer was wrong on both closings: "Yesterday's sale was Rs. 28,330. The day closed with Rs. 22,810 cash and Rs. 2,130 online." The true Dec 7 closing is Rs. 16,810 cash (drawer 12,320 + pile 4,490) and Rs. 11,880 online. Two root causes, both in what the brain was fed, not in the answer text: (1) `yesterdayClosingOnline` read the closing record's `onlineAmount` — the day's online TAKE, a flow (2,130) — instead of the closing online BALANCE (11,880). The Total Sale history row carried no online balance at all, so the brain had nothing true to read. The row now carries `closingOnlineBalance` from the same Daily Cash summary call as `closingCashBalance`, and the brain reads it from the row. (2) The 22,810 was the 16,810 closing with the counted pile (6,000) added on top — the closing already includes the pile. The counted pile is now passed to the brain only for its own sentence ("You counted Rs. 6,000 for the pile, the app says Rs. 4,490 — Rs. 1,510 more in hand") and is never added to any balance; the yesterday answer now also shows the carried-over cash split ("That cash is drawer Rs. 12,320 + pile Rs. 4,490"). The cloud snapshot's Yesterday line reads the same two fields, so it is fixed too. The pile, closing and cash-check intents and the watch-banner flags were audited: they already state a counted pile separately and never add it — no change. The vendor payment edit/delete paths are untouched — that chapter is closed. No figures move (Dec 7 stays 28,330, closing 16,810, pile 4,490). No dashboard changes.**

## [2.7.111] - 2026-12-08

### Fixed

- **Supersedes v2.7.110 — do not install that version; install this one instead.** v2.7.110's tag iOS and Android builds failed on 3 Dart compile errors in the new alive-brain code: `brain_corrections.dart` passed bare `FlutterSecureStorage.read`/`write` tear-offs whose named key/value parameters don't match the store's positional function types (now wrapped in adapting closures), and `command_execution.dart` used `isPreviousDayCashMethod` without importing `models/daily_cash.dart`, where it lives (now imported). The tag was not moved. This release is v2.7.110's alive brain unchanged, plus those two fixes. No figures move (Dec 7 stays 28,330, closing 16,810, pile 4,490).**

## [2.7.110] - 2026-12-08

### Added

- **"I dont just want the summary I want ai integrated wholly inside my app and ai to work as a brain in my application that does the thinking" (2026-12-08 00:43 PKT); "Yesss both of them" (13:14 PKT) to entries-from-words AND watching-the-cash; "Like it should think like a real human being" (13:14 PKT); "Also think of it as personal ai assistant of this application" (13:15 PKT); "Yes build it it shouldn't just remember yesterday cash eytc it should remember everything the stock payment ledger deadlines low stock etc" and "A complete ai assistant of" (13:20 PKT); the expanding-memory / learns-from-its-mistakes vision (13:21–13:22 PKT) — the alive brain, phone only.** Five parts, one release: (1) the Ask bar understands instructions, not just questions — "Falak got 5000" parses offline to a vendor payment (a vendor who "got" money was paid; a customer who "got" something took it on credit), shows the understood-entry card in plain words with the reasoning ("You owe them Rs. 8,800. A payment drops what you owe — 8,800 − 5,000 = 3,800") and Confirm / Change / Cancel — nothing is written until Confirm, and the write goes through the shared executor extracted verbatim from Quick Entry (same Firebase writes, same vendor-PO selection, same saved-cash pile guard), so an Ask-bar entry is identical to a Quick Entry one. (2) The brain remembers the whole shop, not just today: yesterday's totals and closing cash/online, vendor dues and pending deliveries from all purchase orders, stock and low stock (catalog rule, below 15) from a one-shot catalog read, and the khata ledger it already had — "yesterday cash?" now answers from yesterday's closing (16,810), "how much stock of X?", "who do we owe?", "what is low?", "what is still to arrive?" all answer on-device; anything with no data says so plainly, never invented. (3) A watch banner above the greeting shows the first thing the assistant noticed, in plain words — pile gap, cash/online shortage, negative pile, out of stock, low stock, pending deliveries, vendor dues — red for money that doesn't add up, amber for things to look at; tapping it opens the Ask sheet on that item's question. (4) A persistent on-device corrections memory (secure storage, survives restarts): a confirmed interpretation is remembered for the same words, and a name the cloud interpreter resolved is remembered as an alias, so the brain doesn't repeat the same mistake; the offline memory keeps growing so the brain works fully with no internet. (5) Offline-first: on-device intents answer first; Gemini (`gemini-3.6-flash`) then NVIDIA (`nvidia/nemotron-3-nano-omni-30b-a3b-reasoning`) only for what local can't do, in that order — and the entry attempt only runs when the text looks like an instruction (digits + an action word), so a bare question answers as fast as before. The Ask bar placeholder is now "Tell me what happened — I'll handle it", on-device answers say "Answered by your assistant", and the sheet footer states the rule plainly. No figures move (Dec 7 stays 28,330, closing 16,810, pile 4,490). No dashboard cards removed or moved. The vendor payment edit/delete paths are untouched — that chapter is closed. Desktop dashboard/brain parity is NOT in this release (phone only).**

## [2.7.109] - 2026-12-08

### Fixed

- **"Make the above daily closing the same as this with clicking line to show details" (2026-12-08 12:02 PKT), "Yes" (12:26 PKT) — the Daily Closing card is now a SUMMARY card in exactly the Daily Statement's style (v2.7.106): five lines — Total sale, Cash in, Cash out, Closing cash, Closing online (five, not four — the closing card covers online too) — and tapping a line (long-press works too) opens its full detail below as a sub-card: SALE (Recorded POS bills, Unbilled cash, Unbilled online, of which Udhaar, wasool caption, Copy Note), CASH (the two-column flow grid, count line and roll-forward), ONLINE (Opening online, Today net, Pool transfers, Closing online balance). The View All / Daily Cash / + Add buttons, the DAILY CLOSING label and the collapse chevron are unchanged. The full detail content is unchanged — nothing removed, just behind a tap. No figures move (Dec 7 stays 28,330, closing 16,810, pile 4,490). Desktop dashboard is NOT in this release (phone only).**

## [2.7.108] - 2026-12-08

### Fixed

- **Supersedes v2.7.107 — do not install that version; install this one instead.** v2.7.107 failed in CI on two independent counts: the tag iOS run failed its version guard in 15s because `livecontainer_source.json` still said 2.7.106 in the tag commit (the feature commit updated pubspec/package.json but not the feed), and the main Android APK run failed on 1 Flutter unit test — "Gemini fallback NVIDIA empty content counts as a failed call" threw `GeminiFailure` reason `'unknown'` instead of `'empty'`. This release carries a temporary diagnostic print in that test so the CI log shows the thrown failure's reason/provider/status/detail, to pin the root cause. v2.7.107's changes (Gemini model `gemini-3.6-flash`, real-error surfacing, NVIDIA NIM fallback, DAILY STATEMENT label) are included in full, the tag was not moved. No figures move (Dec 7 stays 28,330, closing 16,810, pile 4,490).

## [2.7.107] - 2026-12-08

### Fixed

- **"Ai fix?" (2026-12-08 11:44 PKT) after the retry "No luck" (11:22 PKT) — the Ask-bar brain's Gemini fallback kept saying "I couldn't reach Gemini just now" with no reason visible. Root cause: the app called `gemini-2.0-flash`, which Google shut down on 2026-06-01 — every Gemini call 404'd. The key was never the problem; the earlier wrong-key theory is withdrawn. The model is now `gemini-3.6-flash`, Google's documented replacement (gemini-2.5-flash is also deprecated and was NOT used). Endpoint, prompts and timeouts are unchanged.**
- **Same messages — the brain now shows the real failure instead of the generic line.** A Gemini/NVIDIA call failure carries its status code + the provider's error message through to the Ask bar, e.g. "Gemini failed (404): models/gemini-3.6-flash is not found." A 400 carrying API_KEY_INVALID now reads as the key-rejected message (Google returns 400, not 401, for an invalid key); 401/403 still read as key-rejected; timeout, offline and bad replies each name their reason; the on-device question list still follows. On-device answers are unchanged and the brain never writes or moves money.
- **"the ai doesnt works use nvidia api as well" (2026-12-08 11:46 PKT) — NVIDIA NIM is now the fallback behind Gemini.** Order: on-device intents → Gemini → NVIDIA NIM (`nvidia/nemotron-3-nano-omni-30b-a3b-reasoning`, hello-probed 2026-11-17) → the real-error message. The Ask bar and Quick Entry "Try AI" share it. The NVIDIA key is saved in Settings → AI Settings ("NVIDIA key", `nvapi-…`, secure storage, never in chat or logs); a 401/403 from NVIDIA says plainly the NVIDIA key was rejected. No NVIDIA key saved means Gemini's error shows as before. Empty NVIDIA content (thinking only) counts as a failed call.
- **"DAILY STATEMENT" label (2026-12-08 11:46 PKT, screenshot) — the Daily Statement now has the same small-caps grey section label above it as the DAILY CLOSING label above the Daily Closing card.** Label only; no other layout change. No figures move (Dec 7 stays 28,330, closing 16,810, pile 4,490). Desktop dashboard is NOT in this release (phone only).

## [2.7.106] - 2026-12-08

### Fixed

- **Supersedes v2.7.105 — do not install that version; install this one instead.** v2.7.105's Flutter unit tests failed in CI (3 failures): the summary's Cash in / Cash out lines inherited the section totals' highlight and would have rendered green and large like Total sale and Closing cash — only the sale and the closing are highlighted now, as mocked — and two new detail-card tests used `find.textContaining`, which does not match the multi-span caption RichTexts; they now assert on the RichText plain text. v2.7.105's changes are included in full, the tag was not moved. No figures move (Dec 7 stays 28,330, closing 16,810, pile 4,490).

## [2.7.105] - 2026-12-08

### Fixed

- **Supersedes v2.7.104 — do not install that version; install this one instead.** v2.7.104's Flutter builds failed in CI: the new summary card header used `const Expanded` around a `Text` styled with the non-const `GraphiteTheme.sectionLabel` (GoogleFonts), a constant-evaluation error, so neither the iOS IPA nor the Android APK built and the Flutter unit tests could not compile. The desktop Electron build and its unit tests were green. Fixed here by dropping the `const`; v2.7.104's changes are included in full, the tag was not moved. No figures move (Dec 7 stays 28,330, closing 16,810, pile 4,490).
- **Do not install v2.7.105 — superseded by v2.7.106 (see above): its Flutter unit tests failed in CI on 3 new-statement test failures.**

## [2.7.104] - 2026-12-08

### Added

- **"Make this design similar to the one above it" (2026-12-08 10:23 PKT) + "show summary sorta or useful 4 lines and long pressing them opens this complete information" (10:24 PKT) — the Daily Statement is restyled like the Daily Closing card above it, as mocked in Variant S1, and compact by default.** The statement is now one SUMMARY card with four lines — Total sale, Cash in, Cash out, Closing cash — in the Closing card's plain label-value rows with small-caps headers and an (i) for the workings. Long-press (or tap) a line to open that section's full detail below as its own sub-card (Sale / Cash in / Cash out / Closing), long-press again to close it; several can be open at once. The detail content is unchanged from Variant A — same rows, same workings, same TODAY'S CASH / SAVED CASH badges, same pile/shortage flags in the Closing footer — only the default view is compact. The "?" circles are gone and there are no grey sublabels under rows: each section total's workings are a caption paragraph under the total ("Why? Bills 4,550 ... = 28,330."), and tapping any other row shows its workings as the same caption. The Ask bar, Synced pill and the v2.7.103 collapse chevron are untouched, and the dashboard above (hero, Performance grid, Last 7 Days, Daily Closing) is exactly as before. No figures move: Dec 7 stays 28,330, cash in 25,770, cash out 15,450, closing 16,810, pile 4,490. Desktop dashboard is NOT in this release (phone only) — follow-up.
- **Supersedes v2.7.103 — install this version; v2.7.103 need not be installed separately.** All v2.7.103 changes are included in full.
- **Do not install v2.7.104 — superseded by v2.7.105 (see above): its Flutter builds failed in CI on a `const` error in the new summary card header.**

## [2.7.103] - 2026-12-08

### Added

- **"Can you make the daily closing and daily statement retractable?" (2026-12-08 09:36 PKT) — the Daily Closing card and the Daily Statement section fold away and back.** Each header now carries a chevron: tap the Daily Closing title row or the Daily Statement header to fold that section to just its header row, tap again to bring it back. Both start expanded, and the choice persists across restarts (per section, in secure storage like the other phone settings), so a folded section stays folded. Folding hides content only — nothing is removed, no figure moves: Dec 7 stays 28,330, closing 16,810, pile 4,490. Desktop dashboard is NOT in this release (phone only) — follow-up.
- **Supersedes v2.7.102 — install this version; v2.7.102 need not be installed separately.** All v2.7.102 changes are included in full.

### Fixed

- **Stale wasool caption in the Daily Closing card.** The headline caption still said "Wasool is inflow, never new sales" — the pre-v2.7.99 rule. It now states the v2.7.99 rule plainly: wasool for today's credit counts in the sale, older wasool is inflow only. Wording only; no figure moves.

## [2.7.102] - 2026-12-08

### Fixed

- **"Idiot instead of the daily closing or something like that you should have implemented this section you removed those cards daily sale etc" (2026-12-08 08:31 PKT) — the dashboard is restored and the statement is added beneath it.** v2.7.101 removed the hero TOTAL SALE card and the Performance grid; that was wrong and is undone here. The dashboard is exactly as photographed again — greeting, To Bring banner, TOTAL SALE hero card (sparkline, vs-yesterday, long-press for history), PERFORMANCE grid (Total Online, Total Offline, Total Udhaar, Total Expenses), LAST 7 DAYS, Daily Closing card, dock — and the new section sits beneath all of it, nothing removed or rearranged.

### Added

- **"Add A of this beneath that" / "Do it" (2026-12-08 08:44 / 09:00 PKT) — Daily Statement (Variant A) beneath the dashboard, as mocked.** A "Daily Statement" header (date + opening cash + Synced pill), the Ask bar, then four numbered sections that add up line by line: 1 • Sale (billed sales + unbilled cash + unbilled online = total sale), 2 • Cash in (billed cash + unbilled cash + wasool older = total cash in; same-day wasool is named inside the unbilled figure, never added again), 3 • Cash out (vendor payments, loan given, deposit to online — each badged TODAY'S CASH — from today's cash, saved cash out badged SAVED CASH = total cash out), 4 • Closing (drawer counted + saved pile = closing cash), with the pile/shortage flags in the closing card's footer and the counted-pile row beneath. Every figure has a "?" with its workings; the sale total's why starts open. The statement reuses the v2.7.101 brain code (Ask bar on-device first / Gemini fallback, flags with exact figures, counted-pile check) and reads the same day model — the hero's Total Sale is not duplicated in the statement. No figures move: Dec 7 stays 28,330, closing 16,810, pile 4,490. Desktop dashboard is NOT in this release (phone only) — follow-up.
- **Supersedes v2.7.101 — install this version; v2.7.101 need not be installed separately.** All v2.7.101 changes are included in full.

## [2.7.101] - 2026-12-08

### Fixed

- **Supersedes v2.7.100 — do not install that version.** v2.7.100's Flutter builds failed in CI: the new dashboard screen had four unescaped apostrophes in single-quoted strings ("Today's cash vs saved cash", the glance/split "why" texts, the footer line), so the app did not compile and one dashboard test file failed to load. The other 828 Flutter tests passed, including all 25 new AI-brain tests. Fixed here by escaping the apostrophes; v2.7.100's changes are included in full. No figures move (Dec 7 stays 28,330, closing 16,810, pile 4,490).

## [2.7.100] - 2026-12-08

### Added

- **"Implement B" (2026-12-08 06:57 PKT) — dashboard Variant B (plain words), chosen over Variant A.** The dashboard is rebuilt around plain words: an AI summary card on top ("Today you sold Rs. 28,330..."), the numbers below as simple labeled rows ("Today at a glance": sale, cash in, online in, cash out, drawer counted, closing), a "Today's cash vs saved cash" split card (paid from today's cash, paid from saved cash, wasool today / older), a green cash-check strip (drawer + pile = closing), and the drawer and pile always as two separate numbers. The old hero card and Performance grid are gone — every number they showed lives in the new rows, with its workings one tap away. History moved to a "History" action in the glance card header. Greeting, items-to-bring banner, weekly chart, Daily Closing card and the dock are unchanged. Figures come from the live v2.7.99 day model, never the mockup's fixed text (the mockup's cash-in 22,770 / cash-out 12,450 were the pre-v2.7.97 basis; the live model reads cash in 25,770, cash out 15,450, today's-cash out 13,450). No figures move: Dec 7 stays 28,330, closing 16,810, pile 4,490.
- **"I dont just want the summary I want ai integrated wholly inside my app and ai to work as a brain in my application that does the thinking" (00:43 PKT) — the AI brain.** An Ask bar on the dashboard answers plain-words questions from the real day model and khata data — "how was today?", "who owes me the most?", "is the cash right?", plus wasool, sale, outflows, pile and closing — on-device first (English + Roman Urdu), with the existing Gemini fallback (same key/model as the command path) for anything the intents do not cover; when no Gemini key is saved the bar says so and lists what it can answer. The Ask bar answers only — it never writes or moves money. Proactive flags in plain words surface the existing checks and cite exact figures: cash/online shortage (red), a negative pile (red), and the counted-pile gap (amber, e.g. the Dec 7 pile: app says Rs. 4,490, counted Rs. 6,000, Rs. 1,510 extra in hand). Every figure has a "?" that opens its workings inline (Dec 7 sale: bills 4,550 + unbilled cash 21,650 + unbilled online 2,130 = 28,330). A "Counted the saved pile?" row on a closed day lets him enter the hand-counted pile (saved on the day's closing record); the dashboard then shows the flag or the green match — a counted pile never enters the day model, no figure moves. Desktop dashboard is NOT in this release (phone only) — follow-up.
- **Supersedes v2.7.99 — install this version; v2.7.99 need not be installed separately.** All v2.7.99 changes are included in full.

## [2.7.99] - 2026-12-08

### Fixed

- **Supersedes v2.7.98 — do not install that version.** v2.7.98's Flutter tests still failed on four counts: a rewritten deposit test used a `totalSale` getter the Daily Cash summary does not have, and three reconciliation-line tests still expected the old "wasool" leg label instead of the v2.7.97 "wasool older" label (figures identical, only the label changed). All four are fixed here; v2.7.98's changes are included in full. No figures move from v2.7.97's (Dec 7 stays 28,330, closing 16,810).

## [2.7.98] - 2026-12-08

### Fixed

- **Supersedes v2.7.97 — do not install that version.** v2.7.97's Flutter build failed in CI: the Daily Closings screen was missing the import for the day-model helpers (the app did not compile), and several older tests still pinned the pre-v2.7.97 rule that a deposit never touches the sale. This release fixes the missing import, updates those tests to the new rule (a today's-cash deposit raises the sale on a closed day; the Dec 4 fixture's 1,000 deposit counts 700 after the 300 correction pairing), and makes the day model treat a wasool total passed without its split as older credit — the legacy default — so no caller can silently lose the wasool from the sale. v2.7.97's changes are all included here in full; no figures move from v2.7.97's (Dec 7 stays 28,330, closing 16,810).

## [2.7.97] - 2026-12-08

### Fixed

- **"Total Sale include wasool, restate previous days; today's-cash payments always count" + "show today's vs yesterday's split everywhere".** Wasool now counts in Total Sale — but ONLY when it is for credit given TODAY (same-day). Wasool for previous days' credit never counts in today's sale. Every wasool entry (cash AND online) now asks "Today's credit / Older credit" — older is the default, one tap changes it — and the choice is saved on the entry and shown on the detail sheets. Previous days are restated by matching wasool entries to same-day udhaar (same customer, same day, same amount); only proven matches count as same-day, everything else is older: Dec 7 goes 19,330 → **28,330** (wasool 9,820 splits same-day 6,000 / older 3,820; the 6,000 is the loan repayment), Dec 4 stays 20,350, Dec 5 stays 17,870, Dec 6 stays 16,990. Marking the Dec 7 loan yesterday's cash now gives 22,330 (closing 10,810) instead of 28,330 (closing 16,810). Today's-cash deposits now count as operating out — money that left the drawer today counts in the sale like a vendor payment — while saved-cash deposits and owner draws never do, and correction-paired deposits never inflate the sale (the Dec 7 +6,390 correction and its paired deposit net to zero). The drawer (today's cash) and the pile (saved/previous cash) are now always shown as two separate numbers — never one merged total — on the dashboard, Daily Cash, Daily Closing and Total Sale History, and every detail line shows its source. Fixed along the way: on a day with no closing counted yet, a today's-cash deposit used to be subtracted twice from the balance (once as operating out, once as a pool movement); it now counts once. Closing cash 16,810 and pile 4,490 do not move.

## [2.7.96] - 2026-12-08

### Fixed

- **"Total Sale make the option every where that asks whether it was todays cash or yesterdays cash".** Every payment now asks: today's cash or yesterday's cash — vendor payments, expenses, khata loans (including the Rs. 6,000 loan case), Quick Entry, and pool transfers (Cash → Online deposits and owner draws ask too; withdrawals bring cash in, so they don't). Today's cash is the default, one tap switches. The choice is saved on the entry and shown on the detail sheets, so a payment marked yesterday's cash deducts from the saved-cash pile on the day it was paid and never shifts into the previous day. Plainly: the choice DOES move the day's figures — a yesterday's-cash payment stays out of the till check, so the counted cash finds less unbilled sale (on Dec 7, marking the 6,000 loan yesterday's would take Total Sale from 19,330 to 13,330 and closing cash from 16,810 to 10,810); marking it today's cash leaves the live figures unchanged. If a yesterday's-cash payment is bigger than the saved pile, the app now warns instead of silently driving the pile negative. The Total Sale History card now also lists the day's pool transfers (deposits, withdrawals, owner draws), so no money movement is missing from view — display only, no figure changes. Wasool is untouched, as decided. No history reclassified; Dec 4 (20,350 / 34,460) and Dec 5 (17,870 / 19,950) figures unchanged.

## [2.7.95] - 2026-12-07

### Fixed

- **"sign-in failed with 'client_secret is missing'".** The laptop Google sign-in never got past the token exchange: the app sent only the client ID, and this Google client requires a client secret at the token endpoint. The browser page saying "Signed in" only meant Google had issued a code. The app now sends the client secret — baked into the build the same way as the client ID — in both the sign-in exchange and the silent refresh, so a stored session can re-auth too. A build without the secret says so plainly instead of sending a request that cannot work. Plainly: v2.7.90's persistence fix was real, but it was not the blocker — the exchange was failing first. No totals, rows, or order changed.

## [2.7.94] - 2026-12-07

### Fixed

- **Supersedes v2.7.93 — do not install that version.** v2.7.93's app fixes are unchanged and included here in full (checkout returns at once instead of waiting on the receipt print; database reuses prepared statements so sync ingests and checkout run several times faster). Its CI test job failed on one test only: the new statement-cache test tried to open better-sqlite3 even where CI installs without the native binding. The test now skips that part cleanly when the binding is absent, proven both ways locally (binding present: full check runs; binding hidden: clean skip). No app code changed from v2.7.93; no totals, rows, or order changed.

## [2.7.93] - 2026-12-07

### Fixed

- **"application is a lot slow" + "debug it thoroughly deeply".** Deep debug pass over the desktop dashboard, every fix measured, not guessed. (1) Checkout no longer waits for the receipt print: the sale was saved first, then the app waited on the Windows-driver print — up to its 10-second timeout when no printer transport is configured, which is this laptop (USB printer, no network transport) — so every sale hung after the money tap. The sale now returns at once and the print runs in the background; a failed print still tells the cashier with the same message, just after the sale. (2) The database re-prepared the same SQL on every call: a 500-product sync ingest took 6.9 ms of re-compiling and now takes 1.5 ms, and checkout SQL took 1.16 ms per 20 sales and now takes 0.35 ms — prepared statements are now cached and reused in the product, sale, khata, customer, expense, and purchase-order paths. (3) The barcode scanner logged every single key press to the console, burying real diagnostics in noise — removed. Checked and found clean, no change needed: sale idempotency (double-tap cannot double-ring), database indexes, the search filter (under 1 ms per keystroke), the memoized product grid, license revalidation, the backup scheduler, and the 60-second sync tick (already delta-only). No totals, rows, or order changed.

## [2.7.92] - 2026-12-07

### Fixed

- **"Make the bottom one pill and also this master access drive backup is hiding whats behind it also font same as mobile icons" + "Make the pos terminal sales one pill as well".** (1) The Master Access / Drive backup status pill floated on top of the bottom nav and covered nav labels — it now sits in its own reserved band below the nav, so every nav label is visible at all times and nothing ever sits behind the pill. (2) The desktop font is now Inter, the same font as the phone, self-hosted in the app so it renders offline; Outfit and Playfair are gone. (3) The nav and pill icons now mirror the phone's icons (cart, document, grid, book, cube, dollar-circle, calendar, list, padlock); Barcode Printer and the Drive-backup cloud have no phone equivalent, so their glyphs are unchanged. (4) POS Terminal and Sales Records now share one pill-shaped container, each still separately tappable with its own active state. Supersedes v2.7.91 — do not install that version. No totals, rows, or order changed.

## [2.7.91] - 2026-12-07

### Fixed

- **Desktop theme now matches the phone, everything same as mobile.** The laptop POS screen used the phone's Noir Graphite tokens only in part: navy glass gradients, blue-grey scrollbars and table headers, and a blue-tinted body text made it read blue next to the phone's neutral graphite. Now the backdrop is flat graphite with only the faint platinum top aura, cards and glass panels use the phone's graphite gradients and platinum borders, scrollbars and the slate scale are neutral, the CHECKOUT button is the phone's platinum-gradient button, the active nav item is a platinum wash, and the drive-backup warning reads amber like the phone's warnings. Layout, labels, numbers, and the font stack are unchanged, and no totals, rows, or order changed.

## [2.7.90] - 2026-12-06

### Fixed

- **Laptop Google sign-in "completes but the app doesn't stay signed in".** The browser flow finished, but the app never saved the session: the save ran only when Google returned a refresh token, its result was ignored, and the signed-in status read only the disk cache. Now the sign-in fails loudly instead of reporting success when the session did not stick (no refresh token, failed save, or read-back mismatch each get their own plain message), a just-completed sign-in shows as signed in immediately without a restart, and a failed sign-in in the Drive backup button shows its real error instead of the misleading "Sign in with Google first". No totals, rows, or order changed.

## [2.7.89] - 2026-12-06

### Fixed

- **Laptop "hangs a lot / tap something and is very slow".** Two causes, both whole-list work per event. (1) Every reconnect re-downloaded all thirteen collections in full (a full get plus a hash over each whole node, including every sale) even though the live listeners already resume with just the changes; reconnects now issue no full download at all, and the full pass runs only on the first connect after launch. (2) The product catalog redrew every card on each tap and each sync reload: the grid is now memoized, the add-to-cart callback is stable, and an unchanged reload keeps the previous list so the category and filter work is not redone. No totals, rows, or order changed.
- **Download-bandwidth overage.** The same reconnect re-download is a real contributor: every launch and every reconnect downloaded the whole database again. That stops with the fix above; the first-launch full download stays as the safety net.
- **No Google sign-in option on the laptop.** No new sign-in UI was needed: the sign-in arrives with the already-landed build change (VITE_GOOGLE_OAUTH_CLIENT_ID passed into desktop builds) that ships in this same build, so the Drive backup button now offers Google sign-in instead of "setup needed".

## [2.7.88] - 2026-12-06

### Fixed

- **Same billing flash + refresh hang fixes, test failures corrected (supersedes v2.7.87 before install).** v2.7.87's app code compiled and 776 tests passed, but 4 new tests failed: the detach-grace test raced the async listener-cancel bookkeeping (the grace timer was scheduled only after the cancel future resolved, so it fired after the new listener arrived), and the three dashboard refresh tests hung on `close()` of a never-listened single-subscription stream. Listener bookkeeping is now synchronous and the tests use broadcast streams. The v2.7.86 fixes themselves are unchanged: no false "No products in catalog." flash, instant billing reopen, and swipe-down refresh no longer rebuilds the whole dashboard.

## [2.7.87] - 2026-12-06

### Fixed

- **Same billing flash + refresh hang fixes, compile error corrected (supersedes v2.7.86 before install).** v2.7.86's app code was right, but its CI runs failed to compile: the three child-event subscription fields in `incremental_collection.dart` were still typed `StreamSubscription<DatabaseEvent>` after the event-source refactor, so the new `ChildCollectionEvent` subscriptions could not be assigned. The field types now match. The v2.7.86 fixes themselves are unchanged: no false "No products in catalog." flash, instant billing reopen, and swipe-down refresh no longer rebuilds the whole dashboard.

## [2.7.86] - 2026-12-06

### Fixed

- **Billing no longer flashes "No products in catalog" while the catalog loads, and reopening billing is instant once loaded.** The shared collection stream used to replay its pre-sync empty state to every new listener, so the false empty message showed for ~0.5s on every open; listeners now wait for the first real sync instead, the billing screen shows the loading indicator until the catalog is loaded, and one session-level subscription keeps the products collection warm so reopening billing no longer re-syncs the whole catalog. The empty message now only shows when the catalog is truly empty.
- **Swipe-down refresh no longer re-downloads and rebuilds the whole dashboard; it just shows what's already live.** Pull-to-refresh used to await a throwaway stream probe (up to 4s) and then recreate the sales stream, flashing the screen blank and recomputing the whole day engine. The stream is now recreated only when the PKT business day rolls over past midnight; ordinary refreshes complete promptly with the live data.

## [2.7.85] - 2026-12-06

### Fixed

- **Same 1pt-above-home pill fix, test pin corrected (supersedes v2.7.84 before install).** v2.7.84's app code was right, but its Android runs failed on one stale test pin: `dashboard_dock_test.dart` still expected the old 8pt bottom padding. The pin now expects the 14pt padding. The pill fix itself is unchanged from v2.7.84: bottom edge 14pt above the screen bottom, 1pt of daylight above the home indicator, clearance 86pt, pill itself untouched.

## [2.7.84] - 2026-12-06

### Fixed

- **The floating pill now sits at least 1pt above the home bar, with daylight between them (your message: "The floting pill should at least be 1pt above the home").** v2.7.83's 8pt bottom padding let the home indicator overlap the pill's bottom-centre background (the indicator's top edge sits ~13pt above the screen bottom: 8pt margin + 5pt height, standard iPhone geometry). The dock's bottom outer padding is now 14pt, so the pill's bottom edge clears the indicator by 1pt, and the scroll clearance grew in step to the dock's true 86pt height (62pt pill + 24pt outer padding). Pill itself — fill, border, icons, no shadow, always visible — is exactly untouched.

## [2.7.83] - 2026-12-06

### Fixed

- **Same pill fix, corrected clearance (supersedes v2.7.82 before install): the scroll clearance is now the dock's true 80pt height.** v2.7.82's dock geometry was right, but its clearance constant (78pt) was 2pt short of the real dock height — the pill's 1px border counts in its padding, so the pill measures 62pt, not 60. Content could sit 2px under the pill at max scroll. The constant is now 80pt and the overlay test pins the measured height. v2.7.82 was never installed: its Android runs failed on that same overlay test, and the pill-position fix itself is unchanged from v2.7.82.

## [2.7.82] - 2026-12-06

### Fixed

- **The floating pill still sat a lot above the bottom (your message: "that pill is still alot above (no fixed)", picked design B): the bottom safety gap underneath the pill is gone, so it now rests just above the home bar like YouTube's.** The v2.7.79 flush (bottom 6→0) only moved the pill 6pt — the dock's SafeArea kept adding the phone's ~34pt bottom inset underneath it, so it still sat ~42pt above the screen bottom. The dock no longer reserves that inset (SafeArea bottom: false); the pill's bottom edge rests on its 8pt outer padding. The scroll clearance shrank in step (78pt dock height alone, no inset added), so content still clears the pill exactly at max scroll. Pill itself — fill, border, icons, no shadow, always visible — is exactly untouched. Note: the home indicator line may sit over the pill's bottom-centre background; the icons sit higher and are unaffected.

## [2.7.81] - 2026-12-05

### Fixed

- **The whole app felt laggy, with delays and hangs (your message: "the whole app feels laggy delays are there hangs etc"): taps and sheets no longer wait on the vibration tick.** Every tap used to `await` the haptic tick before doing anything — Pressable (18 usages app-wide) and 23 other tap/save/navigate sites — so a slow haptic channel on the phone stalled every tap. The tick is now fire-and-forget everywhere (`Haptics.fire`): the vibration still fires, only the wait is gone. Which haptic fires where is unchanged.
- **Same lag report: the dashboard no longer recomputes its figures on every rebuild.** The hero, chart, history, and udhaar figures ran the unified day engine ~50 times over the full sales/khata/orders lists on EVERY build, including header taps with unchanged data. They are now memoized per snapshot identity (same lists + same day/hour reuse the same figures; any new data recomputes). No totals, rows, or order changed.
- **Same lag report: khata screens no longer wait on a network round-trip per snapshot.** The three khata streams (customer khata, all khata entries, quick ledgers) fetched the deleted-entries tombstones with a fresh `.get()` on every snapshot event before emitting. Tombstones now ride a cached listener: snapshots emit at once, tombstone changes re-emit. Same rows, same tombstone rules, same order; the backfill gate is untouched and no migration runs.
- **Same lag report: search fields no longer re-filter the full list on every keystroke.** Vendor, Transactions, Khata, and Catalog searches wait for a short typing pause before applying the filter; typed text still appears at once. Clear buttons and barcode scan apply immediately. Same rows, same order.

## [2.7.80] - 2026-12-05

### Fixed

- **Vendor payment/bill edit and Undo failed with "record not found" while the rows were on screen (your video: "Payment record not found on PO #18 (looked for 1796483696415 among 0 records, 0 with IDs)"): the lookup now finds the copy holding the records.** Two causes, both in the lookup: (1) payments/bills stored as a keyed map (`{recordId: {...}}` with no `id` field inside) lost their identity when normalized, so the whole-collection scan could never match them — the map key is now the row's `id` (shared `poList` rule, applied in the PO model too, so the sheet passes the key instead of a position that only held on the copy the screen read); (2) the scan's vendor filter vetoed the single holding node when the directly-addressed copy was an empty duplicate shell with stale vendor fields — a unique id match now beats the vendor filter, which only disambiguates when several nodes hold the record. No data is deleted or rewritten; successful writes are unchanged, and the desktop (SQLite row ids) does not share this lookup.
- **Vendors-list Undo could hang with no message (your Dec 3 video symptom):** the list-screen Undo deletes now use the same 30-second bounded wait as the PO details sheet, so a stalled delete reports "Couldn't reach the server — check connection and retry" instead of hanging silently. A refused admin-password gate now shows a plain message ("Admin password is required to undo a record older than 30 minutes.") instead of returning silently — on the list screen, the PO sheet Undo/Edit flows, and the PO-profile edit. The 30-minute grace rule itself is unchanged.
- **Payment-row method text wrapped one character per line in your video ("P-a-i-d-v-i-a-C-a-s-h…"):** the PO-sheet payment card is restructured so the "Paid via …" line gets the full row width (amount and Edit/Undo move to a row below, unchanged in text and behavior); long methods like "Cash (Saved / Prev. Day)" now read on one or two normal lines.

## [2.7.79] - 2026-12-05

### Changed

- **Floating pill flush at the bottom edge (the user's direct instruction: "make it like that" — like YouTube's bar, which rests just above the home indicator):** the dock `Positioned(bottom:)` goes 6 → 0 and `kDashboardDockClearance` goes 84.0 → 78.0 (the pre-raise value) so content clearance tracks the flush position. The 6pt offset of v2.7.76 still did not rest like YouTube's. The pill itself is exactly untouched — same fill, border, icons, no shadow, always visible, overlay unchanged. At the flush position the iOS home indicator overlays the pill's bottom-center background (icons are centered and unaffected) — the requested rest position, and the shipped state before v2.7.66.

## [2.7.78] - 2026-12-05

Test-harness fix only — v2.7.77 is superseded before install. No behavior change: both v2.7.77 APK runs failed on the two payment-sheet persistence tests alone (730 other tests passed). Root cause, in the test harness: `MobileCheckoutScreen.initState` now also subscribes to the quick-ledgers stream (the v2.7.77 picker merge), and the persistence test's `FirebaseService` fake did not implement `getQuickKhataLedgersStream`, so its `noSuchMethod` threw while building the provider scope. The fake now returns an empty quick-ledgers stream. The v2.7.77 tag is not moved.

## [2.7.77] - 2026-12-05

### Fixed

- **Quick-khata customer names vanishing after a bill (reported as: names added in quick add customer showed on the Khata page but not when making a bill, and after a bill the record showed "Customer" even on the Khata page):** (1) the checkout customer picker now shows the same merged rows as the Khata page — a quick ledger appears under its real typed name (e.g. Ramzan) and the stray nameless record for the same key is hidden, so picking it passes the real name; search, the Walk-in row, and the typed quick-khata name field work exactly as before. (2) The 'Customer' fallback name is never stamped onto a ledger entry again — `khataSaleEntryJson` (fresh Khata sales and Move to Khata) and the manual khata-entry writer omit `quick_name` when the name is null, empty, or exactly 'Customer', so new entries inherit their display from older entries. (3) The ledger display derivation ignores `quick_name` values equal to 'Customer', so ledgers already poisoned by a stray-row bill (Ramzan's) immediately read their older real name again. No data is deleted or rewritten; no live-database surgery.

## [2.7.76] - 2026-12-05

### Changed

- **Floating pill lowered from 12pt to 6pt above the screen bottom (the user's pick, option B, from the three rendered designs):** the dock `Positioned(bottom:)` goes 12 → 6 and `kDashboardDockClearance` goes 90.0 → 84.0 so content clearance tracks the new offset. The pill itself is exactly untouched — same fill, border, icons, no shadow, always visible, overlay unchanged. The 12pt raise (v2.7.66) sat a little too high for the user; 6pt keeps daylight above the home indicator with half the gap.

## [2.7.75] - 2026-12-05

v2.7.74 is superseded before install: both its APK test runs failed on the same four new tests. Three harness causes remain after the .74 fixes: (1) the test providers sat inside `home:`, invisible to pushed/modal routes built by the Navigator above it — the fakes now wrap MaterialApp; (2) the card tap path awaits a haptic platform-channel tick before opening the details sheet (the v2.7.71 bug class), which never answers in the harness — the sheet test now opens the sheet with the card's long-press, which opens the same sheet synchronously; (3) the payment-sheet header Row overflows: the title measures ~324px in real Inter Bold 22pt against 350px of phone content width, so the X button was pushed partly off-screen on device too — the title is now wrapped in Flexible with ellipsis (no visual change when it fits; the X stays fully visible). The v2.7.73/v2.7.74 tags are not moved.

## [2.7.74] - 2026-12-05

Test fixes only — v2.7.73 is superseded before install. No behavior change: the v2.7.73 APK test run failed on its four new tests alone (app code compiled, 713 other tests passed). Root causes, all in the test harness: the Settings entry sits below the fold of the long ListView, so the navigation test must scroll it into view (and the pushed Transactions screen needs a FirebaseService fake in the Provider tree); the payment-sheet test's barrier-tap coordinates missed because the sheet fills the small default test surface (it now closes via the sheet's own X button) and the sheet header Row overflows the narrow default surface (the test now uses a tall surface — a pre-existing layout squeeze, flagged, not changed); and the Move-to-Khata sheet test called a private static that does not exist on TransactionsScreen (it now opens the sheet by tapping the sale's card, the way the cashier does). The v2.7.73 tag is not moved.

## [2.7.73] - 2026-12-05

### Fixed

- **All Transactions is reachable again (Settings → Data):** the Transactions screen ("All Transactions", with the sale-details sheet and "Delete This Transaction") existed with no navigation reaching it — only an unused import. It now opens from a "All Transactions" entry in Settings → Data. The 5-segment floating pill is untouched. A navigation test pins that the entry opens the screen.
- **Payment-sheet method no longer resets to Cash on reopen (root-cause fix for the Rs. 300 mis-bucketed sale):** the picked method was a local of `_openPaymentModal`, so every reopening of the payment sheet reset it to Cash while the picked Khata customer survived. On 2026-12-05 a Khata checkout failed on the `sale_tx` permission error after the sheet closed; the retry reopened the sheet, the method silently reset to Cash, and the Rs. 300 pickle sale saved as Cash with no khata ledger entry. The method is now kept on State, reset only when the sale completes or the cart empties, so the customer and the method stay in step on retry. A widget regression test pins it: pick Khata, close without saving, reopen, Khata is still selected.
- **"Move to Khata" correction on the sale-details sheet:** a cash sale can now be re-bucketed to Khata without changing the day total or the stock. The action appears only for cash-like sales, beside Delete. Flow: pick the customer (defaulting to the sale's own customer when it matches a record, quick-khata names allowed) → confirm screen stating the exact effect → the sale record's method and first payment leg become 'Khata (Udhaar)' and the linked `khata_sale_` ledger entry is created with the sale's own timestamp, exactly as a fresh Khata checkout writes it. Refuses when the sale is already Khata or already has a linked entry (fail-closed, so a double-tap cannot double the debt); when the ledger write fails the sale record is rolled back so a khata-method sale is never left without its entry. Unit tests pin the transform, the entry shape, the guard, and the bucketing effect (cash 300 → 0, udhaar 0 → 300, total unchanged); widget tests pin the sheet flow and the cash-only visibility.

## [2.7.72] - 2026-12-05

Repo hygiene only, no app behavior change. Checkout failed on device with `[firebase_database/permission-denied]` because the v2.7.36 checkout idempotency claims each attempt id in the `sale_tx` RTDB node before writing the sale, and `sale_tx` was listed in neither the live per-node rules nor `database.rules.json`. The live console allowance is applied separately by the owner; this release (1) adds `"sale_tx"` to `database.rules.json` with the same owner-only UID-lock read/write pattern as its sibling nodes so the gated rules file stays complete for the day it is deployed, and (2) corrects the false comment in `RtdbCheckoutTxStore` that claimed the `sale_tx` node needs no rules change. Idempotency fail-closed behavior is unchanged.

## [2.7.71] - 2026-12-05

v2.7.70 is superseded before install: its APK test run failed on one wiring test — the sheet-open path never opened the sheet in the test harness. Root cause: `showCashDetailSheet` awaited the haptic platform-channel future before opening the sheet, which stalls the open when the channel never answers (as in the test harness). The haptic tick is now fire-and-forget (`unawaited`), so nothing gates opening the sheet; no behavior change on device. No other code changed.

## [2.7.70] - 2026-12-05

Test fixes only — v2.7.69 is superseded before install. No behavior change: the sheet chrome widget was made public so the dismissal tests can pump it directly, the dismissal tests no longer depend on the bottom-sheet route plus the Firebase stream to assert the gestures, and two v2.7.68 undo-dialog expectations were corrected to the dialog's abbreviated date format ("5 Dec 2026", as rendered). The v2.7.69 APK test run failed on those test issues alone; app code compiled fine.

## [2.7.69] - 2026-12-05

### Fixed

- **Three ways back from the Cash/Online detail sheets:** the detail sheets had no visible way back — only a small drag handle. They now close via a visible X button (top right), a slide-down drag that actually dismisses (the content scrolls through a scroll-linked sheet, plus a drag zone on the handle), and the iOS-style swipe in from the left edge. All three work on both the Cash and Online sheets. Widget tests pin all three dismissal paths on both sides.
- **Test-compile fix from v2.7.68:** two tests declared `const day = DateTime(...)`, which is not a const expression and failed the APK test run; both are now `final`. No app code changed for this.

### Changed

- **Startup shows the SS Mart logo loading screen instead of the license gate (phone only):** the license check no longer gates the dashboard — an owner sign-in goes straight from the logo loading screen (logo centered on the graphite screen base, subtle loading indicator) to the dashboard, with no license, trial, device-code, or lockout UI and no dashboard license badge. The gate itself (`MobileLicenseGate`, `LicenseService`, `lib/core/licensing/`) is kept intact and unused, with a comment in `main.dart` saying where to re-enable it. Desktop Electron licensing is untouched.

## [2.7.68] - 2026-12-05

### Added

- **Undo for drawer corrections:** each correction in the Daily Cash "Drawer corrections" card now has an Undo button. Tapping it shows a confirm screen stating the exact opposite effect (direction, amount, day, reason, and the closing balance before and after), and on confirm posts an equal-and-opposite correction for the same day with reason "Undo of: \<original reason\>". The original record is never edited or deleted — both stay in history. Undoing an undo posts another opposite correction, restoring the original amount. A double tap cannot post the undo twice (the button disables while the undo write is in flight). Unit tests pin the undo spec (opposite amount, same day, undo reason, original untouched, pair nets to zero, undo-of-undo restores) and widget tests pin the confirm screen text and its confirm/go-back behavior. Phone only: the desktop lists corrections read-only (entered on the phone) and picks the undo correction up through sync; no desktop writer was added.

## [2.7.67] - 2026-12-05

### Fixed

- **"Back up now" stops asking for Google sign-in every time:** the manual backup now tries the saved sign-in first (the same silent reuse automatic backups already used) and only prompts when the saved session or Drive grant is gone. A silent failure falls back quietly to prompting; the owner-account check, cancel handling, and Drive app-data scope authorization are unchanged. Restore flows and automatic backups are untouched. Five unit tests pin the fallback order (silent token used without prompting; null/empty/throwing silent token falls back; prompting failure propagates).

## [2.7.66] - 2026-12-05

### Fixed

- **Floating dock sits a little higher:** the dashboard dock pill is raised 12pt above the screen bottom (it crowded the home-indicator area) and the scroll-content bottom clearance grows by the same 12pt, so nothing is hidden behind the pill at max scroll. Pill itself unchanged — same fill, border, icons, no shadow, always visible. Widget test pins the dock's bottom offset (12pt) and the clearance constant (90.0).

## [2.7.65] - 2026-12-05

Test fix only — v2.7.64 is superseded before install. No app code changed.

### Fixed

- The new v2.7.64 history-wrap widget test used `AppDateUtils` without
  importing it, so the test file did not compile and CI failed the APK
  run (669 other tests passed). The import is added. The app fix
  itself was unchanged and correct.

## [2.7.64] - 2026-12-05

Display-only fix: the Total Sale History outflow line no longer clips.

### Fixed

- The history row's outflow reconciliation line (vendors / expenses /
  udhaar out / saved-cash legs) wrapped at two lines with an ellipsis,
  so long rows — e.g. Thu 3 Dec, cash out 27,020 across three legs plus
  online out 2,900 — cut off mid-word at the card edge. All four
  subtext lines on the row now wrap onto as many lines as the card
  width needs, with no truncation. No text, order, or figure changed;
  no total or formula moved. A widget test with the long Dec 3 fixture
  proves the full line renders with no ellipsis or overflow at phone
  width, and the short Dec 4 / Dec 2 rows are unchanged.

## [2.7.63] - 2026-12-05

Test fixes only — v2.7.62 is superseded before install. No app code changed.

### Fixed

- Fixed five test assertions from v2.7.61 that did not match the shipped app
  code: the online till-gap tests now pass the `Typed` subject the real call
  site uses, the dock-overlay test unwraps the `Positioned` around the dock,
  and the detail-sheet test scopes the counted-closing figure to its 22pt
  till figure (the same Rs. 1,120 legitimately also appears as today's net
  cash in the balance block). CI caught all five; the app itself was
  unchanged and correct.

## [2.7.62] - 2026-12-05

Test fixes only — v2.7.61 is superseded before install. No app code changed.

### Fixed

- Fixed the new tests from v2.7.61 so they compile: the closing-captions test was
  missing a group close, one daily-cash test called its helper with the arguments
  the wrong way round, and the desktop chain test was missing the `payments`
  field the strict typecheck requires. CI caught all three; the app itself was
  unchanged and correct.

## [2.7.61] — 2026-12-05

### Money sheets that show every working, a plain till check, and a floating dock

Version 2.7.60 is superseded before install. Everything in the
2.7.56–2.7.60 entries still applies.

**"This is the reason i asked for user friendly details" — workings
on the money sheets.** The Offline/Online Cash detail sheets now
list every component feeding the balances: saved-cash payouts
itemised by vendor/expense with a saved-cash tag, pool transfers
in/out, drawer corrections, and closed-day refunds — each breaking
down a figure already counted above, never added again. The sheet's
own balance caption now holds exactly including these rows. Display
only; no formula changed.

**The missing Rs 5,000 (Hafiz Bilal, Cash (Previous Day), Dec 4).**
Traced end to end — payment write, PO read, event bucketing, pool
chain — no drop point was proven in the main path for a correctly
stored record. One real hole was found and fixed: a record stored
under the display label 'Cash (Saved / Prev. Day)' matched neither
bucket and vanished from every total; the saved-cash test now
recognises that label too. Whether the live 5,000 is stored under
that label is not proven from code alone — the device check decides:
the detail sheet must list the 5,000 payout row and Dec 5 must open
at 29,160 once it is counted.

**"Do you think this is easy to interpret and user friendly?" —
detail-sheet fixes.** No label or header truncates any more: labels
wrap at every width. The chain gap is fixed: a drawer correction on
a closed day was counted in that day's balance and dropped from
every later opening (Dec 4 closed at 34,460, Dec 5 opened at
34,160 — 300 vanished); closed-day contributions now carry
corrections, movements, refunds and saved payouts, and
opening(n+1) equals closing(n). The same fix was mirrored on the
desktop. Negative balances carry one plain line: across this month
so far, that much more money has gone out than has come in.

**Online till check fixed (real bug).** Closing Online is gross
money received before online payouts, but the till check compared
it against bills + wasool − online out, inventing a gap (Dec 4:
typed 500 vs expected −2,000, "2,500 more than expected"). The till
check now compares the typed take against recorded online inflows
only: Dec 4 reads Expected Rs. 0, Typed Rs. 500, "+Rs. 500
unbilled". The pool, shortage, extra-sales and balance formulas are
exactly unchanged — the regression figures do not move.

**Daily Closing card redesigned to the 3-second-scan layout.** The
six repetitive formula paragraphs moved out of the card body into
an (i) dialog in the card header. CASH and ONLINE are now two
distinct containers with prominent headers. Each has a Today's
Flow grid (Bills / Unbilled / Wasool / Total In vs Vendors /
Expenses / Udhaar / Total Out), a count line (Drawer Count /
Received Online with a green "+Rs. X unbilled" pill, red only on a
real shortage), and a Balance Roll-Forward (Opening; today's
drawer cash; saved-cash payouts only when over Rs. 0; Closing
Balance). Labels renamed: "Unbilled online (closing)" is now
"Unbilled online", "EXPECTED (TODAY)" is "RECORDED / EXPECTED" on
the detail sheet. Every line comes from the existing day-model
fields; no new maths, no hard-coded figures.

**Bottom dock floats.** The floating pill's drop shadow — the black
band seen around it — is removed, and the dock now overlays the
scrollable dashboard body instead of sitting in its own strip
below the content, so the page itself shows around the pill. The
pill's inside (fill, border, icons, order, spacing, shape) is
exactly untouched, it stays always visible, and the scroll content
carries clearance so nothing hides behind it. (An earlier backwards
reading of this request was corrected before shipping: nothing
inside the pill was changed.)

**Refunds note, stated honestly.** The workings rows for closed-day
refunds are built and tested, but no phone caller loads refunds
into the day computation today (the refund writer is desktop-only),
so those rows stay empty on the phone until refunds are loaded.
Nothing was invented to fill them.

## [2.7.60] — 2026-12-05

### Same release, one test expectation corrected

Version 2.7.59 is superseded before install: one new unit test
expected a recorded all-zero closing to count as activity, but the
codebase rule — a zero closing is not a usable closing, the day is
treated as unclosed — is correct and unchanged. The test now
asserts that rule, plus a nonzero closing counting as activity. No
app code changed. Everything in the 2.7.59 entry still applies.

## [2.7.59] — 2026-12-05

### No red −100% on an empty morning

On a just-opened shop with no bills yet, Total Online and Total
Offline showed a red "▼ 100.0% vs yesterday" — true arithmetic,
a false alarm. When today has no activity yet (no sale total, no
bills, and no closing recorded), both cards now show a neutral
"— vs yesterday" in slate, with no triangle and no red. The hero
card's pill reads flat the same way. The delta maths itself is
unchanged: the normal green/red comparison resumes with the first
bill of the day.

### History rows show the payouts behind the unbilled figures

Each Total Sale History row now carries an outflow line under the
inflow line, e.g. "Cash out 0 • Online out 2,000 (vendors 2,000)".
The channel totals always show — a 0 reads as 0, proving nothing
was counted — with the nonzero parts behind them: vendors,
expenses and udhaar-out for each channel, and the saved-cash leg
on the cash side where nonzero. The figures are the same
today/saved/online outflows the unbilled computation uses, so a
payout entered as Today's Drawer moves the row's cash-out and
unbilled figures together; a saved-cash payout is shown and
leaves the sale total unchanged. Display only — no total changes.
Everything in the 2.7.56 entry still applies; 2.7.58 is superseded
before install.

## [2.7.58] — 2026-12-05

### Same release, grid layout crash fixed

Version 2.7.57 is superseded before install: its new Performance
grid crashed in layout — a stretched row inside a scroll view
gets unbounded height, which Flutter refuses. The widget tests
caught it (all five failed); the dashboard itself would have hit
the same crash on opening. Rows are now height-bounded to their
tallest child, so the cards stretch safely and the hint renders
fully. No other code changed. Everything in the 2.7.56 entry
still applies.

## [2.7.57] — 2026-12-05

### Same release, release metadata fixed

Version 2.7.56 is superseded before install: its tag commit did
not bump livecontainer_source.json, so the iOS release guard
refused the tag batch, and one new widget test was missing an
import. The store file is bumped in this commit and the import is
fixed; no app code changed. Everything in the 2.7.56 entry still
applies.

## [2.7.56] — 2026-12-05

### Drive backup no longer blocked by one unreadable section

Backing up failed with "Could not read these sections for backup:
cash_movements", and the last phone backup stayed stuck on 30 Nov.
The phone reads each section separately, and the cash_movements
section cannot be read because the server rules on the live database
predate it — they do not list that section yet. The backup now
saves everything it can read and records the skipped section, with
the exact read error, in the backup's own manifest instead of
failing the whole backup. Restoring such a backup leaves the
skipped section completely untouched in the live data — it is
never wiped and never written. The backup screen names the
skipped section in plain words. Reads of the core sections
(sales, products, customers, khata, closings) still fail loudly,
as before. The header badge recovers from Failed on the next
successful backup. No server rules change is needed for the app
fix to work; adding the cash_movements section to the rules is a
separate one-line console step. The wasool and unbilled-cash
formulas are untouched in this release.

### Dashboard cards show the full hint

The "Tap or hold for detail" hint under Total Online and Total
Offline was cut in half at the bottom edge of the cards: the
fixed grid height no longer fit the delta row plus the hint row.
The Performance grid now sizes each row to its content, so the
full hint renders inside the card at every screen width, and the
same check covers the Total Udhaar and Total Expenses cards.

## [2.7.55] — 2026-12-05

### Same release, one test fixture fixed

Version 2.7.54 is superseded before install: its Android batch
failed exactly one unit test — the Dec 4 copy-text fixture
omitted the Rs. 12,900 recorded khata wasool, so the (correct)
engine read the whole Rs. 18,000 counted take as unbilled sales
and the expected 20,350 came out 33,250. The fixture is fixed;
no app code changed. Everything in the 2.7.54 entry still
applies.

## [2.7.54] — 2026-12-05

### Day-udhaar verification list, honest closing headline, wasool reconciliation

You asked whether there is a screen that shows a complete day's
udhaar so the 14,750 can be verified — there wasn't, so this build
adds one. Tapping the hero's "of which Udhaar" line, or any Total
Sale History row, opens the day's udhaar entry by entry: customer,
amount, time, and source (POS bill, Items-mode entry, Khata bill,
or bill with no khata entry), summing exactly to the same figure
the hero shows. Tapping an entry opens that customer's khata
ledger. Direct money loans are not listed: this is goods sold on
credit only, counted once each.

The Daily Closing screen's headline was showing the counted
cash + online (Rs. 18,500 on Dec 4) as if it were the day's sale.
It now shows the unified Total Sale (Rs. 20,350 on Dec 4) —
identical to the dashboard hero and the history row — with the
counted closing (Rs. 18,000 cash in drawer + Rs. 500 online) as
its own breakdown below, plus a today-scoped till-check line for
cash and online. The closing header date can no longer clip to
"Closing Sale: 202...": it reads "Closing — 4 Dec 2026" on its
own line. The Copy Daily Closing Summary text is rewritten to
the same reconciled format as the dashboard Copy Note. History
log rows label their totals as counted closing.

Total Sale History rows now carry a second reconciliation line
so the drawer total is visible at a glance: "Cash in 18,000
(unbilled 5,100 + wasool 12,900) • Online in 500 (unbilled
500)". The sale decomposition line is unchanged. No total
changed anywhere: the line is display-only reconciliation from
the same day model.

## [2.7.53] — 2026-12-05

### Same five-phase pass, one build error fixed

Version 2.7.52 is superseded before install: its release build
failed on a duplicate `_` parameter in the header status
cluster's backup listener — the tests had passed, the release
build caught it. One line changed, nothing else. The app code
is otherwise the 2.7.52 code; everything in the 2.7.50–2.7.52
entries still applies.

## [2.7.52] — 2026-12-05

### Same five-phase pass, one compile error fixed

Version 2.7.51 is superseded before install: its checks failed
to load one test file — the khata screen had two closing
marks swapped when the third ledger stream was added, so the
list section ended with `),` where a `;` belonged and vice
versa. Two characters changed, nothing else. The app code is
otherwise the 2.7.51 code; everything in the 2.7.50 and 2.7.51
entries still applies.

## [2.7.51] — 2026-12-05

### Same five-phase pass, eleven test failures fixed

Version 2.7.50 is superseded before install: its release checks
failed eleven Flutter tests. Three were a real parser bug —
Roman Urdu commands with the verb after the amount ("500 dena",
"500rs wapas", "2.5k udhaar diya") came back unknown; the
parser now accepts a trailing tail of known action words only,
and anything else trailing still reads as unknown. The rest
were test-only: a UTC wall-clock expectation, the vendor sheet
test missing its service provider, and a detail-view figure
that legitimately appears twice. The app code is otherwise the
2.7.50 code; everything in the 2.7.50 entry still applies.

## [2.7.50] — 2026-12-05

### Five-phase polish, speed and safety pass

The queued optimisation list, built in order, on top of the 2.7.49
unified day model (unchanged: Total Sale is bills plus unbilled
sales from the closing count plus goods on credit; saved-cash
payouts never change a day's sale).

**Phase 1 — Dashboard and money display.** The Drive backup badge
is now age-aware: green under a day old, amber up to three days,
red beyond that or after a failed backup, so an old backup never
shows a green tick. The sync label is compact (Live, 23m, 2h) and
never clips. Money always reads whole rupees (Rs. 12,900, no
.00) with the minus before Rs. (-Rs. 4,650). The Copy Note pill
has even contrast edge to edge. The dashboard says "bills", the
hero footer says "avg bill Rs. X", and the 7-day chart now uses
the same sale engine as the hero, so a day with unbilled closing
sales counts in the chart too.

**Phase 2 — Cash and online pools.** Pool transfers are in: Cash
to Online deposit, Online to Cash withdrawal, and Owner Draw,
on the phone and the laptop, without ever changing Total Sale.
The app follows the Pakistan business day across midnight, and
opening a closing between midnight and 3am offers yesterday's
date when yesterday has no closing yet. Refunding a bill from an
already-closed day now posts to today's ledger on the laptop and
never rewrites the counted drawer. (The phone refund writer is
still to come.) One fix inside this release: the online shortage
now compares the gross online take, matching the laptop.

**Phase 3 — Two-device stock, speed and parity.** A real stock
bug is fixed: the laptop's cloud push could overwrite a phone
sale made at the same time, so stock now moves by deltas against
a fresh cloud reading. The laptop and phone day engines are
pinned to identical fixtures, including transfers, shortage
days and refunds. The laptop database runs the production
settings with faster indexed history, and home-screen Quick
Entry links now wait for sign-in before opening.

**Phase 4 — Backups and restores.** Saving a Daily Closing now
triggers a silent Drive backup (at most once an hour, retried
when back online), and the header backup time refreshes when it
lands. Restores are guarded on both devices: a safety copy is
saved first, and a corrupt, wrong-version or empty backup is
refused with the shop data untouched.

**Phase 5 — Counter and khata refinements.** Receiving a vendor
order with a changed cost offers a one-tap weighted-average cost
update, and any item priced at or below its cost shows red.
Khata balances carry age badges (7d, 15d, 30d+) with an Overdue
filter, and the WhatsApp reminder carries the full balance
breakdown. Quick Entry understands counter shorthand (2.5k,
500rs, common Roman Urdu phrasings), and a second identical
khata or expense entry within two minutes asks before it posts.

Needs your action: deploy the updated database rules (the pool
transfers rule and the history index) from the Firebase console
before pool transfers can save from the phone.

## [2.7.49] — 2026-12-05

### Same unified day model, the bracket fix corrected

Version 2.7.48 is superseded before install: its release build
failed again on the same expense dialog line — the added bracket
closed the wrapper but left the return statement unterminated. The
semicolon is now in place. The app code is otherwise unchanged
from 2.7.48; everything in the 2.7.44–2.7.48 entries still applies.

## [2.7.48] — 2026-12-05

### Same unified day model, one missing bracket fixed

Version 2.7.47 is superseded before install: its release build
failed on a missing closing bracket in the expense dialog's new
wrapper — the tests had passed, the release build caught it. The
app code is the 2.7.47 code plus that one bracket. Everything in
the 2.7.44–2.7.47 entries below still applies.

## [2.7.47] — 2026-12-05

### Same unified day model, one test-harness fix

Version 2.7.46 is superseded before install: its Android test batch
failed one scroll test — the test fake's provider sat inside the
home route, where the bottom-sheet route cannot see it. The app
code is unchanged from 2.7.46; only the test's provider placement
moved. Everything in the 2.7.44–2.7.46 entries below still applies.

## [2.7.46] — 2026-12-05

### Same unified day model, test failures fixed, one desktop figure corrected

Version 2.7.45 is superseded before install: its Android test batch
failed — five test issues, four in the tests themselves (a wrong
expected-till-online figure, divider counts, a scroll wrapper, a
duplicated text lookup, and a missing test fake for the vendor
sheet's new guardrail read) and one real bug: the laptop's expected
online figure left online payouts out, so its till check read 0
where the phone reads −2,000 on the Dec 4 figures. The phone build
was never affected. Everything in the 2.7.44/2.7.45 entries below
still applies, with the laptop figure now matching the phone.

## [2.7.45] — 2026-12-05

### Same unified day model, three compile errors fixed

Version 2.7.44 is superseded before install: its build batch failed
to compile — a type the drawer model referenced lived in the file
that imports it, a dialog preview used the wrong border type, and a
test helper missed a parameter. No phone build of 2.7.44 was ever
published. The app code is the 2.7.44 unified day model plus those
three fixes; everything in the 2.7.44 entry below still applies.

## [2.7.44] — 2026-12-05

### One day model: the closing count now moves the dashboard cards

The dashboard, the Daily Closing card, and Daily Cash now read one
shared day model, on the phone and on the laptop. When a Daily
Closing is saved, the cards show the effective money in: recorded
bills plus the unbilled sales recovered from the closing count, plus
khata Wasool as inflow. Wasool is never new sales, and a day with no
closing still shows its recorded bills only — vendor payments and
expenses are never added on top of the bills.

Total Sale changes plainly: it is now recorded bills plus unbilled
cash and online sales from the closing count, plus goods sold on
credit. The old formula added vendor payments and expenses to the
closing sale, which inflated the hero with money that went out.
The hero and the Daily Closing headline now show the exact same
Total Sale, and the yesterday comparison uses the same formula on
both days. Dec 4 reads 20,350 under the new formula.

Cash paid out is split by where it came from: Today's Drawer, or
Saved / Previous-Day cash. Saved-cash payouts deduct from the cash
carried forward on the day they are made and never change any day's
sale. The old "Cash (Previous Day)" label now reads "Cash (Saved /
Prev. Day)" everywhere; stored records are unchanged, and khata
entries keep counting on their own day. On a day that already has a
closing saved, new payouts default to saved cash, with a note if
Today's Drawer is picked instead.

The till check compares the count against today's flows only —
never against the opening plus today, which made a false shortage.
The carried-forward balance (opening + in − out) is shown
separately, for cash and for online. The Daily Closing card shows
one Total Sale with its breakdown, and the Online and Offline cards
open the same detail sheet on tap and on long-press. "Total Udhaar
Khata" is now "Total Udhaar".

## [2.7.43] — 2026-12-04

### Khata sales with only an implicit link now count

Some khata sales were invisible to the dashboard: their ledger entry
carried no sale id and no "Khata Bill" mark, only the sale itself.
The dashboard now recognises a sale-linked entry by its entry key as
well, and by matching it to the same customer's sale on the same day
for the same amount. Each sale counts exactly once, and no entry is
skipped outright. The hero total does not change: udhaar stays an
"of which" line, never added. Manual cash loans still deduct from
the drawer exactly as before, and Daily Cash money movement is
unchanged. No stored records were rewritten. The desktop side of
this recognition is a follow-up; it is not in this release.

## [2.7.42] — 2026-12-04

### Same always-visible pill, one test fixed

Version 2.7.41 is superseded before install: its build batch failed
one dock test, and the failure was the test itself — it rejected
framework widgets that appear in normal scaffold chrome, not
anything in the dock. The app code is unchanged from 2.7.41. The
floating pill still shows all the time, with the same five icons
going to the same screens. All four build checks are green on this
version.

## [2.7.41] — 2026-12-04

### The floating pill is always there now

The tap-to-show grip under the dock is gone. The floating pill
shows all the time, with the same five icons going to the same
screens, and nothing to collapse or expand. All four build checks
are green on this version.

## [2.7.40] — 2026-12-04

### Pill dock press and tap, each on the piece that works

Version 2.7.39 fixed the taps but broke the press highlight: the
tap detector's press-down signal does not fire for a held finger
in the automated tests. This version splits the two jobs: the
highlight tracks the finger directly, and the tap runs through a
plain tap detector with the haptic fired without waiting. 2.7.39
is superseded before install, like 2.7.38 and 2.7.37. Nothing you
see changes: the same floating pill, the same five icons, the same
screens, the same collapse grip. All four build checks are green
on this version.

## [2.7.39] — 2026-12-04

### Pill dock taps can no longer stall behind the haptic tick

Version 2.7.38's tag batch still had one red test: tapping a dock
icon never fired in the automated tests. The cause was the shared
press wrapper, whose tap handler waits for the haptic tick before
it runs the tap — an await that never resolves in the test
environment, and one that could stall a real tap too. The dock no
longer uses that wrapper: one tap detector handles the press
highlight, the squash and the tap, and the haptic fires without
waiting, so nothing can hold up navigation. 2.7.38 is superseded
before install, like 2.7.37. Nothing you see changes: the same
floating pill, the same five icons, the same screens, the same
collapse grip. All four build checks are green on this version.

## [2.7.38] — 2026-12-04

### The pill dock, hardened, and its tests fixed

Version 2.7.37 reached the store with red tests: three of the new
dock tests failed in the build. The dock itself was not broken, but
a release with failing tests is not one to stand behind, so 2.7.37
is superseded before install and this version replaces it. Nothing
you see changes: the same floating pill, the same five icons, the
same screens, the same collapse grip. Underneath, the press
highlight now tracks the finger directly instead of through a
second tap detector, and the dock tests are fixed. All four build
checks are green on this version.

## [2.7.37] — 2026-12-04

### The bottom bar is a floating pill

The dashboard's bottom bar now floats as a rounded pill, with gaps
on the left, right and bottom and a soft shadow, in the same dark
graphite theme. The same five icons in the same order open the same
screens: cart to Make Bill, bolt to Quick Entry, book to Khata,
dollar to Expenses, cube to Vendors. The icons are all white now,
as in the approved mockup. Tapping an icon lights it with a lighter
pill while your finger is down; there is no selected state, because
every icon leaves the dashboard. The collapse grip still works
exactly as before: tap it and the pill slides away, tap again and
it comes back, and the label reads TAP TO COLLAPSE or TAP TO
EXPAND. Nothing else changed: no closing, khata, vendor or checkout
math moved, and the other bottom bars are untouched.

## [2.7.36] — 2026-12-04

### Same ledger math on phone and laptop, safer backups, closing warnings, no double billing

Four things from the first batch of the bigger plan, all in plain
words. First, the phone and the laptop now share one set of test
cases for the ledger math — currency rounding, khata balances,
daily closing totals, split payments, backdated entries, voided
bills, drawer corrections and empty days — so the two sides cannot
quietly drift apart. Two small differences the cases pinned down are
left as they are and written in the open: an online-paid expense
counts as online money on the phone but as cash on the laptop
(the laptop has no online bucket yet), and a timestamp with a
time-zone mark lands on different days on the two sides near
midnight. Second, backups now prove themselves before they are
trusted: the laptop checks the database before keeping or uploading
a backup, and the phone checks the exact bytes it is about to
upload, so a damaged backup is never kept or sent. Third, the Daily
Closing dialog now warns before you save — a bill sold below cost,
a discount over a fifth of the bill or the day, and a khata entry
with no customer behind it. Warnings only: nothing is blocked and
no figure is changed. Fourth, checkout cannot bill twice: the
button locks on the first tap and every checkout attempt carries
its own id, so a double tap or a retry returns the sale that was
already made instead of a second one. The laptop also records each
attempt id with its sale, so the same protection holds there. The
repo stops tracking build output and the two inventory
spreadsheets; the files stay on disk and their history is kept.

## [2.7.35] — 2026-12-04

### Credit sales now count once in Total Sale

Total Sale was counting credit sales twice. The hero added the
day's full sales (Closing) and then added the credit part of those
same sales (Udhaar) a second time: on Dec 4 that made 10,200 of
credit sales plus 2,000 of vendor payments read as 22,400, when
the true once-counted total is 12,200. Total Sale is now Closing
plus Expenses plus Vendor only, and Udhaar is shown under it as
"of which Udhaar on credit" — the same number, no longer added.
The Total Udhaar Khata card, the history rows, the Copy Summary
and the "vs yesterday" comparison all follow the same rule, so
yesterday's figure drops by its own credit sales too. Nothing
else changed: no Daily Cash, closing, khata or vendor math moved.

## [2.7.34] — 2026-12-04

### Khata entries can be dated to a previous day, and Items entries take general items

A khata entry now has a date on it: today by default, and you can
change it to any previous day, never a future one. The entry counts
on the day you pick — on that day's Daily Closing card — in both
Money and Items mode. The 30-minute edit lock still runs from when
you recorded the entry, not the date you picked, so a backdated
entry can still be corrected right after saving, and it locks after
30 minutes like any other entry. Nothing else about khata entries
changed: same amounts, same balance math, same delete rules.

Items entries can now also take general items: a free-form name,
quantity and rate typed in by hand, alongside the catalog picker.
A general item adds to the entry total exactly like a catalog
item, and the line is kept on the sale as name, quantity and rate.
It creates no catalog record, touches no stock, and never appears
in the catalog picker. Catalog lines keep their stock cap.

## [2.7.33] — 2026-12-04

### The whole screen scrolls, and the Daily Closing card explains itself

The whole Vendors and Khata screens now scroll as one. The totals
card, the search box and the filter chips scroll away above the
list instead of staying pinned while only the rows moved — on all
four vendor tabs (Purchase Orders, Vendors Directory, Payment
Ledger, Order Entries) and on the khata list, where the search
box no longer stays pinned either. Only the AppBar and the tabs
stay put. No figures or labels changed. (This was meant for
v2.7.32 but reached the phones only here: the v2.7.32 release
held the dashboard gestures and dividers only.)

Every block of the Daily Closing card now says what it means in
one short line. Opening cash and opening online say the money was
carried in from before. The cash and online columns say what
counts as money in and money out. Expected says it is opening
plus money in minus money out. When the counted drawer differs
from expected, a line says by how much, in words — it never
guesses why. The drawer row shows its own arithmetic: counted
minus cash bills and wasool, plus cash paid out. A negative
expected online is red and says online spent more than came in.
The tap Online / Offline sheets use the same plain lines. Same
figures, same labels, nothing renamed, nothing recomputed.

## [2.7.32] — 2026-12-04

### Dashboard gestures and a clearer Daily Closing card

Long-press the Total Sale number and its history opens: the last
30 days with sales, recent first, each day with its Total Sale and
the same Closing + Udhaar + Expenses + Vendor breakdown the hero
shows. The closing records themselves are one tap away from the
history screen. The long-press used to copy the closing summary;
that still lives on the Daily Closing card's Copy Note button.

Tap Total Online or Total Offline and a sheet shows that side's
money for today: opening, money in, money out, and the expected
total — from the same Daily Cash figures as the Daily Closing
card, so the two can never disagree. A negative expected total is
shown as it is, in red, and is never hidden or turned to zero.
Long-press on either card still opens the transactions ledger.

The Daily Closing card is easier to scan: dividers now separate
the header and buttons, the latest-closing summary, the cash
breakdown, the online breakdown, and the expected and counted
rows. Same figures, same labels, nothing renamed, nothing
recomputed.

## [2.7.31] — 2026-12-04

### Online opening now uses your closing numbers

The opening online figure now uses the closing numbers you type.
Each earlier day in the month gives its online take minus what went
out online that day, and the days are added up. A day's take is the
larger of the online figure you typed in that day's closing and the
online money the app counted from the day's sales and wasool — so
when the events miss some of your online take, your typed number
carries the day, and when the app counted more, the counted number
wins. Online vendor payments, expenses and udhaar given online are
always subtracted. This replaces the v2.7.29 events-only sum, which
gave Dec 3 an opening online of Rs. -2,520 because the events did
not match the typed takes of Rs. 700 (Dec 1) and Rs. 2,070 (Dec 2).
With no online outflows on those two days, Dec 3 now opens at
Rs. 2,770. The cash chain, the counted-closing anchor and the Cash
(Previous Day) rule are untouched.

## [2.7.30] — 2026-12-04

### Dashboard in plain words, vendor scroll fixed, weekly chart explained

The dashboard now says what it means. The big number is Total Sale:
the closing sale you add (online + offline) plus udhaar from today's
sales, plus today's expenses, plus today's vendor payments — and the
four parts are written under the number so it can be checked at a
glance. The four cards are Total Online (online money in), Total
Offline (cash money in), Total Udhaar Khata (goods given on credit
today), and Total Expenses (spent today). Same grid, same theme,
same layout — only the numbers changed. The old Revenue, Orders,
average order and top method cards are gone, and double-tapping the
big number no longer switches it to something else. Under the weekly
chart there is now one plain line saying what the last 7 days sold
compared with the 7 days before. The copy summary uses the same new
labels and numbers as the cards.

Vendor payment screens: dragging now always puts the keyboard away
first on the purchase-order sheet and on the add-payment, edit-payment
and add-bill dialogs, so the Save button can always be reached by
scrolling. The sheet itself, the dialogs and the payment ledger tab
were audited: each already scrolled as one list, and that is now
locked in with tests that open the real screens and scroll them.

The online opening fix from 2.7.29 is in this version unchanged:
opening online sums every earlier day's computed online nets, and a
closing record holds only its own day. The cash chain, the counted
drawer and the Cash (Previous Day) rule are unchanged. A known
separate issue is not fixed here: a payment method spelled with a
space, like "Jazz Cash", matches neither the cash nor the online
bucket and is left out of both.

## [2.7.29] — 2026-12-03

### Online opening now sums every earlier day — a closing record holds only its own day

Correction to version 2.7.25's design: the online opening was taken
from the latest Daily Closing record, so earlier days' online money
was dropped. That was wrong. Each closing entry holds only that
day's amounts — the day's own online take, never a running balance —
so the app must sum and subtract. Opening online is now the sum of
the computed online nets (online money in minus online money out)
of all earlier days in the same month, from the 1st. December 1
opens at 0. A closing record's online split is now display-only for
that day's own card row; editing it never changes any opening.
Nothing stored in the records was rewritten. The cash chain is
unchanged in this update: the counted-closing drawer anchor and the
Cash (Previous Day) rule from 2.7.28 work exactly as before.

## [2.7.28] — 2026-12-03

### "Cash (Tomorrow)" is now "Cash (Previous Day)" — it counts on the previous day

Correction to the last two updates: versions 2.7.26 and 2.7.27 changed
"Cash (Tomorrow)" to count on the day the payment was entered. That was
the wrong reading. "Tomorrow" here means the day that went away — the
previous day. A vendor payment marked with this method counts on the day
before the day it was entered: entered on the 3rd, it counts on the 2nd.
The choice is renamed to "Cash (Previous Day)" everywhere — phone and
laptop, pickers, lists, and statements — and payments already saved as
"Cash (Tomorrow)" now count and show as previous-day payments without
anything being re-entered. Nothing stored in the records was rewritten.
Because past payments move to their previous days, earlier days'
expected and opening figures change accordingly. That is the intended
effect.

## [2.7.27] — 2026-12-03

### Laptop Daily Cash now matches the phone on Cash (Tomorrow)

Version 2.7.26 changed the phone so a vendor payment marked
"Cash (Tomorrow)" counts on the day it was paid, but the laptop was
missed and still moved such payments to the next day, so the phone
and the laptop disagreed on the same payment. The laptop now uses
the same rule: "Cash (Tomorrow)" counts on its own day, exactly like
plain Cash, in the laptop Daily Cash and its opening chain. The
"Cash (Tomorrow)" choice itself is unchanged. Because past
"Cash (Tomorrow)" payments move to the days they were paid on, the
laptop's earlier days' expected and opening figures change
accordingly. That is the intended effect. Install the new laptop
build for the figures to match the phone.

## [2.7.26] — 2026-12-03

### Cash (Tomorrow) payments now count on the day they were paid

A vendor payment marked "Cash (Tomorrow)" used to count against the
next day's Daily Cash instead of the day it was paid, so a payment
made today showed up on tomorrow's card. That was wrong: the payment
belongs to the day it was paid. From this update, "Cash (Tomorrow)"
counts on its own day, exactly like plain Cash, everywhere — the
Daily Closing card, the Daily Cash screen, and the opening chain.
The "Cash (Tomorrow)" choice itself is unchanged and still shown.
Because past "Cash (Tomorrow)" payments move to the days they were
paid on, earlier days' expected and opening figures change
accordingly. That is the intended effect.

## [2.7.25] — 2026-12-03

### Online section on the Daily Closing card

The Daily Closing card tracked cash in and out but showed the online
side as one opening figure only, so paying someone online changed
nothing visible: the online balance never went down. The card now has
an ONLINE IN / ONLINE OUT / EXPECTED ONLINE section mirroring the
cash block. Online sales and khata money received online add to it;
vendor payments, expenses, and khata money given online take from it.
Expected online is the opening online figure plus in minus out, and
the opening carries forward day to day from the closing record's
online amount plus the online ins and outs since, in the same month.
There is no counted-online figure: online money is not physically
counted. The cash side is unchanged, including the rule that an
empty payment method counts as cash.

### Expenses can now be marked cash or online

An expense had no payment method saved, so every expense reduced the
drawer cash — even one paid online. The expense form now has a "Paid
via" choice (Cash, Bank Transfer, JazzCash, EasyPaisa, Card, Cheque).
An expense paid online reduces the online balance instead of the
drawer. Expenses recorded before this update have no method saved and
keep counting as cash, exactly as before.

## [2.7.24] — 2026-12-03

### Same person no longer shows twice in Customer Khata

The Customer Khata list showed some people twice: once under their
real name and once as a nameless "Customer" card with the same
balance. Both cards were the same person — a stray record under the
quick-khata key alongside the real quick ledger — and the headline
total counted the balance twice. The list now shows one card per
person, named from the ledger, and the total counts each person once.
No records were deleted: the stray rows are simply hidden, and
removing them is a separate decision. Search, sort order, promotion
to a full customer, and both delete flows work as before.

### A stalled vendor Undo now reports instead of hanging silently

Undo on an old vendor bill or payment could stall forever with no
message — the confirm box closed, the row stayed, and nothing said
why. The delete now stops waiting after a generous bounded wait and
says the server couldn't be reached, so the connection can be
checked and the delete retried. Nothing about a successful delete
changes, and the write itself is never cancelled or retried by the
timeout — only the wait ends.

## [2.7.23] — 2026-12-03

### Old vendor payment edits now find the record on duplicate PO copies

Editing the old 17,525 payment on PO #18 still failed on 2.7.22, and the
new diagnostic error proved why: the lookup returned a node holding zero
payments — an empty duplicate copy of the order — while the row lived on
a sibling node. Duplicate order copies exist in this data (the desktop
pushes keyed by its own ids; mobile merges leave key and id out of line),
so key addressing alone can't be trusted. When the node the lookup
returns doesn't hold the record, the app now scans the whole orders
collection for the node whose payments or bills contain that exact
record id, on the same vendor, and operates on that node — for edits
and deletes of payments and bills alike. The scan matches the record id
exactly, never amount or date; if several copies hold it, the one whose
key or id matches wins, and anything still ambiguous is refused with
the diagnostic error instead of touching the wrong node. Nothing else
changes: totals, Daily Cash, the password gate, Quick Entry, and bulk
import are untouched.

## [2.7.22] — 2026-12-03

### Old vendor payment edits now find their record

Editing an old vendor payment (or deleting an old payment or bill) could
still fail with "record not found" even though the row was on screen. The
cause was in how the app located the purchase order in the cloud: when
the direct lookup missed, the fallback could pick a different order —
list position was trusted before the order's own id, and the replacement
address was built from the id field instead of the order's key. The
lookup now verifies identity: key match first, then id-field match, and
the address always uses the matched entry's key, never a guessed one.
List positions only count when the row there carries no conflicting id.
If a record still can't be found, the error now says what was looked for
and how many records the order actually holds, so the cause is visible
from the message itself. Nothing else changes: totals, Daily Cash, the
password gate, Quick Entry, and bulk import are untouched.

## [2.7.21] — 2026-12-03

### Command row removed from the vendor sheet

The "Type a command…" row is gone from the vendor PO details sheet: the
command bar lives only behind the lightning (Quick Entry) button in the
dashboard dock, as before. Everything the command bar does — vendor
payments and bills, duplicate warnings, Gemini fallback — is unchanged
there. The vendor sheet keeps its whole-sheet scrolling, bulk import,
and all existing actions.

## [2.7.20] — 2026-12-03

### Full AI command bar: vendor payments, vendor bills, duplicate warnings

Quick Entry (⚡) now understands vendor payments and vendor bills, not
just khata, orders, and expenses. Type "falak naz pay 3000 cash",
"paid coca cola 3000 cash tomorrow", or "coca cola bill 8520" and the
live preview shows exactly what will be written, with the payment
method and the book date editable before confirming. Method words
(Cash, Cash Tomorrow, Bank Transfer, JazzCash, EasyPaisa, Cheque) work
before or after the amount, and "yesterday" or an explicit DD-MM-YYYY
/ YYYY-MM-DD date books the entry on that day (past dates stamp at
noon local, the same rule the dialogs use; future dates are refused).
"Bill" is disambiguated by name: a name matching a vendor becomes a
vendor bill on that vendor's open PO, anything else stays a shop
expense, as before. The rule parser runs first (offline, free,
private); Gemini remains the fallback only for phrasing the rules
miss, and now covers the new actions too. Nothing ever writes without
the confirm screen.

A "Type a command…" row inside the vendor PO details sheet does the
same for the OPEN PO only — the vendor is fixed, so "pay 3000 cash"
and "bill 8520" need no name. Writes go through the exact Pay / Add
Bill service methods, so transaction protection, recomputed totals,
and backdate rules are identical to the dialogs. Create-only.

Duplicate logic: before confirming, the app checks the typed entry
against what is already recorded — same day, same amount, same method
for vendor payments; same day and amount for bills; same day, amount,
and direction for khata; same day, amount, and label for expenses. A
match shows a "Possible duplicate" warning naming the existing entry,
and Confirm stays gated until "Add anyway" is ticked. A warning never
auto-rejects or silently skips anything.

### Vendor sheet scrolls like the expenses sheets

The PO details sheet previously kept its header, totals, and action
bar fixed while only the entries list scrolled, which could squeeze
or strand content on short screens and trap the command row behind
the keyboard. The whole sheet now scrolls as one view with
keyboard-aware bottom padding, matching the expenses add-sheet
pattern. No redesign; all content is reachable by scrolling.

## [2.7.19] — 2026-12-02

### Bulk import of vendor bills & payments (phone)

A "Bulk import bills & payments" action in the vendor PO details sheet,
next to "+ Add Bill", pastes many backdated bills and payments at once
into the OPEN PO only — the vendor is fixed by the PO, so pasted rows
never match a vendor by name. One row per line, comma-separated:
`date, kind, amount, method, note`. Dates as YYYY-MM-DD or DD-MM-YYYY,
never in the future; kind is `bill` or `payment`; method is required
for payments and must be one of the six Pay-dialog values; notes
cannot contain commas.

Preview is mandatory before any write: each row shows its date, kind,
amount, method, and note, with row-level error messages, a "possible
duplicate" flag when a row exactly matches an existing entry or
payment of the PO, per-row include toggles (error rows cannot be
included), totals, and the PO's due after import. The Import button
stays disabled while any included row has an error, and editing the
pasted text invalidates the preview until Preview is tapped again.
On confirm, rows write sequentially through the exact Add Bill / Pay
write paths, so transaction protection, PO-total recomputation, and
backdate stamping are identical to manual entry. If a row fails, the
import stops at once, reports exactly which rows wrote and which did
not, and already-written rows are excluded from any retry. The dialog
cannot be swiped away mid-import. Create-only: it never edits or
deletes existing rows, and there is no file, PDF, or desktop version.

Phone only; no desktop, schema, or Firebase changes.

### Id-less vendor payments & entries are editable again

Old vendor payments and order entries stored without an `id` field
could not be edited or deleted: the sheet identifies such a row by
its list index, but the service looked records up by id only, so every
attempt failed with "record not found" and nothing was written. The
lookup now resolves an id-less row by its index — exact id match
first, positional fallback only when the row at that index has no
`id` — in both the pre-read and the transaction check of the
update/delete payment and delete order-entry paths. No data
migration, no UI change; genuinely missing records still report
"not found". This completes the v2.7.15 admin-password gate for
old records.

## [2.7.18] — 2026-12-02

### Dashboard header: title left, status cluster right (Option J)

The dashboard header is now one row using the full top bar, as picked
from the rendered mockups (Option J, superseding v2.7.17's centred
slide). The left edge holds the SS logo, "SS MART", and the chevron;
the right edge holds a status cluster — glowing Online dot, "Synced
HH:mm", and the Drive backup item — separated by hairline dividers.
The title no longer slides and there is no Online row under it. The
status pill below the header is gone: its content moved up into the
cluster, and tapping the cluster opens the same "Sync & backup" bottom
sheet with the same full detail and "Open Drive backup" button.

Tapping the title swaps the cluster out for the five action icons
(same order, destinations, Items to Bring badge, and profile menu as
before) with the same staggered fade/slide-in; tapping again restores
the cluster. The cluster fades with a small rightward drift on the
first half of the same animation, and the layout widths never change
with the animation, so the title is never squeezed — the trailing
slot stays 200px and the gap stays positive down to a 360px bar.

Phone only; no desktop, schema, or Firebase changes.

## [2.7.17] — 2026-12-02

### Dashboard header: SS MART title centred, slides to the edge (Option D)

The dashboard header title block (SS logo, "SS MART", Online status,
chevron) now sits centred in the header while collapsed, as picked from
the rendered mockups. Tapping it slides the whole block to the left edge
while the five action icons slide in on the right; tapping again slides
it back to dead centre. The expanded state is unchanged — same icon
order, destinations, Items to Bring badge, profile menu, and haptics —
and the "TAP SS MART" hint is gone (no room beside a centred title; the
title itself is the button).

The slide runs on the first half of the same animation that reveals the
icons, so title and icons travel together in both directions and the
toggle-back cannot strand the title mid-flight. Phone only; no desktop,
schema, or Firebase changes.

## [2.7.16] — 2026-12-02

### Daily Closing card: Opening online row

The Daily Closing card now shows an "Opening online" row directly
under "Opening cash", so the online money carried into the day is
visible instead of only the drawer cash. The figure is the
onlineAmount of the same Daily Closing record that anchors Opening
cash (for Dec 2: Dec 1's record, Rs. 700), plus the online-split
sales of the days after the anchor and before today, in the same
month — the same walk as the cash chain, using the same
Cash/Online-row split computation (including the JazzCash
double-bucket behavior, so rows and Copy Note keep agreeing). With
no anchoring closing record the row shows Rs. 0.

Display only: Opening online is never added into Expected, Counted,
cash in/out, or the Cash/Online day-split rows, and Copy Note is
unchanged. Phone only; no desktop, schema, or Firebase changes.

## [2.7.15] — 2026-12-02

### Vendor records older than 30 minutes: admin-password gate instead of a lock

Vendor payments and purchase orders older than 30 minutes can now be
edited and deleted on the phone exactly like young records, except
every such action first asks for the admin password. Within 30
minutes nothing changes and no password is asked. The password is set
once in Settings → Security → Admin password (minimum 4 characters);
only a salted SHA-256 hash is stored in the phone's secure storage —
never the password itself, never in Firebase, never in logs. Changing
it needs the current password; forgetting it can be reset only by
re-signing in with the owner's Google account in the app. A wrong
password refuses the action and writes nothing.

Every password-gated edit appends a `[CORRECTED …]` audit note to the
record (old amount → new amount, timestamp); every password-gated
delete asks for confirmation naming the record and amount, in
addition to the password. Totals are always recomputed inside the
existing purchase-order transaction — never typed. No records are
deleted by the edit path, no bulk actions, no new Firebase fields.
The 30-minute locks on khata entries are unchanged (reported, not
gated — a follow-up decision); the desktop keeps its own locks.

Backdated adds: the Pay sheet, the Add Bill dialog, and the Create PO
dialog now have an entry-date picker (default today). A picked past
date stamps the new payment/bill rows with that book date at noon
local time; row ids stay now-based so backdated rows can never
collide. Edits keep every existing row's original timestamp. Quick
Entry is unchanged and still cannot backdate.

## [2.7.14] — 2026-12-02

### Daily Closing card rows show the closing entry's split

The "Cash (offline)" and "Online / Bank / Card" rows now show the
day's Daily Closing entry split (cash in drawer / online) when the
card's day has a closing entry whose parts sum to more than zero —
the same record the Counted figure is built from, so the two can
never disagree. When no closing entry exists, or its split is 0/0,
the rows fall back to the day's bills split exactly as in v2.7.13.
Worked example: Dec 1's closing entry (total Rs. 14,300 = cash Rs.
13,600 + online Rs. 700) now shows Cash Rs. 13,600 / Online Rs. 700
instead of 0/0. Correction to the v2.7.13 note: the counted chain
anchors at the closing record's cash part (drawer cash), so Dec 2
opens at Rs. 13,600, not the Rs. 14,300 total — the Rs. 700 online
money is not drawer cash. The Copy Note keeps the bills split, so
rows and note may differ on a day with a closing entry; that is
intended. No changes to Expected, Counted, the difference chip, the
drawer-cash row, Net Daily Sales, or the counted-chain rule. Phone
only: the desktop has no Daily Closing card with these rows.

## [2.7.13] — 2026-12-02

### Recorded closing cash chains to tomorrow's opening

The cash counted when the mart closes IS the closing cash, on both the
phone and the laptop. Tomorrow now opens with the recorded (counted)
closing of the latest earlier day in the same month that has one, plus
the net cash of the days after it; when no earlier day in the month
was counted, the opening is the computed chain as before (net cash of
every earlier day in the month). Worked example: Dec 1 counted Rs.
14,300 (computed closing was Rs. −595) → Dec 2 opens at Rs. 14,300.
The monthly reset is unchanged: the 1st still opens at Rs. 0 whatever
the prior month-end count was, and the prior month stays as a summary.
No display meanings changed: Expected, Counted, the difference chip,
and the "Total sale (incl. drawer cash)" row keep their existing
formulas — only the chain source changed. A vendor payment today
still reduces tomorrow's opening through the net unless today's count,
taken after the payment, supersedes it. No writes, no new fields, no
database or rules changes.

### Payment split rows on the Daily Closing card

The card now shows "Cash (offline)" and "Online / Bank / Card" rows
directly below "Total sale (incl. drawer cash)", using the same
payment-method buckets as the Copy Note (one shared predicate set).
The split is for the same day the card's NET DAILY SALES hero shows:
the latest closing day's buckets when a closing exists, else today's.
No khata row: khata stays inside Net Daily Sales only, as before.

## [2.7.12] — 2026-12-01

### "Stream has already been listened to" crash fixed (Khata Entry dialog)

Toggling the Khata Entry dialog between Money and Items crashed the
sheet with "Bad state: Stream has already been listened to" on the
second entry into Items mode. Root cause: the catalog stream was
created once when the dialog opened, but its `StreamBuilder` only
mounts in Items mode — switching back to Money unmounted it, and the
next switch re-listened to the same single-subscription stream
instance, which Dart forbids. Entering Items mode now swaps in a fresh
stream instance every time (replaying the catalog from the shared
collection, no subscription leak: the abandoned instance was already
cancelled on unmount). Switching Money ↔ Items repeatedly no longer
throws. Same fix applied at the source for the Daily Cash streams
(`getDailyCashStream`, `getLatestDailyCashStream`,
`getMonthCashStream`): their controllers are now broadcast with a
re-listenable start-once lifecycle, so the Previous Month card — whose
`StreamBuilder` mounts and unmounts as the selected day moves in and
out of the current month — re-attaches cleanly instead of throwing.
No figures, math, or ledger behavior changed.

### Daily Cash screen hardened against null records

Opening Daily Cash could show the full-page "Null check operator used
on a null value" error. Every nullable read on the screen's build path
now goes through a null-checked local (no `!` operators left in the
screen), and the three cash streams degrade instead of dying: if the
shared computation throws on a malformed record, Daily Cash renders an
empty day, and the dashboard / Previous Month cards hide, with the
error logged for diagnosis — the next data change retries. All Daily
Cash figures are identical for well-formed data; no math, monthly
reset, or ledger behavior changed.

### Items mode: Subtotal row

Items mode now shows an explicit Subtotal row above the Total row
(sum of picked lines at catalog price × qty, updating live as items
and quantities change). Display-only: in v1 Subtotal equals Total
(no discount/tax), and the sale total computation is unchanged.

### Dashboard Daily Closing card: total sale including drawer cash

Below Net Daily Sales, the card now shows "Total sale (incl. drawer
cash)" whenever a counted closing exists for the day. The counted pile
is today's cash only, and it already holds recorded cash-bill cash and
Wasool, so those are deducted first (no double-count); payouts are
added back (they left the pile but were part of today's cash in), and
Wasool is subtracted (old-debt cash, not a sale). Unrecorded cash is
clamped at zero for display. Display only: no change to Expected /
counted / difference math, khata balances, sales writes, or any other
screen. Hidden entirely when no counted closing exists.

## [2.7.11] — 2026-12-01

### Khata Entry dialog toggle labels fixed (layout only)

The Give Loan / Cash Received toggle buttons in the Khata Entry dialog
clipped their labels mid-word ("Give Loan (Udh…", "Cash Received
(W…") at phone widths. Root cause: `ChoiceChip`'s internal checkmark +
padding overflow the half-width slot. The toggles are now built from
standard layout widgets with the label in an `Expanded` + `FittedBox`,
so the full wording — "Give Loan (Udhaar)" and "Cash Received
(Wasool)" — always shows, shrinking slightly instead of clipping. Same
look (pill, red/green fill + checkmark when selected), same default
Give Loan selection, same Confirm button and Wasool behavior. No
behavior, data, or money-logic changes.

### Items mode in the Khata Entry dialog

Give goods on credit without making a bill: switch the Khata Entry
dialog to Items, pick catalog items with quantities (capped at stock,
same rule as checkout), and confirm. It records a real Khata sale
through the same sale path checkout uses — stock decrements, the
ledger entry carries the 'Khata Bill' marker so no drawer cash moves,
and the sale counts in the day's sale total and bill count. Catalog
price only: no discount, no price editing, no receipt in v1. Works
for regular customers and quick-khata ledgers alike (same dialog,
same ledger key).

## [2.7.10] — 2026-12-01

### Quick khata (name-only ledgers, no customer record)

Khata for misc / minor people without adding them as customers: type
just a name and the debt is tracked under that name alone. Quick
ledgers live under `customer_khata/quick_<hash-of-name>` in the same
ledger tree (no new nodes, no customer record, no phone, so phone
matching can never merge them); retyping the same name (any case or
spacing) lands on the same ledger. In the Khata screen they appear
with a "Quick" tag, searchable, with statement, entry edit/delete and
the same tombstone rules; in checkout, "Quick khata — name only" in
the customer picker satisfies the Khata gate. "Make full customer"
promotes a quick ledger in one atomic multi-path update: history is
copied under a fresh numeric customer key, the quick node is removed,
tombstones are written for the old keys — no history rewritten in
place, no customer record under the quick key (the desktop would
duplicate it). Writers never create a `customers/<quickKey>` row for
an unpromoted ledger. Daily Cash and dashboard totals are unchanged
computations: quick-khata sales count in the day's sale total, manual
quick Udhaar/Wasool move drawer cash like normal khata, sale-linked
quick credit moves no cash. Desktop does not display quick ledgers in
this release (its SQLite khata tables are integer-keyed and its Daily
Cash reads SQLite); cloud quick ledgers are untouched by desktop sync
cycles and remain fully visible on the phone.

## [2.7.9] — 2026-12-01

### Dashboard header toggle-back fix + bottom dock restyle (animation + layout only)

Fixes the v2.7.8 header corruption seen on device: the second tap on
SS MART could leave the title vanished with two icons stranded at the
left edge, and the flipped chevron hid behind the first icon. Root
cause: the header actions row changed width with the animation (icons
collapsed to zero width, the hint kept full width), so mid-reverse it
measured ~242px and the toolbar squeezed the title slot to ~0. The
actions area is now a fixed 200px with the hint and icons overlaid, so
the title's width is identical at every animation value in both
directions; the chevron keeps its own space and the icons' slide is
clipped to the actions area. Toggle is symmetric and safe under rapid
double-taps. No behavior, data, or money-logic changes; every icon
keeps its exact current destination.

- **Bottom dock:** the "Make Bill / POS" pill is gone — icons only.
  Billing is a white cart icon, Quick Entry stays gold, Expenses is
  green, Khata is soft red, Vendors is muted platinum (all from the
  existing GraphiteTheme palette). Grip strip, slide-up animation,
  and tap-to-collapse unchanged.

## [2.7.8] — 2026-12-01

### Dashboard header & dock slide out (Option A — animation + layout only)

The dashboard header icons and the bottom action dock are hidden by
default and slide out on tap, per the approved Option A mockup. No
behavior, data, or money-logic changes; every icon keeps its exact
current destination.

- **Header:** only the SS logo, "SS MART", the green Online dot, and a
  small chevron show by default. Tapping the title slides the five
  action icons (Mobile POS billing, Daily Closing Sales, Items to
  Bring with its pending badge, Items Catalog, profile menu) out from
  behind the title, left to right, 60 ms stagger, 250 ms ease-out;
  tapping again hides them in reverse and the chevron flips. Hidden
  icons collapse to zero width and ignore taps. A "TAP SS MART" hint
  shows at the right while collapsed. The Online dot is green now
  (green = good); icon buttons use aligned 40px containers with even
  spacing.
- **Bottom dock:** a slim 38px grip strip (grip bar, chevron,
  "TAP TO EXPAND") is all that shows by default. Tapping it slides the
  full dock — Make Bill / POS pill, Quick Entry, Khata, Expenses,
  Vendors — up out of the strip (250 ms ease-out); the strip stays
  visible under the expanded dock ("TAP TO COLLAPSE") so collapsing
  stays discoverable. The dock ignores taps while collapsed, and it
  expands inside the bar area, so page content above it never shifts.
  Dock gaps are evened to 10px; the Make Bill / POS pill stays on one
  line.
- **State is local to the dashboard:** collapsed again on every fresh
  dashboard build, no persistence, no auto-collapse on outside taps.

## [2.7.7] — 2026-12-01

### Profile menu cleaned up (menu only)

The dashboard avatar menu listed entries that all already live in
the Settings hub, so the menu now shows only the profile header,
Settings, and Sign Out. No behavior, data, or money-logic changes;
no screens or routes were touched.

- **Removed from the menu:** License Manager, Quick Entry,
  AI Settings (Gemini key), USB Printer (OTG), Export Full Data
  (Backup), and Cloud Backup (Google Drive) — every one of these
  is reachable from inside Settings (License Manager, AI Settings,
  USB Printer, and Cloud Backup as Settings rows; Export Full Data
  as the Settings data-export row running the same export). The
  six imports that only served the removed menu entries are gone.
- **Kept:** the profile header (name + email), Settings, and
  Sign Out, with the same styling. Quick Entry stays one tap away
  on the bottom action bar's lightning button.

## [2.7.6] — 2026-12-01

### Daily Closing Sales history refined (layout only)

Visual/layout refinement of the Daily Closing Sales screen to the
dashboard's card system. No behavior, data, or money-logic changes;
no new features or totals.

- **History rows rebuilt.** The old `ListTile` squeezed the title
  column between a fixed leading and trailing, so the date +
  "Daily Closing" badge Row overflowed onto the amount and the
  one-line Cash subtitle ellipsized mid-number ("Cash: Rs. ...").
  Rows are now a two-row card on the shared `cardDecoration`:
  date and amount own the first row (amount scales down, date
  ellipsizes cleanly); the Cash / Online breakdown owns the second
  row at two lines, so full figures stay visible. The redundant
  per-row badge is dropped. Tap-to-select, View / Edit, and the
  delete confirm flow are unchanged.
- **Filter chips fit.** "All History" was clipped at the right
  edge by the fixed title + chips Row. The section now uses the
  shared section header with the chips in a horizontally
  scrollable row, so every chip is fully visible and tappable
  at 360pt.
- **Whole screen, same system.** Graphite screen base, card
  system, pill chips, and section spacing (16px) as the
  dashboard; graphite search field and empty state; the selected
  date summary card drops the glow card for the shared card
  decoration. Header actions, filters, search, and the
  summary card's Edit/Add/Delete/Copy actions are unchanged.

Also folds in the behavior-neutral commits already on main
(CI-only node:sqlite test switch, sales-filter typing, and the
v2.7.5 size correction) — no app behavior change.

## [2.7.5] — 2026-12-01

### Whole-app sweep: faster laptop, missing essentials filled in

Whole-app audit (phone + laptop, every main flow) for missing
essentials and laptop speed. No money/sync semantics changed, no
data deleted or migrated, no licensing changes.

**Laptop speed**

- **Sales Records now pages server-side.** The view loaded the
  whole sales history (headers + items + payments) on every open;
  it now loads 50 rows per page with SQL search/status filters and
  SQL aggregates for the header stats. At 20k sales the page query
  runs in ~3 ms and the count in ~40 ms (measured on a scratch
  database), versus ~160 ms of SQL plus ~500 ms of JS/JSON plus a
  full-history DOM render before.
- **Analytics rewritten to ranged SQL.** Financials and trends now
  run as single range queries over the timestamp index (EXPLAIN
  confirms `SEARCH ... USING INDEX idx_sales_timestamp`) instead
  of loading all sales and filtering in JS. Bucketing is now
  timestamp-prefix days, exactly like Daily Cash (a desktop-stamped
  sale counts on its stamped date, not also on the next PKT day).
- **Daily Cash loads a month window.** The view fetched all history
  and rebuilt the event list twice per render; it now fetches the
  previous month through the end of the selected month and builds
  the event list once.
- **New indexes** (created idempotently at startup, no data
  touched): `sale_items(sale_id)` and `payments(sale_id)` — the
  records search needs the first; without it the search query took
  32 s at 20k sales in measurement. Plus the fresh-install schema
  fixes from the audit: the opening schema block no longer aborts
  on a fresh database (indexes on not-yet-migrated columns moved
  after the migrations), and `sale_items.returned_qty` is created
  by a probe migration. New `tests/dbInit.test.ts` replays the
  schema in order and asserts idempotence.
- **Startup:** the device fingerprint (registry/ioreg child
  process) and the scrypt cache keys are computed once per process
  instead of on every licensing/cache call; the daily backup
  scheduler starts after the window shows; per-scan console logging
  removed.
- **Lists capped:** customer and expense tables render 50 rows
  with Show more; barcode-queue membership is a Set lookup; the
  bulk editor memoizes its filter and category list; header sync
  labels are memoized.
- **Delta-only download evaluated and NOT built.** The
  incremental-sync idea (authorized 2026-10-24) was costed: it
  needs tombstones for every collection, the sales-`ts` backfill
  gate confirmed, a persisted-cursor design, and new simulation
  tests. Reported as a plan, not shipped.

**Missing essentials — phone**

- **Khata ledger fix (P0).** The khata details sheet streamed the
  ledger under the legacy numeric `customer.id`; desktop-created
  customers use push keys, so their ledger showed empty while
  writes landed elsewhere. It now streams under `dbKey`, and all
  khata-balance computations go through one shared helper that
  excludes tombstoned entries.
- **Checkout guards.** Underpayment is refused (with the exact
  shortfall); split tender stays single-method (plumbing for true
  splits does not exist — reported, not faked). Quantity cannot be
  raised above stock on hand, at add time and from the cart sheet.
  Discount and quantity are validated (no negative discount, no
  zero quantity). Customer picker is searchable.
- **Khata entries** now carry a payment-method picker (default
  Cash; non-cash flows through Daily Cash correctly), and the
  balance shown after saving is recalculated from the ledger
  instead of trusting the write.
- **Vendor payments:** overpayment shows a warning (warning only,
  no cap). The PO sheet can edit a payment inside the 30-minute
  window via the existing `updateVendorPayment` (now wired to UI).
  PO edit uses the correct node key.
- **Expenses:** save failures are caught and shown; expenses carry
  their database node key so delete/update hit the right row.
- **Daily Cash:** a stalled stream no longer hangs on "Counting
  the drawer…" forever — 20 s timeout with retry. Dashboard
  revenue splits by actual payment legs instead of attributing a
  split sale's whole total to one method.
- **Corrections** (Daily Cash adjustments) are now listable from
  the Daily Cash screen. Manual closing validates the cash/online
  split. Customer form warns on placeholder phones and duplicate
  name+phone. WhatsApp statements ask for confirmation, never send
  to a placeholder number, and use the recalculated balance.
- **Catalog** validates price > 0 and stock ≥ 0. Print relay now
  polls the real outcome (desktop deletes the request on success,
  writes FAILED on failure) instead of reporting success on send.
  Statement PDFs carry the opening balance. Forgot-password entry
  added to the login screen.

**Missing essentials — laptop**

- **Print preview fix.** The tender screen's Print Bill button
  printed the *predicted* next sale number on paper before the
  sale was saved. It is now a Print Preview with no sale number
  (WALK-IN), and a failed preview shows its error. The numbered
  receipt still prints only after the sale is saved — and if that
  print fails, the cashier is now told (sale stays saved, reprint
  path named).
- **Reprint uses real data.** Reprinting a sale now uses its
  recorded split payments and change instead of fabricating one
  full-total payment.
- **Hold/resume guard.** Resuming a held order no longer silently
  discards the current cart (refused while the cart has items),
  and F2 does nothing while the tender modal is open.
- **Manual closing validation:** total + splits must agree to the
  paisa when both are entered.
- **Custom discount amount** input beside the presets (clamped by
  the existing rule: 0 … subtotal).
- **Validation + warnings:** customer/vendor names required;
  duplicate name+phone and all-zero phones refused; vendor payment
  over the remaining due shows a live warning; analytics load
  failure shows a retry instead of a permanent spinner.
- **Sync now button** in the header: one on-demand full pass,
  reporting honestly when sync is not running.
- **Drive "Back up now"** takes a fresh snapshot first instead of
  uploading a hours-old daily file.

**Held (decision items, not implemented):** `countedDifference`
unification (incl. the previous-month short/over label inversion);
sale-delete reversal; clear-all-khata tombstones; `saveCustomer`
cloud-first rewrite; PO totals-rewrite design; customer-delete
debt handling; restore atomicity; sale edit; licensing recheck;
expense date/method fields; khata-delete age limits; vendor
overpayment cap; desktop Daily Cash writes; delete-vendor
orphans; delete-product history; one-PO-per-vendor merge;
deletes-resurrect tombstones; product-ingest stock guard;
startup destructive DELETE blocks; custom-items catalog
pollution; Settings view; users/shifts UI; PIN gaps;
integer-paisa migration; delta-only download (see above).

## [2.7.4] — 2026-11-30

### Daily Cash restarts at Rs. 0 on the 1st of every month — automatically

- **Monthly reset, no button, no marker, nothing written.** The
  running Daily Cash balance now restarts at Rs. 0 on the 1st of
  every month, on phone and laptop identically: a day's opening
  counts only cash-flow events and corrections dated from the 1st of
  that month onward, never crossing a month boundary. Per-day cash
  in/out figures are unchanged, and no record is deleted or moved —
  the change is pure computation, so it applies retroactively to
  history views too (a November day's opening now counts from Nov 1,
  not from all recorded history). A late entry dated in the prior
  month still counts to the prior month only. This supersedes the
  one-off `daily_cash_reset` marker design of v2.7.2/v2.7.3, which
  was replaced before it was ever presented to the user; the marker
  node, its confirm UI and its rules line are removed, and no
  database-rules change ships with this release.
- **Previous-month summary card.** The Daily Cash screen shows last
  month's totals (cash in, cash out, net, final expected closing,
  last counted closing, difference) while viewing the current
  month; tapping it jumps to that month's last day so its daily
  breakdown can be walked through with the day arrows.
- **Dashboard closing card** respects the month boundary: on a new
  month's morning with no activity yet it shows the month-start
  baseline (opening 0, zeros), never the previous month's closing
  as "today".

## [2.7.3] — 2026-11-30

### Fix: v2.7.2 would not compile

- `dailyCashResetDay` was declared `const`, but `DateTime` has no
  const constructor — the Flutter test job failed to compile and no
  v2.7.2 phone/laptop app was built. One-line fix: `final` instead
  of `const`. Everything else is identical to v2.7.2.

## [2.7.2] — 2026-11-30

### Daily Cash fresh start: restart the running total from 1 Dec 2026

- **Fresh-start reset, no deletions.** The dashboard showed a
  negative opening (Rs. -650,261) built up over the shop's whole
  recorded history. Deleting records would not fix it — the balance
  recomputes from sales, khata, vendor and expense entries — so
  v2.7.2 adds ONE `daily_cash_reset` marker instead: days before
  1 Dec 2026 keep their original numbers, days on/after it build
  their opening only from events dated on/after 1 Dec, so 1 Dec
  opens at Rs. 0. Removing the marker restores the old computation
  exactly. The dashboard closing card shows the reset baseline day
  once 1 Dec arrives and no post-reset activity exists yet, never a
  pre-reset negative closing as "today".
- **Daily Cash screen controls it.** A "Start fresh from 1 Dec 2026"
  button opens a confirm sheet showing the live balance being
  zeroed, the last Drive backup with a one-tap "Back up now", and a
  two-tap confirm. A "Remove fresh start" button appears while a
  reset exists, also confirm-guarded. A failed save (e.g. the
  database rules for the new node have not been deployed yet) is
  shown in the sheet, never silent.
- **Both platforms, same rule.** The desktop mirrors the marker
  exactly: `daily_cash_reset` is ingested into SQLite (read-only
  mirror, like corrections), the Daily Cash view honors the same
  boundary and shows a fresh-start note, and both test suites carry
  the same reset vectors. The rules line for `daily_cash_reset`
  ships in `database.rules.json` under the same owner-UID pattern
  (repo-only until the v2.7.0 deploy gate clears). The reset rule
  is specified in `docs/business-rules.md` §4.

## [2.7.1] — 2026-11-30

### Dashboard refinement: one status pill, full closing card, one card system

- **One status pill.** The two separate sync + Drive backup strips
  are gone: a single pill in the card system shows the sync state
  and the last backup side by side (green when healthy, amber when
  a backup is needed or failed). Tapping it opens a bottom sheet
  with both statuses in full and a button to the Drive backup
  screen. The sync and backup sources are unchanged — same streams,
  same stored status, same logic.
- **Daily Closing card shows the whole closing.** The card now
  carries the latest closing's full drawer picture, computed by the
  same shared helper as the Daily Cash page: opening cash, cash-in
  / cash-out breakdown (cash sales, Khata Wasool, vendor payments,
  expenses, Udhaar out, corrections when present), expected vs
  counted closing, and a signed difference chip (red when the count
  is short, green when balanced or over). It shows the latest day
  with drawer activity — yesterday's closing when today has none —
  labeled with its date. While the closing loads, the card keeps
  its net-sales-only shape; with no closing record at all it says
  so. View All, Daily Cash, and Add all survive, as equal-width
  pills that fit at 360px wide.
- **One card system.** Every dashboard card now uses
  `GraphiteTheme.cardDecoration` (same radius, border, padding):
  the closing card's special platinum border and glow are gone,
  sections sit on uniform 16px gaps with a shared section-header
  style, and the hero shows a calm "No sales yet today · Rs. X
  yesterday" line on a no-sales day instead of a red −100% delta
  pill. Count-up animation, long-press copy, haptics, the
  items-to-bring banner, and the bottom action bar are unchanged.

## [2.7.0] — 2026-11-30

### Critique fixes: owner-UID database lock, server-time sync, phone restore

- **Owner-UID database lock (the open door, closed).** `auth != null`
  alone never protected the shop: anonymous sign-in needs only the
  web config baked into every build. The rules in
  `database.rules.json` now admit only the uid in
  `tenantOwners/master` to the master nodes, `print_requests`, and
  `demo/`. The laptop sync engine signs in with the owner's Google
  identity (silent refresh via the main-process session; anonymous
  only as a degraded fallback), and the phone claims
  `tenantOwners/master` on sign-in. DEPLOY ORDER: install v2.7.0
  on phone + laptop, sign in on the phone, sign in with the same
  Gmail on the laptop, verify sync — THEN deploy the rules.
- **Server-time sync stamps.** Customer pushes stamp `updated_at`
  with the Firebase server time on both platforms (desktop
  `serverTimestamp()`, phone `ServerValue.timestamp`); the content
  hash ignores the stamp, and the desktop adopts the server stamp
  after each push — a fast device clock can no longer re-assert
  stale content forever. The two-device simulation
  (`tests/syncSimulation.test.ts`) proves convergence, stale-writer
  loss, clock-skew safety, and tombstone deletes (39 desktop tests
  green).
- **Phone restore from Drive.** Drive Backup screen → Restore from
  Drive: pick a snapshot, confirm, a safety backup runs first, then
  the snapshot's nodes are written to the real namespace
  (allowlist-filtered, delete markers included). A backup you cannot
  restore from is not a backup.
- **Shared rules + recovery docs.** `docs/business-rules.md` is now
  the normative spec both platforms implement (money, sync, khata,
  Daily Cash, backup, licensing, cross-platform rule);
  `docs/disaster-recovery.md` covers Firebase outages, laptop loss,
  phone loss, bad data, and the $99 Apple Developer decision.
- **Money floats: readiness verdict.** The integer-paisa migration
  passes its scratch-DB test, but no app code reads `_minor`
  columns and there is no in-app trigger — running it alone would
  fix nothing. The code switch is a separate gated project (verified
  backup + quiet window + go-ahead); floats remain until then.

## [2.6.14] — 2026-11-30

### Automatic Drive backup, backup history, dashboard status, Settings screen

- **Automatic backup (phone).** After the first manual backup grants
  the Drive permission, backups run on their own: a debounced run 90
  seconds after every sale, and one run a day the first time the app
  is opened or brought forward. Automatic runs never prompt — with
  no grant yet they silently skip. Both switches live in Settings
  and default on. Test mode never backs up.
- **Backup history, Git-style.** Every successful upload records
  what changed since the previous snapshot (records added, changed,
  removed per section, from per-record content hashes), shown in the
  backup screen newest-first and embedded in the uploaded file. A
  failed upload never advances the baseline, so the next backup
  still reports what the failed one missed. Newest 50 entries kept.
- **Dashboard backup strip.** A slim row under the sync strip shows
  the last successful backup time in green, or amber when backup
  never ran or last failed; tapping opens the backup screen.
- **Settings screen.** One hub for all app settings (backup and its
  switches, test mode, USB printer, AI settings, License Manager,
  full-data export), reached from the profile menu; the old menu
  entries stay where they were.

## [2.6.13] — 2026-11-30

### Phone backup to Google Drive

- **Cloud Backup (phone).** The profile menu on the dashboard gains a
  "Cloud Backup (Google Drive)" screen: one tap snapshots the whole
  shop dataset (sales, products, customers, khata, expenses, vendors,
  purchase orders, daily closings, items to bring, drawer corrections,
  and the delete markers) and uploads it to the same hidden Drive
  appDataFolder the laptop's daily backup uses, newest 30 kept. The
  phone has no local database file, so this snapshot is its versioned
  safety copy next to the live Firebase sync. It asks for the Drive
  permission on first use (owner account only, app-folder scope only),
  never runs in test mode, and fails in plain words if a section
  cannot be read or the Drive API is not enabled. The share-sheet
  export now also includes the delete markers, so a restored snapshot
  cannot resurrect deleted customers.

## [2.6.12] — 2026-11-30

### Daily cloud backup to Google Drive, test mode on both platforms, and in-app restore

- **Daily cloud backup (desktop).** After the local daily backup is
  assured, the newest snapshot is uploaded to the owner's Google Drive
  appDataFolder (a hidden folder only this app can see — never the
  user's visible Drive), newest 30 kept, older pruned. Firebase sync is
  a mirror, not a backup: a bad sync overwrote a good record on
  2026-11-30 and the cloud copy went wrong too. A Drive snapshot
  survives that. Uploads are best-effort and never break the app; the
  header shows the last Drive backup time and a "Back up now" action.
  Setup still needed on the owner's side: a Desktop OAuth client ID as
  the `VITE_GOOGLE_OAUTH_CLIENT_ID` repo secret, the Drive API enabled
  in the same Google Cloud project, and one fresh Google sign-in on the
  laptop (the Drive scope cannot be added to an old session silently).
  Until then the header says plainly what is missing, and local
  backups keep running.
- **Test mode (phone).** A "Test mode — demo data" button on the login
  screen signs in with the same owner Google account but runs the app
  against a sandboxed `demo/` namespace in the same database, so the
  real shop data is never read or written. A red banner stays pinned on
  the dashboard and Customer Khata screens with an "Exit test mode"
  action. Licensing always stays real. Needs the `demo` rules line in
  `database.rules.json` (included here) to take effect on deploy.
- **Test mode (desktop).** A "test mode" link on the PIN screen
  restarts the app against a separate local database under
  `test-profile/`, with licensing bypassed and cloud sync OFF, plus a
  red banner on every view, a "Load demo data" action, and an exit
  action that restarts back into the real database. Test data never
  reaches the cloud or the owner's Drive.
- **In-app restore (desktop).** A "Backups" button in the bottom bar
  lists the local daily snapshots; restoring one takes a safety backup
  of the current database first, swaps the snapshot in atomically, and
  relaunches the app — so a restore can itself be undone.
- Drive retention rules unit-tested (`tests/cloudBackup.test.ts`);
  desktop suite 33/33, typecheck clean.

## [2.6.11] — 2026-11-30

### Cloud-first customer sync: a stale device can no longer overwrite the phone, and deletes stay deleted

- **Cloud first, on both platforms.** Every customer sync cycle now pulls
  the newest cloud state before pushing anything, and the push compares
  against a fresh cloud read instead of a baseline learned at startup.
  A rename or edit made on the phone can no longer be reverted to an old
  desktop copy (the Nayar record, renamed back to an old desktop name
  after a desktop sync, is the incident this fixes).
- **Last-edit wins, by timestamp.** Every customer row now carries
  `updated_at`, stamped by whichever device last edited it (profile edits
  and balance writes on the phone; add/edit on the desktop). A device only
  overwrites a cloud row when its copy is at least as new, and only applies
  a cloud row when the cloud copy is at least as new. Legacy rows start at
  0 and are stamped by their next real edit.
- **Deletes propagate both ways.** Deleting a customer now writes a
  `deleted_customers` tombstone (phone and desktop) before removing the
  cloud rows, and the desktop honors tombstones before pushing — so
  customers deleted on the phone no longer come back from a stale desktop
  copy (Jane Smith), and desktop deletes now reach the phone too (they
  were local-only before). The tombstone node needs its line in
  `database.rules.json`, included here; it takes effect once the rules
  deploy lands.
- **Placeholder phones are no longer identity.** Matching rows by phone
  now requires a real-looking number. Placeholder numbers ("0", "00",
  all-zero numbers) stored when no number is known used to merge unrelated
  customers into one row.
- New pure-function tests for the sync decisions
  (`tests/customerSync.test.ts`); desktop suite 29/29, typecheck clean.

## [2.6.10] — 2026-11-30

### Robust cards, no overflowing text, and the remaining requested features
- Card/text overflow pass, phone and desktop: long product names,
  categories, barcodes, khata names, balances and prices now ellipsize or
  shrink-to-fit instead of pushing past the card edge (hero meta row,
  catalog cards, khata/expense/vendor/transaction rows, Daily Cash flow
  rows, checkout cart and totals bar, PO payment sheet); desktop rows
  truncate with full-text tooltips (Daily Cash, sales records, customers,
  header line).
- Transactions "All" list now pages at 50 (desktop parity): "Show more"
  reveals the next page, and the filter/search reset to the first page.
- Phone sync-health strip: an always-visible "Synced HH:mm" line on the
  dashboard and checkout screens, the phone counterpart of the laptop
  header's Last sync. It hides while offline, where the offline banner
  already carries the same time.
- Laptop header now shows per-section sync times (sales, khata, vendors,
  …) under "Last sync", and the failed-writes pill names the section of
  the latest failed write.
- New view-only **Daily Records** laptop screen: daily closings and items
  to bring, mirrored from the phone, with no edit controls — edits stay
  on the phone. Reloads on window focus.

## [2.6.9] — 2026-11-29

### Daily Cash: today's sale cash, tomorrow's sale cash, and khata cash
- Pay Vendor now offers **Cash (Tomorrow)**: cash paid from tomorrow's
  sale cash. Today's drawer is untouched; tomorrow's Daily Cash is
  reduced instead. Plain Cash still deducts from today's sale cash at
  once, and online / bank / wallet payments never touch the drawer.
- Khata cash loans now deduct from today's drawer the moment they are
  added, on the phone and the desktop. Desktop manual Udhaar entries
  were silently dropped from Daily Cash (stored with the 'Credit /
  Loan' marker); they now count, while loans created by a Khata sale
  (goods on credit) still move no cash. The phone's Daily Cash stream
  was already live; the desktop view also reloads when the app regains
  focus.

## [2.6.8] — 2026-11-29

### Audit round: all 15 findings implemented
- Khata gate: a Khata (Udhaar) sale now requires a picked customer, and a
  failed Khata ledger write is shown on screen instead of only printed.
- Stream caching + pull-to-refresh on khata, catalog, expenses, daily
  closings, items-to-bring and transactions; dashboard streams cached.
- Delete confirmations now use the error (red) colour, not success green.
- Daily Cash manual corrections: signed cash added/removed entries with a
  reason, stored in the new `daily_cash_adjustments` Firebase node
  (rules line added; deploy still required before corrections can save).
- Offline banner with last-synced time on dashboard and checkout.
- Expense edit: prefilled dialog, updates in place.
- Desktop Daily Cash view (read-only) with the same opening/closing rules.
- Swipe-to-delete on catalog, expense and vendor-PO rows (not on sales).
- Full-data export from the phone (JSON backup, licensing data excluded).
- One money formatter everywhere on screens: Rs. with 2 decimals.
- Quick stock stepper on catalog rows.
- Phone barcode-label printing + catalog bulk edit (price/cost/stock/
  category, empty fields keep the current value).
- Gated, NOT run: sales `ts` backfill and the integer-paisa migration —
  both need a verified backup and a quiet shop window first.

### Desktop bill fix
- Bill item names are now snapshotted into `sale_items.product_name` at
  write time, so a custom item can no longer be shown under another
  product's name (previously all custom items resolved to one catalog
  product on desktop bills). Old recorded lines keep the live join.

## [2.6.7] — 2026-11-29

### Print relay: iPhone prints via the Android + USB printer (Flutter admin app)
- The BC97AC is plugged into the Android, so the iPhone could not print
  to it. New shop-Wi-Fi relay: the Android shares its saved USB printer
  (HTTP + UDP discovery, 6-digit PIN pairing), the iPhone builds the
  bill bytes and sends them over, the Android prints. No new
  dependencies, no Firebase node. The Android app must be open with
  sharing on; both phones on the same Wi-Fi. Untested on real devices
  — the two-phone test is still owed.

### One bill design, both phones
- The phone USB bill now uses the laptop bill's design (Inv/Date +
  Cashier/Time rows, price x qty item rows, Rs. with 2 decimals,
  per-method Paid via rows). Both bills end with THANKS FOR YOUR
  VISIT, and both print the shop number and 0310-8868690.

### Fixes
- Dashboard Refresh no longer crashes with "Stream has already been
  listened to" (the v2.6.4 regression: one stream probed and then
  handed to the StreamBuilder).
- Customer Khata: the PKR total card now scrolls away with the list
  instead of staying pinned; only the search box stays on top. The
  total label wraps instead of truncating.

## [2.6.6] — 2026-11-29

### Daily Cash drawer page (Flutter admin app)
- New Daily Cash page (Dashboard → Daily Closing → Daily Cash): opening
  cash chained from prior days, cash sales in, khata Wasool in, Udhaar
  given / vendor cash payments / expenses out, closing cash, and
  tomorrow's opening cash. A vendor payment made today automatically
  reduces tomorrow's cash. Card, JazzCash, EasyPaisa, bank-transfer and
  Khata-credit sales never touch the drawer; split bills count only
  their cash part. Computed live from the existing Firebase records —
  no new node, no rules change. The counted Daily Closing figure is
  shown alongside for comparison.
- Khata Entry dialog: Give Loan (Udhaar) chip now comes first and is
  the default selection; Cash Received (Wasool) second.

### Android USB OTG receipt printing (Flutter admin app)
- Print bills straight to the shop's BlackCopper BC97AC over a USB OTG
  cable from the Galaxy S8 — no driver app. Hand-rolled MethodChannel
  + pure-Dart ESC/POS builder, USB Printer (OTG) settings screen, Print
  USB button on the receipt sheet. Paper size must be set to 80mm.

## [2.6.5] — 2026-10-25

### Fix: v2.6.4's laptop build never shipped
- v2.6.4's app code was fine (Android, iPhone, and desktop tests all
  green), but its Electron workflow failed on the Linux `.rpm`
  packaging step — twice, same error: rpmbuild's install step could not
  find the staged `usr/` tree. The forge config and build workflow were
  unchanged since v2.6.3, when the `.rpm` built fine, so this is the
  packaging tool against the runner's current rpmbuild, not the app.
- Removed the `.rpm` maker from `forge.config.ts`. Linux still ships
  `.deb` + `.zip`; the shop runs Windows, so a Linux-only packaging
  quirk must not block the Windows installer again. No app code changed
  between v2.6.4 and v2.6.5 — install v2.6.5 everywhere.

## [2.6.4] — 2026-10-25

### Added
- Desktop now pulls `daily_closings` and `items_to_bring` from the cloud
  into local SQLite (batched realtime watchers + full pass on connect).
  Ingest-only: the desktop still has no UI or write paths for those
  features, and removals delete local rows only for these two tables
  (the desktop never writes them, so a removal can only come from the
  phone). Every other node keeps its existing no-delete behavior.
- Sync health in the laptop header: "Last sync" time plus a red
  "Failed writes: N" pill when any write has failed. AUTH_BLOCKED
  behavior is unchanged; offline mode, auth failures, and read failures
  deliberately do NOT count as failed writes.
- Automated tests for the desktop sync engine's batch queue
  (`node --test`, zero new dependencies), run in CI by the new Desktop
  Unit Tests workflow (Node 24) on every tag build.
- Date-scoped sales views + a 30-day recent-window offline cache on the
  phone, BUILT but gated behind `SalesTsConfig.backfillComplete`
  (default false): behavior is unchanged until the backfill runs with
  zero unparseable sales AND every shop device is on v2.6.3+, at which
  point a one-line flip in a follow-up release activates them.
  Flipping early would silently drop pre-timestamp sales from views.
- Laptop restore drill guide (`docs/RESTORE_DRILL.md`).

### Deliberately NOT done (needs a backup + quiet shop window + go-ahead)
- The timestamp backfill run, the integer-paisa migration run, and the
  push-key customer migration. All three are written/ready; none was run
  against the live database in this release.

## [2.6.3] — 2026-10-25

### Fix: v2.6.2's unit test did not compile
- v2.6.2 shipped with a broken test (`sale_ts_test.dart` omitted the
  required `amountTendered`/`changeGiven` Sale fields), which failed the
  APK workflow's Unit Tests step. Fixed here; no app code changed.
  v2.6.2 is superseded — install v2.6.3.

## [2.6.2] — 2026-10-25

### Downloads, part 2: desktop stops re-fetching whole collections
- **Desktop:** realtime ingest is now batched per child. Changed children
  collected over a 1 s window are fed to the EXISTING handlers (which
  already upsert record by record), so a cloud change costs only the
  changed children — no full-node fetch at all. The full pass on connect
  still runs as the offline safety net. Khata deletions still flow
  through the tombstone node; other handlers never deleted absent
  records, and that behavior is unchanged.
- **Canonical sale timestamp:** every NEW sale now carries `ts` (epoch
  millis) from both writers — mobile computes it in `Sale.toJson`, the
  desktop in `syncSalesToCloud` via `parseSaleTimestampToEpochMs`. The
  parser encodes the writers' real semantics (mobile ISO without offset
  = PKT wall clock; desktop space-separated strings = UTC wall clock
  from SQLite CURRENT_TIMESTAMP; ISO with offset = exact) and returns
  null rather than guess. Old readers ignore the new field.
- **Backfill script (written, NOT run):** `scripts/backfill-sale-ts.mjs`
  adds `ts` to old sales (dry-run by default, `--apply` writes,
  idempotent/resumable, unparseable timestamps reported and skipped).
  Running it needs a verified backup + quiet shop window + the owner's
  go-ahead + the Anonymous provider enabled. Until it runs, date-filtered
  sales views stay a follow-up release — filtering on `ts` today would
  silently drop old sales that lack it.
- **Tests:** Dart sale-`ts` tests; the timestamp parser is verified by
  node asserts (including the mobile-20:30-PKT == desktop-15:30-UTC
  invariant). Desktop `tsc --noEmit` clean.
- **Known corner:** manual daily-closing sales stamped
  `${date} 23:59:59` from a local date get a `ts` ~5 h off (space strings
  parse as UTC); one record per day, only future ts-based views affected.

## [2.6.1] — 2026-10-24

### Firebase downloads slashed (10.47 GB overage fix)
- **Mobile:** all 8 collection streams (sales, products, expenses,
  customers, vendors, purchase orders, items to bring, daily closings)
  now run on ONE shared child-event subscription each
  (`core/utils/incremental_collection.dart`) instead of one `onValue`
  subscription per StreamBuilder. A change now downloads only the
  changed child; new screens replay the current list instead of
  re-downloading; subscriptions detach 5 s after the last listener
  leaves. Same stream API, same sorting, same khata-balance overlay —
  the UI did not change.
- **Desktop:** pull triggers moved from `onValue` to child events, so
  each cloud change no longer downloads the whole node twice (once for
  the trigger, once for the ingest fetch). Per-change cost halves; the
  debounced full-node ingest still runs once per change.
- **Tests:** pure incremental-state unit tests added (add/change/remove,
  sorting, decorator, unparseable-child skip, state comparison).
- **Not changed on purpose:** first sight of a collection still
  downloads it in full (unavoidable); per-customer khata stays on
  `onValue` (one small node); server-side date scoping for sales waits
  on timestamp normalization (mobile ISO vs desktop SQLite formats
  would make range queries drop rows). See `ARCHITECTURE.md`.
- **Honest note:** this prevents NEXT month's breach. This month's
  10.47 GB already happened — the Blaze upgrade is still what unblocks
  the shop today.

## [2.6.0] — 2026-10-24

### Production hardening (all seven audit items)
- **Ledger safety:** desktop now takes automatic local backups of
  `mart-pos.db` (live-safe online backup API, one per day on launch +
  6-hour re-check, newest 30 kept in `<userData>/backups/`). Restore =
  stop the app, copy a backup over `mart-pos.db`, restart.
- **Security:** audited `database.rules.json` — all app nodes covered;
  fixed a real pre-deploy bug (the mobile license manager reads the whole
  `licenses` node, which the old rules would have denied) and documented
  why the fingerprint reads must stay public (unauthenticated licensing
  flow). Added `firebase.json` so deployment is one command:
  `firebase deploy --only database`.
- **Sync robustness:** khata balance math is now a single pure helper
  (`khata_utils.dart`) used by the cache and the post-write recompute;
  the balance cache is incremental (per-customer child events) instead
  of a full-ledger rescan per write; stale key-scheme comments corrected.
- **Release process:** unit tests added (khata math, vendor payment
  status, date parsing) and `flutter test` now runs in the APK workflow
  and blocks the release on failure; the iOS tag guard now checks
  pubspec + package.json + feed + tag all agree.
- **Failover + maintainability:** new `ARCHITECTURE.md` documents the
  system map, key schemes, sync mechanics, the laptop-down runbook, the
  money-migration precondition, and the known accepted gaps
  (daily_closings / items_to_bring have no desktop sync; owner gate is
  client-side; push-key customers are a legacy edge case).

## [2.5.16] — 2026-10-24

### Sync production hardening
- **Desktop no longer lies about sync health:** the header dot tracked only
  the Firebase socket, so it showed green "Online" even when the database
  rules rejected every read/write (e.g. Anonymous sign-in disabled). Auth
  failures now report `AUTH_BLOCKED`: the header shows "Sync blocked" and
  a one-time alert names the exact fix (enable Anonymous sign-in in
  Firebase console, then restart). A blocked session also skips the futile
  full sync pass.
- **Khata ingest stops dropping data silently:** entries under non-numeric
  customer keys (legacy push keys, which have no SQLite INTEGER row) were
  discarded without a trace; they now log a warning naming the key.
- **SideStore feed fixed + guarded:** the feed was stuck at v2.5.5 (Oct 12)
  while releases marched to 2.5.15, so iPhones silently stopped receiving
  updates. The feed now advertises 2.5.16, and the iOS workflow fails any
  tag build whose feed version doesn't match the tag, so this can never go
  stale again.

## [2.5.15] — 2026-10-24

### Performance (mobile admin app)
- **Removed the live glass blur:** `GlassCard` wrapped every card in a
  `BackdropFilter` blur that re-rendered on every frame while scrolling —
  the classic Android jank source. On the true-black Noir Graphite theme
  the blur was invisible behind the 70–90% opaque surfaces anyway, so it
  is gone; the specular border, gradient and press animations keep the
  glass look.
- **Dashboard metrics in one pass:** yesterday's revenue and the hourly
  sparkline each re-scanned the whole sales list (re-parsing every
  timestamp) on every sales event; they now share a single pass.
- **Timestamp parse cache:** `AppDateUtils` now memoizes parsed timestamps
  (bounded), so the repeated metric passes across all screens stop
  re-parsing the same strings.
- **Snappier entrances:** entrance animation shortened 520ms → 300ms and
  the khata list stagger 35ms → 20ms per item, so screens settle faster.

## [2.5.14] — 2026-10-24

### Fixed (mobile admin app)
- **Khata list lag:** adding a khata entry showed instantly inside the customer
  detail but the outer Customer Khata list (balances + total udhaar) lagged
  behind, because the balance write waited on a full ledger re-read from the
  server. The new balance is now written optimistically right after the entry
  (and the in-memory balance cache bumped), so the list updates on the same
  event as the detail; the authoritative ledger re-read still runs right
  after and corrects any drift from concurrent edits.

## [2.5.13] — 2026-10-19

### Changed (mobile admin app)
- Updated bundled `google-services.json`: Firebase now lists the Android OAuth
  client for `com.ssmartpos` (created from the SHA-1 in the console).

## [2.5.12] — 2026-10-19

### Fixed (mobile admin app)
- **Stable APK signing key:** every CI build previously generated a fresh random
  debug key, so the APK signature changed on every build and could never match
  the SHA-1 in Firebase — Google Sign-In failed on Android with
  "[16] Account reauth failed" after account selection. A permanent signing key
  is now stored in repo secrets (`KEYSTORE_BASE64`) and used for all APK
  builds; the APK signature is now stable. **Action required on update:** the
  new SHA-1 (`37:4E:44:12:44:18:EF:88:99:47:6D:38:4A:12:79:D3:7D:68:61:C1`)
  must be registered in Firebase console (replacing the old one), and the old
  app must be uninstalled before installing this build (signature change).

## [2.5.11] — 2026-10-19

### Fixed (mobile admin app)
- **Google sign-in diagnostics:** the "canceled" error now includes the plugin's
  own detail message, so the real Credential Manager failure is visible instead
  of being swallowed.

## [2.5.10] — 2026-10-19

### Fixed (mobile admin app)
- **Google sign-in "canceled" hint:** when the account picker returns canceled
  after picking an account (typical when the OAuth consent screen is in Testing
  mode and the Gmail is not a test user), the error now explains the likely
  cause and the console fix.

## [2.5.9] — 2026-10-19

### Fixed (mobile admin app)
- **Firebase duplicate-app crash on Android:** bundling `google-services.json`
  made Android auto-initialize Firebase, colliding with the app's explicit
  `initializeApp()` (`[core/duplicate-app]`). Disabled `FirebaseInitProvider`
  auto-init in the manifest and added a `Firebase.apps.isNotEmpty` guard in
  `main.dart`.

## [2.5.8] — 2026-10-19

### Fixed (mobile admin app)
- **Google sign-in on Android, part 2:** bundled the real `google-services.json`
  (package `com.ssmartpos`) + applied the Google Services Gradle plugin, and
  baked the Web OAuth client ID into `FirebaseDefaultConfig.serverClientId` so
  sign-in works out of the box with no `.env` editing.

## [2.5.7] — 2026-10-19

### Fixed (mobile admin app)
- **Google sign-in on Android:** the APK had no `google-services.json` (explicit
  `FirebaseOptions` are used), so `google_sign_in` v7 failed with
  "serverClientId must be provided on Android". The Web OAuth client ID is now
  passed via `GOOGLE_SERVER_CLIENT_ID` (.env / `FirebaseDefaultConfig`) and a
  clear error is shown when it is missing.

## [2.5.6] — 2026-10-19

### Added (mobile admin app)
- **Android APK build** — new `flutter-apk-build.yml` workflow produces a sideload-ready
  `ssmartpos-admin.apk` on every push to main and on version tags; attached to the
  GitHub release alongside the iOS IPA.
- **Android platform scaffold** — `flutter_admin_app/android/` (applicationId
  `com.ssmartpos`, matching the iOS bundle id), launcher icons, deep-link
  `ssmartpos://` intent filter mirroring iOS.

### Release engineering
- Bumped version to 2.5.6 (desktop `package.json`), 2.5.6+57 (mobile `pubspec.yaml`).

## [2.5.5] — 2026-10-12

### Added (mobile admin app)
- **Quick Entry in the bottom action bar** — gold-accented bolt tile right after Make Bill / POS, per user request. Still also in the profile menu.

### Release engineering
- Bumped version to 2.5.5 (desktop `package.json`), 2.5.5+56 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.5.5.

## [2.5.4] — 2026-10-12

### Fixed (mobile admin app)
- **Dashboard AppBar overlap:** the Quick Entry bolt icon crowded the AppBar (6 icons) and overlapped the "SS MART" title. Moved Quick Entry into the profile menu.
- **AI settings discoverability:** added "Quick Entry" and "AI Settings (Gemini key)" to the profile popup menu; the "no API key" hint in Quick Entry now opens the settings screen directly.

### Release engineering
- Bumped version to 2.5.4 (desktop `package.json`), 2.5.4+55 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.5.4.

## [2.5.3] — 2026-10-12

### Fixed (mobile admin app)
- **Widget rendering:** adopted the iOS 17 `containerBackground` API (replacing `.background()`) — without it iOS shows "Please adopt containerBackground API" instead of rendering the widget. Widget deployment target set to iOS 17.0.

### Release engineering
- Bumped version to 2.5.3 (desktop `package.json`), 2.5.3+54 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.5.3.

## [2.5.2] — 2026-10-12

### Fixed (mobile admin app)
- **Widget install fix:** the WidgetKit extension's `Info.plist` was missing `CFBundleExecutable`, so SideStore rejected the IPA (`MissingBundleExecutable`). Added `$(EXECUTABLE_NAME)`.

### Release engineering
- Bumped version to 2.5.2 (desktop `package.json`), 2.5.2+53 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.5.2.

## [2.5.1] — 2026-10-12

### Fixed (mobile admin app)
- **Quick Entry build fixes:** corrected relative import paths in `quick_entry_screen.dart` (`../../core` → `../../../core`) and a `?.` syntax typo in the Gemini switch expression — the v2.5.0 iOS CI build failed on these.

### Release engineering
- Bumped version to 2.5.1 (desktop `package.json`), 2.5.1+52 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.5.1.

## [2.5.0] — 2026-10-12

### Added (mobile admin app)
- **Quick Entry** — type shop-floor commands (`jamshad mamu loan 700`, `wasool jamshad mamu 700`, `walls merchant order 7000`), see a live plain-English preview, confirm to write. Rule-based parser (English + Roman Urdu, fuzzy name matching) runs instantly offline; optional **Gemini AI fallback** (free tier, key in Settings → Quick Entry) handles tricky phrasing. Nothing writes without Confirm. Reachable from the dashboard bolt icon.
- **iOS home-screen widget** — small/medium WidgetKit extension with Loan, Wasool, Order, Kharcha buttons that deep-link (`ssmartpos://quick-entry`) into Quick Entry with the action pre-selected. Requires a real install (SideStore/AltStore/Xcode); not available via LiveContainer. See `docs/IOS_QUICK_ENTRY_WIDGET.md`.

### Release engineering
- Bumped version to 2.5.0 (desktop `package.json`), 2.5.0+51 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.5.0.
- Dart + Swift ship carefully reviewed but **uncompiled** (no Flutter/Xcode on this machine) — `flutter analyze`, `flutter test`, and a device install via SideStore are required on the dev machine.
## [2.4.12] — 2026-10-11

### Added (mobile admin app)
- **Items to Bring Page & Tracking System**: Added full shopping list tracking for store items with name, quantity, notes, and checkbox to toggle brought status.
- **Live Notification Banner**: Pinned alert notification banner at top of Dashboard and ItemsToBringScreen displaying pending items to bring live until brought. Added live badge count in AppBar across Dashboard, Catalog, and Mobile POS Checkout.

### Fixed (desktop POS app)
- **Real-Time Product Sync**: Desktop Electron POS app now listens for cloud data ingestion events and automatically reloads products in real-time when new items are added or updated from the mobile app without requiring manual restart or reload.

### Release engineering
- Bumped version to 2.4.12 (desktop `package.json`), 2.4.12+49 (mobile `pubspec.yaml`), and updated `livecontainer_source.json` to v2.4.12.

## [2.4.11] — 2026-10-07

### Changed (mobile admin app)
- **Removed swipe-to-reveal row actions** across catalog, transactions, expenses, vendor POs, vendor directory and khata — rows already carry inline edit/delete icons, so the swipe panels were redundant. Long-press shortcuts are unchanged.

### Release engineering
- Bumped version to 2.4.11 (desktop `package.json`), 2.4.11+48 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.4.11.

## [2.4.10] — 2026-10-07

### Fixed (mobile admin app)
- **Swipe actions hidden at rest:** the blue/red strips were peeking out around cards without swiping because Flutter `Card`'s default 4px margin made the actions layer larger than the visible card. Card margins are now zero with spacing moved outside the row, so actions align exactly and stay invisible until swiped.

### Release engineering
- Bumped version to 2.4.10 (desktop `package.json`), 2.4.10+47 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.4.10.

## [2.4.9] — 2026-10-07

### Fixed (mobile admin app)
- **Swipe actions restyled:** row actions now fill the row edge-to-edge like iOS Mail instead of floating pills with gaps.

### Release engineering
- Bumped version to 2.4.9 (desktop `package.json`), 2.4.9+46 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.4.9.

## [2.4.8] — 2026-10-07

### Fixed (mobile admin app)
- **Swipe action colors:** the Edit/Details row actions were rendering as broken-looking white pills because they used `primaryTeal`, which is near-white platinum in the Noir Graphite theme. They now use a proper iOS action blue.
- **Swipeable rows** snap closed reliably on drag cancel.

### Release engineering
- Bumped version to 2.4.8 (desktop `package.json`), 2.4.8+45 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.4.8.

## [2.4.7] — 2026-10-07

### Fixed (mobile admin app)
- **Daily Closing Sales screen:** removed the redundant floating "Add Daily Closing" button that overlapped the empty-state button (the AppBar, card, and empty state already cover the add flow); constrained the hero card header so the Add/Edit button is no longer clipped off the card edge.

### Release engineering
- Bumped version to 2.4.7 (desktop `package.json`), 2.4.7+44 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.4.7.

## [2.4.6] — 2026-10-07

### Fixed (mobile admin app)
- **Swipe-back gesture now works on every screen.** The edge-swipe recognizer was losing the gesture arena to inner horizontal scrollers (the tab view on Vendors, swipeable rows on Catalog). A narrow exclusive edge strip now catches the gesture before anything beneath can steal it.

### Release engineering
- Bumped version to 2.4.6 (desktop `package.json`), 2.4.6+43 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.4.6.

## [2.4.5] — 2026-10-07

Hotfix for the v2.4.4 iOS build.

### Fixed (mobile admin app)
- **iOS build failure:** the custom edge-swipe-back gesture recognizer did not compile against the current Flutter SDK — implemented the required `didStopTrackingLastPointer`, replaced the unavailable `state` getter with local accept/reject tracking, and fixed a mis-parsed cascade in the recognizer setup.

### Release engineering
- Bumped version to 2.4.5 (desktop `package.json`), 2.4.5+42 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.4.5.

## [2.4.4] — 2026-10-07

Gestures and feedback across the mobile admin app, plus the swipe-back fix.

### Added (mobile admin app)
- **Swipe actions on rows:** transactions (Details/Delete), expenses (Delete), catalog products (Edit/Delete), vendor POs (Edit/Delete within the 30-minute window, Details after), vendor directory (Edit/Delete), khata customers (Details/Add Entry).
- **Long-press:** transaction card opens details, product card opens edit.
- **Double-tap dashboard hero:** cycles Today's Collection → Orders → Average Order.
- **Count-up numbers:** Revenue and Orders metric cards tick smoothly on change.
- **Skeleton shimmer loading states** replace all spinners.
- **Validation shake + error haptic** on expense/product/khata forms.
- **Success checkmark overlay** on expense, product, and khata saves/deletes.
- **Selection haptics** on filter chips, tab switches, and toggles.

### Fixed (mobile admin app)
- **Edge swipe-back now wins over inner horizontal scrollers** (e.g. the Vendors tab view): a custom recognizer claims the edge drag on the first horizontal move, without stealing taps or vertical scrolls.

### Release engineering
- Bumped version to 2.4.4 (desktop `package.json`), 2.4.4+41 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.4.4.

## [2.4.3] — 2026-10-07

Bug fixes for the mobile admin app.

### Fixed (mobile admin app)
- **PDF export crash:** sharing a khata/vendor PDF statement threw `PlatformException(sharePositionOrigin: argument must be set…)`. The share sheet now receives the required popover anchor from the tapped button on both the khata and vendor statement flows.
- **Swipe to go back:** the custom page transition now includes an iOS-style edge swipe — drag from the left edge, the page follows your finger, release past a third of the screen (or flick) to go back.

### Release engineering
- Bumped version to 2.4.3 (desktop `package.json`), 2.4.3+40 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.4.3.

## [2.4.2] — 2026-10-07

Variant A hero widget and app-wide motion system for the mobile admin app.

### Changed (mobile admin app)
- **Today's Collection hero rebuilt (Variant A):** hero numeral font changed from Playfair serif to Inter ExtraBold (bold Arial-style, professional); delta now a semantic pill chip (green up / red down / gray flat); new intraday hourly sparkline fed by today's sales; eyebrow restyled as a badge; crimson gradient removed.
- **App-wide motion system:** new `Pressable` (press-down scale + haptic) on metric cards and bottom-bar actions; new `GraphitePageRoute` (fade + rise + settle) replacing the stock iOS slide on all pushes; `StaggeredEntrance` cascade applied to primary lists (transactions, vendor POs, catalog, expenses, khata customers).

### Release engineering
- Bumped version to 2.4.2 (desktop `package.json`), 2.4.2+39 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.4.2.

## [2.4.1] — 2026-10-07

Semantic color system for the mobile admin app: green means good, red means bad — across the whole app. Reverts the v2.4.0 all-text-red direction; Noir Graphite stays.

### Fixed (mobile admin app)
- **Red accent no longer works against the theme:** `AppTheme` / `GraphiteTheme` text styles are monochrome again (platinum/ink/slate); the `textRed` family consts are removed.
- **Green = good, red = bad:** revenue/collection hero numerals render green when money is in (platinum at zero); dues, payables, udhaar, expenses out, and negative deltas render red; neutral chrome stays platinum.
- **Dashboard delta indicators:** new `DeltaDirection` (up/down/flat/none) — positive deltas green ▲, negative red ▼, exactly 0.0% neutral gray •, and plain captions (e.g. "completed today") no longer show a fake arrow. Fixed a double-arrow rendering bug on the revenue card.
- **Currency unified:** dashboard hero, metric card, sales chart, and khata hero all use PKR.

### Release engineering
- Bumped version to 2.4.1 (desktop `package.json`), 2.4.1+38 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.4.1.

## [2.4.0] — 2026-10-07

Crimson editorial theme, Customer Khata correctness fixes, and record delete/edit reliability pass.

### Fixed (mobile admin app)
- **Khata shop-wide total no longer goes negative:** the hero total now sums only positive customer balances. Individual negative balances (customer overpaid / advance credit) no longer drag the shop-wide udhaar total below zero (PKR -7808 case). Overpaid customers are labelled **Advance / Credit**.
- **Customer / Vendor / Khata record delete & edit bug fixed:** desktop-created records use RTDB push keys (`-NxYz…`) while the model `id` could be a legacy numeric id, so deletes silently missed and edits duplicated. Models now carry the RTDB node `key` (`dbKey`), and delete/edit resolve the correct path — deleting both legacy and keyed nodes.
- **Clipped action icons fixed:** the customer card action row uses a `Wrap` layout with compact icon buttons, so the delete (trash) icon is no longer clipped at the card's right edge on narrow screens.

### Changed (mobile admin app)
- **Crimson editorial theme:** all white text retargeted to the red family (`AppTheme.textRed` / `textSecondaryRed` / `textTertiaryRed`, `GraphiteTheme.redAccent` / `redBright` / `redSoft`) across Dashboard hero, Khata screen & details sheet, Vendors & PO details, Mobile checkout, Daily closings, Catalog, Expenses, Transactions, License gate, and error/loading widgets. Functional colors (success green, WhatsApp brand green) and on-red button content remain as designed.
- **Unified typography:** Inter remains the single app-wide font.
- **Last amber/purple stragglers removed:** vendor PO header avatar and PDF export action, and checkout customer icons now use the red accent system.

### Added (mobile admin app)
- **"Today's Collection" hero redesign:** crimson-tinted gradient surface with dual radial glows, animated shimmer sweep, red hairline top highlight, glowing PKR numerals, shield eyebrow badge, and red-tinted meta dividers.

### Stability
- **CRUD error surfacing:** Khata create/update/delete operations are wrapped in a `_runCrud` helper that surfaces failures with a red error snackbar instead of failing silently, and mutations complete before navigation (pop-before-await removed).
- **Khata balance cache clamp:** per-customer cached balances are clamped to ≥ 0 so legacy negative nodes cannot skew aggregates.

### Release engineering
- Bumped version to 2.4.0 (desktop `package.json`), 2.4.0+37 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.4.0.

## [2.3.6] — 2026-10-06

Surface depth, ambient mesh lighting, elevated empty states & design polish for the mobile admin app.

### Changed (mobile admin app)
- **Ambient Lighting Mesh:** Enabled `graphiteAmbience` across all `LiquidScaffold` instances by default for smooth platinum lighting.
- **Card Surface Depth & Highlights:** Added layered drop shadows, specular top edge hairline bevels (`specularCardDecoration`, `cardSpecularHighlight`), and soft luminous platinum edge glow.
- **Elevated Empty States:** Added reusable `GraphiteEmptyState` with ambient glowing orbs, curated typography, and one-tap action buttons across Catalog, Transactions, Expenses, and Customers Khata screens.
- **System Harmonization:** Aligned `AppErrorWidget` and `AppLoadingIndicator` with the Noir Graphite & Platinum theme.

### Release engineering
- Bumped version to 2.3.6 (desktop `package.json`), 2.3.6+36 (mobile `pubspec.yaml`), and updated LiveContainer source feed to v2.3.6.

## [2.3.5] — 2026-10-06

Comprehensive app-wide visual unification into the **Noir Graphite & Platinum** identity.

### Changed (mobile admin app)
- **App-wide Visual Unification:** Replaced legacy mismatched cyber/rainbow colors (bright amber headers in Khata, purple indicators in Vendors, red action cards in Expenses, teal FABs in Catalog) with the sleek **Noir Graphite & Platinum** design language (`GraphiteTheme`).
- **Customer Khata Screen & Sheet:** Replaced yellow/amber header card with `GraphiteTheme.platinumCardDecoration`, subtle slate typography, and consistent platinum primary buttons. Status colors (debt vs cleared) remain strictly functional for tags and balances.
- **Expenses Screen:** Wrapped in `LiquidScaffold(graphiteAmbience: true)` with graphite header card and platinum action buttons, reserving functional red strictly for expense amounts and delete actions.
- **Vendors Screen:** Updated TabBar and PO listing to use platinum indicators, graphite card surfaces, and platinum primary action buttons.
- **Catalog & Transactions Screens:** Replaced legacy teal and cyan controls with graphite filter chips, platinum buttons, and clean hairline card borders.

## [2.3.4] — 2026-10-06

Dashboard declutter pass for the mobile admin app.

### Changed (mobile admin app)
- **Recent transactions moved off the dashboard:** the home screen no longer
  shows the recent-transactions card. The full ledger — including the recent
  history — lives in the Transactions page, now a semi-hidden destination:
  **long-press the Revenue or Orders performance card** to open it. A plain
  tap no longer navigates, matching the request that the ledger be reachable
  only via long-press.
- **Stock alerts moved into stock management:** the stock-alert card and
  today's-expenses tile are gone from the home screen. Out-of-stock and
  low-stock monitoring now lives in the **Items Catalog**: a "Stock Alerts"
  filter chip (amber, top of the screen) shows only problem items with
  counts, sorted most-urgent first (out-of-stock before low stock); it hides
  itself while inventory is healthy.

### Removed (mobile admin app)
- Dashboard sections: recent transactions, stock alerts card, today's
  expenses card (`recent_transactions.dart` and `store_ops_strip.dart`
  widgets deleted).

### Release engineering
- Version bump to 2.3.4 (desktop `package.json`) and 2.3.4+34 (mobile
  `pubspec.yaml`); LiveContainer source updated to v2.3.4.

## [2.3.3] — 2026-10-06

Dashboard layout polish for the mobile admin app: every action is now docked
at the bottom of the screen, and the clipped/overflowing text seen on small
devices is fixed.

### Fixed (mobile admin app)
- **Bottom-docked action bar:** the floating "Make Bill / POS" pill no longer
  hovers mid-screen over the Performance cards. It now sits in a permanent
  action bar at the bottom, next to one-tap Khata, Expenses, and Vendors
  shortcuts — always within thumb reach and never covering content.
- **Header clipping:** the dashboard app bar is now opaque graphite with a
  hairline rule, so scrolled content is masked cleanly under the header
  instead of being chopped mid-glyph ("Here's your store today · Tue, 6 Oct").
- **Hero numeral:** "RS 0" revenue numeral gets an explicit line height and a
  scale-down guard, so Playfair's tall ascenders are never sliced and very
  large amounts can no longer overflow the card.
- **Metric cards:** removed the duplicated delta marker ("▲ ▲ 0.0% vs
  yesterday" → single arrow from the card), roomier padding, taller tiles, and
  ellipsis on labels.
- **Khata detail sheet:** the WhatsApp / PDF / Add buttons in the balance bar
  shrink to fit and can no longer push the amber "+" button off the right
  edge; ledger titles stay on one line (payment method moved to a compact
  chip) and the screen title no longer ellipsizes.

### Changed (desktop + mobile)
- Version bump to 2.3.3 (desktop `package.json`) and 2.3.3+33 (mobile
  `pubspec.yaml`); LiveContainer source updated to v2.3.3.

## [2.3.2] — 2026-10-06

Maintenance and autoupdate release for desktop POS and mobile admin app.

### Changed
- **Mobile Admin:** Google Sign-In and Email authentication for master admin app (`saim.suhail.5@gmail.com`).
- **Mobile Admin:** Code quality enhancements and trailing comma linter compliance across screens.
- **Desktop POS:** Synchronized release artifacts for desktop autoupdate engine.

## [2.3.1] — 2026-10-06

Server-side access control: every sync device now identifies itself to
Firebase, and shop data is no longer world-readable. Owner guide added.

### Security (desktop + mobile)
- **Silent device identity:** the desktop sync engine performs an anonymous
  Firebase Auth sign-in at startup (one hidden identity per install, with
  bounded retries and self-healing listeners). No UI, no login prompt.
- **Rules hardened:** all business paths (root + `tenants/`) now require
  `auth != null` — a script that only knows the public web config gets
  permission denied. Licensing lookups stay public so device-code activation
  keeps working.
- Requires the **Anonymous** provider enabled in the Firebase console (the
  app logs precise instructions if it is off). See the new
  `docs/SECURITY_AND_ACCESS.md` — a plain-language owner guide with the
  console checklist, zone model, and troubleshooting table.

### Documentation
- `docs/SECURITY_AND_ACCESS.md`: who can access what, the three-zone data
  model, the mobile app's three gates (owner allowlist → master license →
  Google sign-in), the once-only Firebase console checklist (Google provider,
  Anonymous provider, rules paste), and honest limitations.

### Release engineering
- LiveContainer/AltStore source bumped to 2.3.1; versions aligned
  (desktop 2.3.1, mobile 2.3.1+31).

## [2.3.0] — 2026-10-05

Owner/master mobile release: Google Sign-In for the admin app, guaranteed
master licensing (never a trial), and sync rules hardening.

### Mobile admin app (flutter_admin_app) — 2.3.0+30
- **Google Sign-In** on the login screen: official Google "G" button, v7
  `google_sign_in` flow (`initialize()` → `authenticate()` → Firebase
  `id_token` credential). iOS OAuth client + reversed client ID are injected
  at build time by CI from the existing `GOOGLE_SERVICE_INFO_PLIST` secret.
- **Master app licensing**: the admin app is the OWNER app — any signed-in
  account is treated as the seller's master device. It never shows the trial
  banner, never enters grace/lockout (even offline or if the remote record is
  revoked), and self-provisions its `licenses/<fingerprint>` record with
  `role: "master"` so the desktop and the reseller license dashboard agree.
- New friendly auth errors for `operation-not-allowed` (Google provider
  disabled) and `account-exists-with-different-credential`.

### Sync / rules (desktop + mobile)
- `database.rules.json` rewritten so every root business path the master
  devices actually use (sales, products, customers, customer_khata,
  deleted_khata_entries, expenses, vendors, purchase_orders, daily_closings,
  cashier_sessions, users, print_requests) is explicitly public — the previous
  draft relied on RTDB's deny-by-default fallback for them, which would have
  broken master sync the moment it was published. Per-Google-account tenant
  isolation (`tenants/` + `tenantOwners/`) is preserved, and the previously
  missing `tenant_map` rule is added (mobile reseller flow writes it).

### Release engineering
- iOS workflow now substitutes `CLIENT_ID` / `REVERSED_CLIENT_ID` from the
  plist secret into `Info.plist` placeholders at build time.
- LiveContainer/AltStore source bumped to 2.3.0.

## [2.1.0] — 2026-10-03

Production-hardening milestone: layered architecture, integer money math,
offline Ed25519 product-key licensing, fail-safe print spooling, and a
documented mobile licensing path.

### Architecture
- New layered layout: `src/core/` (Result, Money, validation, logger, format),
  `src/domain/` (pure cart/receipt rules), `src/state/` (typed stores),
  `src/design/` (tokens), `src/components/ui/` + `src/components/pos/`,
  `src/main/licensing/`, `src/main/printing/`.
- `src/core/result.ts` extended: `fromPromise`, `mapErr`, `tap`, `all`,
  `allSeries` alongside the existing `tryCatch`/`ok`/`err`.
- `src/core/money.ts` — **all money math is now integer paisa.** `Money` is an
  opaque branded type; `computeTotals` is the single source of truth for
  subtotal → discount → tax. Eliminates float drift in tender/change math.
- `src/domain/cart.ts` — pure cart rules (stock caps, integer qty, totals)
  with zero React/IPC; returns `Result` for user-friendly errors.
- `src/state/store.ts` + `src/state/posStore.ts` — tiny typed store
  (`useSyncExternalStore` selectors) replacing ~20 `useState` hooks and
  prop-drilling in `App.tsx`; `src/state/toast.ts` replaces the scattered
  `setError`/`setSuccess` timeout pattern.
- `src/core/validation.ts` — typed validators (product, tender/split,
  PIN, phone, discount) returning `Result<T, FieldError[]>`.
- `src/core/logger.ts` — scoped structured logging with secret redaction;
  `debug` compiled out of production.

### UI/UX Overhaul
- `src/design/tokens.ts` — design-token contract: 4/8pt spacing, radii,
  elevation, motion, z-index scale, 48/56px touch targets, POS type scale.
- New primitives: `Button` (48px+ touch sizes, active-state press),
  `Card`, `Modal` (portal, Esc, focus), `NumericKeypad` (thumb-zone tender
  input), `ToastHost`.
- `src/hooks/usePosShortcuts.ts` — desktop keyboard map matching the
  on-screen shortcut bar: F1/Space tender, F2 hold/resume, F3 custom item,
  F4 catalog, F5 refresh, Esc close. **Enter is deliberately unmapped** —
  hardware barcode scanners terminate every scan with Enter.
- `src/components/pos/QuickTenderPad.tsx` — fast-checkout tender flow:
  big till total, exact-amount chips, split payments across Cash/Card/
  Easypaisa/JazzCash/Bank, live integer tendered/change math. `TenderPadBody`
  extracted for embedding; now drives `PaymentModal`'s tender engine.

### Security / Licensing
- **Offline Ed25519 product keys** (`src/main/licensing/licenseKeys.ts`):
  `SSM1-` base32 keys, 49-byte payload (tier, expiry, maxTerminals,
  device binding) + 64-byte signature. Verified fully offline with the
  embedded public key (`SSPOS_LICENSE_PUBLIC_KEY`); fails closed when
  unconfigured. No new dependencies (Node `crypto`).
- Hardened device fingerprint (`deviceFingerprint.ts`): Windows MachineGUID,
  macOS IOPlatformUUID, Linux machine-id, with the previous
  hostname|user|install-UUID fallback. Short `a1b2-c3d4-e5f6` device codes.
- Tiered manager (`licenseManager.ts`): offline key → Firebase remote →
  14-day trial → **3-day grace** → lockout. Tiers: Trial, Standard
  (single-terminal), Enterprise (multi-terminal).
- `scripts/issue-license.mjs` — reseller CLI: `--init` keypair generation,
  key issuance with `--tier/--days/--perpetual/--terminals/--bind`.
- `src/components/LicenseActivationModal.tsx` — "Enter Product Key /
  Activate Online" recovery modal (product-key tab + device-code tab).
### Mobile (Flutter admin app, `flutter_admin_app/`)
- **Offline product-key licensing, fully wired.** `lib/core/licensing/` now
  holds `license_verifier.dart` (Ed25519 verifier, byte-identical semantics
  to the desktop key format — one key activates both), `license_state.dart`
  (shared `LicenseState` + `LicenseTier` model) and `secure_license_store.dart`
  (encrypted persistence via `flutter_secure_storage`: Android keystore /
  iOS keychain). The old plaintext `ssmart_license_cache.json` is imported
  once and deleted.
- `LicenseService.activateProductKey()` — offline key activation with
  signature, expiry and device-binding checks; `checkLicense()` evaluates
  the activated key first, then the existing Firebase device-code flow,
  then trial. Tiers propagate from keys and the Firebase `role` field.
- **3-day trial grace** on mobile, matching desktop: full function with a
  red warning banner before the hard lockout.
- `MobileLicenseGate` — the Activation Required screen gains an "Enter
  Product Key" sheet for offline activation (previously device-code /
  recheck only).
- Public key compiled in via `--dart-define=SSPOS_LICENSE_PUBLIC_KEY=<b64>`;
  activation fails closed when unset. New deps: `cryptography ^2.7.0`,
  `flutter_secure_storage ^9.2.2`.
- License cache encryption unified in `src/main/licensing/secureCache.ts`
  (AES-256-GCM, fingerprint-keyed).
- **PINs are now scrypt-hashed** (`src/main/security/pinAuth.ts`), fully
  wired into `db.ts`: `users.pin` was plaintext (seeded `1234`/`9999`) and
  `getAllUsers` even returned the PIN column over IPC. New hashes use scrypt
  N=16384 with per-PIN salts and constant-time comparison; correct legacy
  PINs are transparently re-hashed on first successful login; `toSafeUser`
  strips secrets before IPC. Seeded defaults are hashed at rest and force
  rotation via a new `PinLogin` screen (`must_change_pin` flag).
- Removed 449 lines of dead code: `src/components/ShiftManager.tsx` was
  unreferenced by every screen (recoverable from trash for 30 days).
- `src/components/ui/ConfirmDialog.tsx` — design-system replacement for the
  26 `window.confirm`/`alert` sites (non-blocking, Esc-aware).

### Hardware / Production
- `src/main/printing/escposBuilder.ts` — pure ESC/POS byte builder
  (receipt layout, CODE128 barcode, cut) with zero side effects.
- `src/main/printing/printSpooler.ts` — SQLite-persisted print queue with
  retry backoff, pluggable transports (network TCP 9100, Bluetooth stub
  that fails with a clear message), crash recovery, and
  `print-queue-changed` renderer events. Wired into `checkout` /
  `print-receipt` IPC: ESC/POS spooler when a network printer is configured
  (`printer.transport` setting), legacy OS-driver HTML path otherwise.
  `PrintQueueBadge` in the POS header shows queued/failed jobs with retry.
- `forge.config.ts` — added `MakerDMG` (macOS disk image) and
  `@electron-forge/maker-dmg` devDependency.
- `.env.production.example` template (Firebase, licensing project, Ed25519
  public key). Real `.env.production` is git-ignored.
- `docs/DEPLOYMENT.md` — packaging matrix, macOS notarization + `.icns`
  generation, Windows signing, mobile keystore/ProGuard/R8 + permissions.

### Integration (this release)
- `App.tsx` fully refactored onto `posStore`/`usePos` (cart, user, view,
  discount, totals), `toast`, `usePosShortcuts`, and `QuickTenderPad`
  (via `TenderPadBody` in `PaymentModal`); `Cart`/`PaymentModal` consume the
  domain `CartState` with a `CheckoutItem` bridge at the IPC boundary.
- Licensing: `get-license-state` delegates to `evaluateLicense()`; product-key
  activation IPC + `LicenseActivationModal` mounted in the license gate.
- PINs: scrypt hashing wired into `verifyUserPin`/`addUser`/`updateUser`;
  `getAllUsers` no longer returns PIN material; seeded default PINs are
  hashed and force rotation via a new `PinLogin` screen.
- IPC hardening: `bypassTimeCheck` removed from the renderer contract —
  the main process tracks the login session and grants the Admin-only
  30-minute bypass server-side; ~30 handlers validate arguments via
  `src/main/validate.ts`; receipt HTML interpolation is escaped.
- 26 native `confirm`/`alert` call sites replaced with `ConfirmDialog`
  and `toast`.
- Money: all computations integer paisa; the 19-column SQLite migration is
  **deferred to v2.2.0** — implemented, tested and idempotent
  (`src/main/db/moneyMigration.ts`, `scripts/test-money-migration.cjs`),
  runbook in `docs/MIGRATION_PLAN.md` §7.1.

### Changed
- Version bumped to **2.1.0** (desktop `package.json`, both Flutter
  `pubspec.yaml` → `2.1.0+27`).
- `window.api` types extended: `activateProductKey`, `getDeviceCode`,
  `deactivateProductKey`, `changeUserPin`, `logout`, print-spooler APIs.
- Existing Firebase device-code flow untouched — the tiered manager layers
  the offline key on top with an identical renderer contract.

### Notes
- `assets/icon.icns` + `assets/dmg-background.png` must be generated before
  the first DMG build (commands in `docs/DEPLOYMENT.md`).
- Enterprise terminal-count enforcement is reseller-side (Firebase
  `licenses/<fp>` records); the key carries `maxTerminals` for the future
  online check-in.
- Flutter: `flutter analyze` / builds must run on a machine with the SDK
  (none on the hardening workstation); Dart changes are carefully reviewed
  but uncompiled.

## [2.0.0] — 2026-10-02

Production-readiness milestone: centralized error handling and formatting,
license cache encryption, and a documented path for the multi-app redesign.

### Security / Licensing
- **License cache is now encrypted at rest.** The offline grace cache is stored
  as AES-256-GCM ciphertext (`license-cache.bin`), keyed from the device
  fingerprint via scrypt, so the file cannot be read off-device and copying an
  activated cache to a second machine fails to decrypt. The legacy plaintext
  `license-cache.json` is still readable for existing installs and is deleted
  automatically on the next cache write (seamless migration).
- Documented the correct Firebase RTDB rules for the licensing database in
  `docs/LICENSING_AND_CLOUD_PLAN.md`. The previous snippet (`read: false`)
  would have made every client activation fail silently; the app reads
  licences with the Firebase web SDK, so per-fingerprint read must stay open
  while parent-level enumeration stays closed.

### Added
- `src/core/result.ts` — `Result<T, E>` type with `tryCatch`, `unwrapOr`,
  `mapResult` and type guards, for non-throwing error handling at I/O
  boundaries (files, Firebase, printers, HTTP).
- `src/core/format.ts` — the single source of truth for money and date
  formatting (`money`, `moneyCompact`, `moneyWithPrefix`, `dateTime`,
  `isoDate`), replacing 133 hand-rolled `toLocaleString` call sites.
- `content` color tokens in `tailwind.config.js` (`content-primary` through
  `content-faint`) giving text a semantic scale that mirrors the `--text-*`
  CSS variables.

### Changed
- **Design-system tokens are now actually used.** The `canvas.*`, `status.*`
  and new `content.*` tokens in `tailwind.config.js` existed but had zero
  adoption — components hardcoded ~1,100 raw Tailwind palette classes
  (`bg-slate-900`, `text-emerald-400`, `bg-red-500`, …). All mapped families
  (`slate` surfaces, `emerald`/`amber`/`red`/`rose` semantics, `neutral`
  text) now resolve through the semantic tokens, so retheming is a config
  edit instead of a 19-file hunt. Intentional exclusions: gradient stops
  (decorative) and the thermal-receipt preview's paper-white surface in
  `PaymentModal` (gray utilities kept deliberately for print fidelity).
- Migrated the highest-traffic money surfaces to the shared formatters:
  `AnalyticsDashboard` (revenue, refunds, expenses, profit, report timestamp),
  `PaymentModal` (customer balances, new total due) and `SalesRecordManager`
  (the WhatsApp daily-closing message). Output is byte-identical to before.
- Version bumped to 2.0.0 across the desktop app and both Flutter admin apps
  (`2.0.0+26`, keeping the monotonic build number).

### Notes
- ~~The mobile admin app still has **no licensing gate** — licensing is
  desktop-only (see `docs/LICENSING_AND_CLOUD_PLAN.md` §5). Do not sell mobile
  access until it is wired.~~ **Superseded in 2.1.0:** the Flutter admin app
  now has `MobileLicenseGate`, offline Ed25519 product-key activation and
  encrypted license storage (see the 2.1.0 Mobile section above).
- `livecontainer_source.json` still advertises 1.0.25 and should be bumped
  only when v2.0.0 is actually tagged and the IPA is attached.

## [1.0.25] — 2026-10-02

### Features
- Device-locked licensing with 14-day trial, remote kill switch, 12-hour
  background revalidation and offline grace.
- Multi-tenant cloud routing: master devices keep the legacy root paths, sold
  copies sync under `tenants/<id>/`. Master Access badge in the desktop app.
- PDF khata/vendor statements with WhatsApp sharing, CSV exports, faster delta
  cloud sync.
- Working desktop auto-update feed (non-draft releases visible to
  `update.electronjs.org`) and a LiveContainer/AltStore source.

### Fixed
- `flutter analyze` build failures in both admin apps: `pw.Font.bold` →
  `pw.FontWeight.bold`, table cell alignments `pw.TextAlign` →
  `pw.Alignment`, bare `PdfPageFormat.a4`, non-const `BoxDecoration`, missing
  `dart:async` import, and `share_plus` bumped to ^11.0.0.
- Missing `crypto` dependency declared in both Flutter `pubspec.yaml` files.
