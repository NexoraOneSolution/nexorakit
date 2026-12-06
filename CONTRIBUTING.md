# Contributing to NexoraOne Kit

Thanks for helping! Bug reports, app suggestions, translations and code are all welcome.
By taking part you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Ways to help

- **Report a bug** or **request a feature** with the [issue templates](https://github.com/NexoraOneSolution/nexorakit/issues/new/choose).
- **Suggest an app** for the catalog (it must be free and have an official download source).
- **Security problems:** do not open an issue; see [SECURITY.md](SECURITY.md).

## Making a change

1. Fork the repository and create a branch from `main`.
2. Keep the pull request small and focused, and add or update tests.
3. Use [Conventional Commits](https://www.conventionalcommits.org/) for the PR title (`feat: …`, `fix: …`, `docs: …`). release-please uses them for the changelog and version.
4. Make sure the checks below pass, then open a pull request and fill in the template.

Do not change `VERSION` or `CHANGELOG.md`, and do not create tags; releases are made by the maintainers.

## Checks by area

| Area | Run |
|---|---|
| PowerShell engine (`src/`) | `Invoke-Pester -Path .\tests` and `Invoke-ScriptAnalyzer -Path .\src -Recurse -Settings .\.PSScriptAnalyzerSettings.psd1` (zero warnings) |
| Catalog (`catalog/`) | `.\tools\Test-CatalogSchema.ps1` |
| Desktop app (`app/`) | `cd app/ui && npm ci && npm run build`, then `cd ../src-tauri && cargo test` |
| Android (`android/`) | `./gradlew :app:testDebugUnitTest :app:lintDebug` with JDK 17 |
| Website (`docs/`) | Open the pages locally; keep them working without JavaScript where possible |

## Rules

1. **PowerShell compatibility:** `.ps1` and `.psm1` files must work on Windows PowerShell 5.1 and PowerShell 7.
2. **No obfuscation:** never use encoded commands, obfuscation or antivirus-evasion techniques.
3. **Official sources only:** every catalog app needs an `officialDomain` matching the vendor's own domain. Never add mirrors, activation or licence-bypass tools, or modded APKs.
4. **Reversible changes:** every system tweak needs an undo action and must respect restore-point creation.
5. **Privacy:** no analytics or tracking. On Android, request a permission only when the feature that needs it starts, and explain why.
6. **Secrets:** never commit keys, passwords, tokens or keystores.

## Licence

Contributions are accepted under the project's [MIT License](LICENSE).
