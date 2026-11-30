# GitHub Copilot instructions for NexoraOne Kit

Read and follow [`AGENTS.md`](../AGENTS.md) at the repository root. It is the single rulebook for all agents. The essentials:

- Your label is `agent:copilot`. Work only on issues with that label; branch `copilot/<issue>-<topic>`; open a PR to `main` with `Closes #<issue>`. Never push to `main` or to another agent's branch.
- When asked to **review a pull request**, check it against AGENTS.md section 4 (hard rules). Flag especially:
  - raw `& tool.exe ... 2>&1` or `2>$null` in PowerShell (must use `Invoke-NativeTool`)
  - new engine features not allowlisted in both `src/AppBridge.ps1` and `app/src-tauri/src/engine.rs`
  - unvalidated arguments, arguments on the command line instead of stdin, new Tauri plugins or capabilities
  - destructive UI actions without `ConfirmDialog`
  - anything touching release workflows or pinned public keys
  - telemetry, mirrors, unofficial downloads, activation tools
- Windows engine code must run on **Windows PowerShell 5.1** (no `??`, `?.`, ternary or `&&`).
- Svelte 5 runes only; use the tokens in `app/ui/src/styles.css`; plain English UI text.
- Before suggesting a PR is ready: Pester, `npm run check` (0 errors, 0 warnings), `npm run build`, and `cargo clippy -D warnings` must pass.
