# SSmart POS desktop — Rust/Tauri rebuild (phased)

Native-feel desktop rebuild replacing Electron: Rust core (Tauri v2,
system webview — no bundled Chromium, far smaller/faster startup),
same Firebase backend (`ssmart-c6e43`), same Noir Graphite design.
Installs beside the Electron app during migration; Electron stays the
shop's live desktop until Tauri is device-proven phase by phase.

## Phases

1. **Phase 1 (this branch): shell + read-only dashboard.**
   Tauri v2 app, Noir Graphite + ASCII background + floating labelled
   pill, hero + tiles + Quick work, Rust command reads the same RTDB
   `sales` node (anonymous Identity Toolkit + REST) and returns
   bills-today split cash/online/udhaar. Labelled Preview: not the
   unified day model yet. No writes, no local DB access.
2. **Phase 2: day engine + auth.** Port unified day totals with Dart
   golden fixtures (Dec 7/8 locked), Google sign-in/allowlist, live
   RTDB listeners (SSE) in Rust.
3. **Phase 3: local SQLite + sync parity.** rusqlite with the same
   schema/migrations as Electron `mart-pos.db` (backup-first, never
   wipe), cloud-first sync, khata/vendor read/write server-verified.
4. **Phase 4: POS billing + printing** (ESC/POS USB, bill logo
   unchanged), expenses/closings, Drive backup.
5. **Phase 5: parity audit + cutover decision.**

## Build

CI: `.github/workflows/tauri-desktop-build.yml` (branch/manual only,
never `v*` tags). Windows NSIS installer artifact.
Local: `cd tauri_desktop && cargo tauri dev` (needs Rust + Tauri CLI).
