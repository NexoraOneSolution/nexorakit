## Summary
What this PR changes and why. `Closes #<issue>`

**Agent:** <!-- claude | antigravity | codex | copilot | gemini | owner -->

## Checklist (see AGENTS.md)
- [ ] Conventional Commit title (`feat(app):`, `fix(engine):`, `docs:`, `chore:`)
- [ ] Only files this issue needs; no other agent's branch touched
- [ ] Engine: `Invoke-Pester -Path .\tests` passes; native tools via `Invoke-NativeTool`; Windows PowerShell 5.1 syntax
- [ ] App: `npm run check` (0 errors / 0 warnings) and `npm run build` pass; `cargo clippy -D warnings` + `cargo test` pass
- [ ] New engine feature allowlisted in **both** `src/AppBridge.ps1` and `engine.rs`, with arguments validated
- [ ] Destructive actions use `ConfirmDialog`; changes are undoable
- [ ] No secrets, telemetry, mirrors or activation tools
- [ ] Screenshots attached for UI changes
- [ ] Hand-off note added to `D:\AI\Shared\memory\active_context.md`
