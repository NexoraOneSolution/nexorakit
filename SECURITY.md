# Security policy

## Supported versions

Only the **latest release** of NexoraOne Kit (desktop, command-line engine and Android app) receives security fixes. Both apps update themselves, so please stay on the latest version.

## Reporting a vulnerability

Please report security problems **privately**. Do not open a public issue with exploit details.

1. Preferred: open a private advisory at <https://github.com/NexoraOneSolution/nexorakit/security/advisories/new>.
2. Or email **info@nexoraonesolution.com** with the subject "Security".

Include the affected version and platform, steps to reproduce, and the impact you see. Also report compromised or wrong catalog URLs, checksum mismatches, and any file that claims to be signed by us but looks wrong.

**What to expect:** we acknowledge reports within 3 working days, give a first assessment within 10 working days, and aim to release a fix for confirmed high-severity issues within 30 days. We credit reporters in the release notes unless you ask us not to. Please give us a reasonable time to fix the issue before disclosing it. Good-faith research that respects users' privacy and data is welcome; please do not test against other people's devices or our servers' availability.

Machine-readable contact: <https://nexorakit.nexoraonesolution.com/.well-known/security.txt>

## How releases are protected

- **Windows installers** are code-signed through SignPath Foundation ([policy](https://nexorakit.nexoraonesolution.com/code-signing.html)).
- **Desktop auto-updates** are signed with NexoraOne Solution's minisign key and verified before install.
- **Command-line bundles** are listed in a signed `SHA256SUMS`; `get.ps1` and `get.sh` verify them.
- **Android APKs** are signed with NexoraOne Solution's release key. Its SHA-256 certificate digest is
  `add8f350b8e6bbd4f29d25dfc02fbc85cd73984241e55e88b847689b2efc8b9b`
  (also in [`android/signing-cert.sha256`](android/signing-cert.sha256)). The release workflow refuses to publish an APK signed with any other key, and the app only installs updates signed with the same key.
- All release files are built by GitHub Actions from this public repository. Nothing built on a personal computer is published.

## How the apps check they are the official build

- **Desktop:** the SHA-256 of every bundled engine script and catalog file is compiled into the signed app at build time. Before every task the app compares the files on disk with that list and refuses to run if any file was changed, removed or added. On Windows, Settings > About also shows whether the app's own executable has a valid code signature and who signed it.
- **Android:** the release certificate fingerprint is compiled into the app. The app compares its own signature with it and shows a warning on the Home screen if it was re-signed (modified). Updates are installed only if they match the published SHA-256 and are signed with that same pinned key.
- **No man-in-the-middle:** all downloads use HTTPS. The Android app refuses plain HTTP, trusts only the phone's built-in certificate authorities (not user-added ones), and only follows update links to GitHub's own hosts. Even if a connection were intercepted, a changed file would fail the signature and checksum checks above.

## Security principles

- **No obfuscation:** all scripts are plain, readable PowerShell, shell, Rust, TypeScript and Kotlin.
- **Official sources only:** apps come from winget, OS package managers or the vendor's own domain (`officialDomain`, checked in CI). No mirrors, cracks, activation tools or modded APKs.
- **No telemetry:** no analytics, ads or accounts. See the [privacy policy](https://nexorakit.nexoraonesolution.com/privacy.html).
- **Least privilege:** the Android app asks for each permission only when the feature that needs it starts.
