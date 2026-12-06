# AGENTS.md: rules for every AI agent working on NexoraOne Kit

This file is read by **Claude Code, Google Antigravity / Gemini, OpenAI Codex and GitHub Copilot**.
Follow it exactly. When it conflicts with your own habits, this file wins. The human owner
(NexoraOne Solution) overrides it.

## 1. What this project is

**NexoraOne Kit** (repo and internal name `nexorakit`) is a free, open-source PC care app by NexoraOne Solution:
install apps from official sources, a live dashboard, debloat, repair, backup, a USB maker and more.

| Part | Tech | Folder |
|---|---|---|
| Desktop app UI | Svelte 5 + TypeScript (runes) | `app/ui/src` (pages in `pages/`, shared logic in `lib/`) |
| Desktop app backend | Rust, Tauri 2 | `app/src-tauri/src` (`engine.rs`, `sysmon.rs`) |
| Windows engine | Windows PowerShell **5.1** | `src/Main.ps1`, `src/AppBridge.ps1`, `src/modules/*.psm1` |
| Linux/macOS engine | POSIX `sh` | `get.sh` |
| App and preset catalog | JSON | `catalog/apps.json`, `catalog/presets/*.json` |
| Website | Static HTML/CSS/JS (GitHub Pages) | `docs/` |
| Cloud Workers | TypeScript, Cloudflare | `infra/nexorakit-router`, `infra/nexorakit-forms` |
| Tests | Pester 3.4, vitest, cargo test | `tests/`, `infra/*/src/*.test.ts`, Rust `#[cfg(test)]` |

Display name is **"NexoraOne Kit"** (always with the space). Never change `productName` (`NexoraKit`) or the
identifier `com.nexoraonesolution.nexorakit` in `app/src-tauri/tauri.conf.json`: that breaks updates for existing users.

## 2. How we work together (multi-agent protocol)

1. **Pick work from GitHub issues** in milestone `v1.4` with your label: `agent:claude`, `agent:antigravity`,
   `agent:codex`, `agent:copilot`, `agent:gemini`. Comment "Taking this" on the issue before you start.
   Never work on an issue labelled for another agent unless the owner reassigns it.
2. **Use your own git worktree. Never work in the shared folder** `D:\AI\Antigravity IDE\projects\nexorakit`.
   Several agents use this repo at the same time. If one switches branches or commits in the shared folder, it
   carries away the other agents' unfinished files (this happened on 2026-11-30). For every issue:
   ```powershell
   cd "D:\AI\Antigravity IDE\projects\nexorakit"
   git fetch origin
   git worktree add -b <agent>/<issue>-<topic> "..\nexorakit-worktrees\<agent>-<issue>" origin/main
   cd "..\nexorakit-worktrees\<agent>-<issue>"
   ```
   Work, test and commit only inside your worktree. Stage files **by name** (`git add path\to\file`), never
   `git add -A` / `git add .`, and read `git status` before every commit. After your PR is merged:
   `git worktree remove "..\nexorakit-worktrees\<agent>-<issue>"`.
3. **One branch per issue**, named `<agent>/<issue-number>-<short-topic>`, e.g. `codex/21-app-store-updates`.
   Never push to `main`. Never push to, rebase or force-push another agent's branch.
4. **Open a pull request** to `main` with `Closes #<issue>` and the PR template filled in. Use a
   Conventional Commit title (`feat(app): …`, `fix(engine): …`, `docs: …`, `chore: …`). release-please builds
   the changelog and version from these titles.
5. **CI must be green** before a review is requested. Required checks: `powershell-lint`, `shellcheck`,
   `pester`, `workers-test`; app PRs also run `ui`, `rust` and `windows-installer`.
6. **Review:** every PR is reviewed by a different agent or the owner (default reviewer: `agent:claude` for
   security/engine/release, `agent:copilot` for code review). Address review comments in new commits.
7. **Only the owner merges** (or an agent the owner explicitly tells to merge a specific PR). Only Claude
   (with the owner's OK) runs releases.
8. **Hand-off note:** when you stop, add a short entry to `D:\AI\Shared\memory\active_context.md`
   (append-only): date, agent, branch, what is done, what is next. Read it when you start.
9. **Stay in scope:** don't reformat or rewrite files your issue doesn't need. Small PRs merge faster and
   avoid conflicts between agents.

## 3. Commands you must run before opening a PR

```powershell
# Engine (Windows PowerShell 5.1, from the repo root)
powershell -NoProfile -ExecutionPolicy Bypass -Command "Invoke-Pester -Path .\tests"
powershell -NoProfile -ExecutionPolicy Bypass -File tools\Test-CatalogSchema.ps1
```
```bash
# App UI (from app/ui)
npm ci && npm run check && npm run build      # svelte-check must report 0 errors, 0 warnings
# App backend (from app/src-tauri, needs Rust)
cargo clippy --all-targets -- -D warnings && cargo test --lib
# Workers (from infra/nexorakit-forms or infra/nexorakit-router)
npm ci && npx vitest run
# Shell engine
sh -n get.sh   # and shellcheck -S warning get.sh if installed
# Android app (from android/, needs JDK 17: set JAVA_HOME to it, Gradle 8.9 fails on newer Java)
./gradlew :app:testDebugUnitTest :app:lintDebug :app:assembleDebug   # lint must report 0 issues
```
UI preview without Rust: `cd app/ui && npm run dev`, then open
`http://localhost:5173/?wizard=0&page=dashboard&theme=dark` (dev-only URL options: `page`, `theme`, `wizard`, `pick`).

## 4. Hard rules (security and safety). Never break these

- **No activation, cracking or licence-bypass tools**, ever (no MAS, KMS, HWID). Licensing only shows status and
  accepts the user's own genuine key.
- **Official sources only.** Apps come from winget, Chocolatey, Homebrew, Flatpak/apt/dnf/pacman or the vendor's own
  domain (`officialDomain` in `catalog/apps.json`, checked by CI). No mirrors, no modified ISOs (e.g. no Tiny10 downloads).
- **The UI never runs arbitrary commands.** New engine features = a new allowlisted tool in `src/AppBridge.ps1`
  **and** in `ACTION_TOOLS` / `QUERY_TOOLS` in `app/src-tauri/src/engine.rs`. Validate every argument in PowerShell
  (ids `^[A-Za-z0-9._-]+$`, enums, absolute local paths via `Get-ArgPath`). Arguments travel as JSON over stdin, never
  on the command line.
- **Native tools in PowerShell:** always call them through `Invoke-NativeTool exe @(args)` (`src/modules/Native.psm1`).
  Never write `& tool.exe … 2>&1` or `2>$null`: with `$ErrorActionPreference = 'Stop'` any stderr text crashes the
  engine in Windows PowerShell 5.1 (that bug broke all app installs in v1.2.0). A Pester test enforces this.
- **Destructive actions** (erasing a USB drive, removing apps, restoring drivers, migration restore) need a
  `ConfirmDialog` in the UI; protected or irreversible ones use type-to-confirm. Create a restore point before
  Windows changes, and keep every tweak undoable.
- **Tauri capabilities stay minimal** (`app/src-tauri/capabilities/*.json`). Don't add shell, filesystem or http
  plugins to the webview. Generated files are revealed in Explorer, never opened (opening would run them elevated).
- **No telemetry.** The app may contact only GitHub (updates) and each app's official source.
- **Secrets:** never commit keys, tokens or passwords, and never ask the owner to paste them into a chat.
  Signing keys live in GitHub secrets (`NEXORAKIT_RELEASE_SIGNING_KEY`, `NEXORAKIT_TAURI_SIGNING_KEY`) and in the owner's
  offline vault. Cloudflare secrets are set with `npx.cmd wrangler secret put`.
- **Don't touch the release machinery** (`.github/workflows/release*.yml`, `tauri-release.yml`,
  `release-please-config.json`, pinned public keys in `get.ps1`, `get.sh`, `src/modules/ReleaseTrust.psm1`,
  `tauri.conf.json → plugins.updater.pubkey`) unless your issue says so. Changes there need a Claude review.

## 5. Conventions

- **PowerShell:** 5.1-compatible syntax (no `??`, `?.`, ternary, `&&`). Functions use approved verbs and
  `[CmdletBinding()]`. Return `[PSCustomObject]@{ Success; Message; ... }`. Add Pester tests in `tests/`.
- **Svelte:** runes (`$state`, `$derived`, `$props`, `$effect`). Shared state goes in `lib/*.svelte.ts`. Page data
  comes from `useQuery` (`lib/loader.svelte.ts`); long tasks go through `engine.startTool(...)`. Use the design tokens
  in `styles.css` (`--accent`, `--surface`, …), not hard-coded colours. Avoid class names that clash with global
  ones (`.app` once hid every app card).
- **Rust:** no `unwrap()` on user/system data in commands; return `Result<_, String>`. Unit tests in the same file.
- **Android (`android/`):** Kotlin + Jetpack Compose. Keep checks and parsing in plain Kotlin (no Android types) so
  they are unit tested on the JVM. Ask for a permission only when the feature that needs it starts, and say why.
  Never claim a feature Android does not allow (see epic #95). Phone data never leaves the phone unless the user
  sends it.
- **Text for users:** plain English, short sentences, say what will happen before risky actions.
- **Brand:** black/white with accent `#FF3400` (logo in `assets/brand/`).

## 6. Where things are

- Product plan: "NexoraKit 2.0 — Product & Build Plan" (owner's Claude doc). Phases: v1.3 desktop core,
  v1.4 tools, v2.0 accounts, v2.1 cloud console, v2.2 Android.
- Security audit: `D:\AI\Claude\audits\nexorakit-audit-2026-11-29.md`.
- Desktop app internals: `app/README.md`.
- Android app: `android/README.md`, epic #95.
- Release flow: merge feature PRs → close and reopen the release-please PR (so checks run) → merge it → tags
  `vX.Y.Z` → signed build and installers publish automatically.
