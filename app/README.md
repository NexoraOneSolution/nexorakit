# NexoraKit desktop app

Tauri 2 (Rust) + Svelte 5 (TypeScript). The app is a front end for the NexoraKit engine
(`src/Main.ps1` on Windows, `get.sh` on Linux/macOS), which is bundled inside the app.

## Develop

```bash
cd app/ui
npm ci
npm run dev          # browser preview at http://localhost:5173 (engine actions are disabled here)
npm run tauri dev    # full desktop app (needs Rust + platform prerequisites, see tauri.app)
npm run check        # svelte-check, must report 0 errors and 0 warnings
```

Browser preview URL options (dev only): `?wizard=0&page=install&theme=dark&pick=vlc,7zip`.

## How it works

| Piece | Where |
|---|---|
| UI pages / components | `ui/src/pages`, `ui/src/components` |
| Engine bridge (allowlisted actions, cancel, catalog) | `src-tauri/src/engine.rs` |
| Signed OTA updates (GitHub `latest.json`) | `ui/src/lib/updater.svelte.ts`, `tauri.conf.json → plugins.updater` |
| Windows admin rights (UAC once at launch) | `src-tauri/nexorakit.exe.manifest` via `build.rs` |
| Bundled engine + catalog | `tauri.conf.json → bundle.resources` (→ `<resources>/engine/`) |

## Security rules

- The UI can only call the Rust commands in `engine.rs`; there is no shell, filesystem or HTTP access from the webview.
- Engine actions are allowlisted and their arguments validated (`is_allowed_action`, `is_valid_engine_arg`).
- Release builds only run the engine bundled in the app. On Windows the app installs per-machine (Program Files), so standard users cannot modify the engine that runs elevated.
- Updates are signed with the NexoraKit updater key (GitHub secret `NEXORAKIT_TAURI_SIGNING_KEY`) and verified against the pinned public key before installing.

## Release

Tags `vX.Y.Z` (created by release-please) trigger `.github/workflows/tauri-release.yml`, which builds
Windows (NSIS/MSI), macOS (universal DMG) and Linux (deb/rpm/AppImage), signs the updater artifacts and
publishes `latest.json` to the GitHub release.
