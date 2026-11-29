# Contributing to NexoraKit

Thank you for helping improve **NexoraKit**!

## Guidelines

1. **PowerShell compatibility**: All `.ps1` and `.psm1` files must work on **Windows PowerShell 5.1+** and **PowerShell 7+**.
2. **Code quality**: Scripts must pass `PSScriptAnalyzer` with zero warnings and Pester tests must pass.
3. **No obfuscation**: Never use encoded commands, obfuscation, or AV-evasion techniques.
4. **Official sources only**: Any app added to `catalog/apps.json` must include `officialDomain` matching the vendor's own domain. Never use third-party mirrors or unofficial activation tools.
5. **Reversibility**: Every system tweak must have an Undo action and respect System Restore point creation.

## Submitting Changes

1. Fork the repository and create a feature branch.
2. Test your changes locally (`Invoke-Pester` and `Invoke-ScriptAnalyzer`).
3. Open a pull request against `main` with a clear description of what changed and why.
