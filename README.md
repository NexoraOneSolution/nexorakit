<div align="center">

<img src="docs/img/logo.png" alt="NexoraOne Kit" width="96" height="96">

# NexoraOne Kit

**Set up, speed up and fix your PC and phone, all in one free app.**

Windows · macOS · Linux · Android — Free · No ads · No tracking · Open source · by **NexoraOne Solution**

[![Release](https://img.shields.io/github/v/release/NexoraOneSolution/nexorakit?style=flat-square&color=FF3400)](https://github.com/NexoraOneSolution/nexorakit/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/NexoraOneSolution/nexorakit/total?style=flat-square)](https://github.com/NexoraOneSolution/nexorakit/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-black.svg?style=flat-square)](LICENSE)
[![Tests](https://img.shields.io/github/actions/workflow/status/NexoraOneSolution/nexorakit/test.yml?label=tests&style=flat-square)](https://github.com/NexoraOneSolution/nexorakit/actions/workflows/test.yml)
[![Android](https://img.shields.io/github/actions/workflow/status/NexoraOneSolution/nexorakit/android-ci.yml?label=android&style=flat-square)](https://github.com/NexoraOneSolution/nexorakit/actions/workflows/android-ci.yml)

[Website](https://nexorakit.nexoraonesolution.com) · [Download](https://github.com/NexoraOneSolution/nexorakit/releases/latest) · [Android app](https://nexorakit.nexoraonesolution.com/android.html) · [Support](https://nexorakit.nexoraonesolution.com/contact.html) · [Privacy](https://nexorakit.nexoraonesolution.com/privacy.html)

<img src="docs/img/app-dashboard.png" alt="NexoraOne Kit dashboard" width="860">

</div>

## Contents

- [Download](#download)
- [What it does](#what-it-does)
- [Command line (for IT pros)](#command-line-for-it-pros)
- [Is it safe?](#is-it-safe)
- [Release files](#release-files)
- [Build from source](#build-from-source)
- [Project layout](#project-layout)
- [Contributing, support and security](#contributing-support-and-security)
- [License](#license)

## Download

Desktop and Android ship together in every release.

| System | Get it |
|---|---|
| **Windows 10 / 11** | [`NexoraKit_<version>_x64-setup.exe`](https://github.com/NexoraOneSolution/nexorakit/releases/latest) (recommended) or `.msi` for managed deployment |
| **macOS** (Intel + Apple silicon) | [`NexoraKit_<version>_universal.dmg`](https://github.com/NexoraOneSolution/nexorakit/releases/latest) |
| **Linux** | [`.AppImage`, `.deb` or `.rpm`](https://github.com/NexoraOneSolution/nexorakit/releases/latest) |
| **Android 8.0+** | [`NexoraOneKit-android-<version>.apk`](https://nexorakit.nexoraonesolution.com/android.html) ([install guide](https://nexorakit.nexoraonesolution.com/android.html)) |

Both apps update themselves. Every update is signed by NexoraOne Solution and verified before it installs.

## What it does

### Desktop (Windows, macOS, Linux)

- **Dashboard:** live CPU, memory, disks, network, temperature and battery health, power modes, and a mini monitor that stays on top.
- **Install apps:** 100+ free apps from their official sources (winget, Homebrew, Flatpak, apt and more), a setup wizard and ready-made presets.
- **Updates:** update every installed app at once.
- **PC health, debloat & privacy, performance, repair & clean** (Windows): safe fixes with a restore point first; every change can be undone.
- **Backup & restore, USB maker, licensing** (Windows): encrypted Wi-Fi and driver backup, PC-to-PC migration, a bootable USB from official images, and genuine product-key entry.
- **Phone backup to this PC** (Windows): back up an Android phone straight onto the PC over Wi-Fi (scan a QR code) or a USB cable, and restore it later. The backup is encrypted on the phone first.
- **Replace or keep both:** when a backup already exists, the app asks; the old one is removed only after the new one is complete.
- **Opens instantly:** pages show the last results at once and refresh quietly in the background.

### Android

- **Checkup:** battery health and cycles, temperature, storage, memory and Android version.
- **Privacy and security check:** screen lock, security patch age, risky settings, and which apps can use your camera, microphone, location, contacts and SMS.
- **Hardware tests:** screen, touch, vibration, speaker, microphone, flashlight, camera, proximity, GPS, Bluetooth, NFC, SIM, with a shareable report.
- **Storage cleaner:** find large media and duplicate photos, scan a folder you choose for old downloads, APKs and empty folders, and review app sizes. Scans keep running when you switch tabs and the last results show at once. Android does not allow clearing another app's cache.
- **Encrypted backup and restore:** media, contacts, calendar, SMS, call log and the app list, saved on the phone or straight to your PC (Wi-Fi or USB cable). If a backup already exists, you choose to replace it or keep both.
- **Phone-to-phone transfer** over local Wi-Fi with a QR code, encrypted end to end.
- **Apps not on Google Play:** Termux, F-Droid apps, NewPipe and more, from official sources only.

> NexoraOne Kit never includes or downloads activation tools, cracks or modded apps. It only shows activation status and accepts your own genuine key.

## Command line (for IT pros)

The same engine runs without installing anything, from any terminal, a USB stick or offline.

```powershell
# Windows (PowerShell as Administrator)
irm https://nexorakit.nexoraonesolution.com | iex
```

```sh
# Linux / macOS
curl -fsSL https://nexorakit.nexoraonesolution.com | sh
```

If the website is unreachable, use the copy on GitHub: `irm https://raw.githubusercontent.com/NexoraOneSolution/nexorakit/main/get.ps1 | iex`.

Silent and unattended use:

```powershell
# Install the Office preset silently
& ([scriptblock]::Create((irm https://nexorakit.nexoraonesolution.com))) -Preset Office -Silent

# Install specific apps by catalog id
& ([scriptblock]::Create((irm https://nexorakit.nexoraonesolution.com))) -Apps "7zip,vscode,git" -Silent

# Apply a JSON list of tweak ids
& ([scriptblock]::Create((irm https://nexorakit.nexoraonesolution.com))) -Tweaks "tweaks.json" -Silent
```

**Offline:** build an offline pack with `tools/Build-OfflinePack.ps1`, copy it to the PC, extract it and run `Start.cmd` as Administrator.

**Fleet management (optional):** off by default. An administrator can enroll a PC with `nexorakit enroll <token>`; it then polls `nexorakit-cloud.nexoraonesolution.com` over HTTPS for signed, allow-listed tasks only.

## Is it safe?

- **Open source and readable:** no obfuscation, no encoded commands, no antivirus-evasion tricks.
- **Official sources only:** apps come from winget, OS package managers or the vendor's own domain, checked in CI (`officialDomain`).
- **Signed releases:** Windows installers are code-signed ([policy](https://nexorakit.nexoraonesolution.com/code-signing.html)), `SHA256SUMS` is signed, the desktop updater checks a minisign signature, and the Android APK is checked against a pinned certificate.
- **No telemetry:** no analytics, ads or accounts. See the [privacy policy](https://nexorakit.nexoraonesolution.com/privacy.html).
- **Reversible:** a restore point is created before Windows changes, and every tweak has an undo.

## Release files

| File | What it is |
|---|---|
| `NexoraKit_*_x64-setup.exe` | Windows installer (recommended) |
| `NexoraKit_*_x64_en-US.msi` | Windows MSI for Intune / GPO deployment |
| `NexoraKit_*_universal.dmg` | macOS disk image (Apple silicon + Intel) |
| `NexoraKit_*_amd64.AppImage` | Any Linux distro, portable (`chmod +x` and run) |
| `NexoraKit_*_amd64.deb` | Debian, Ubuntu, Mint, Pop!_OS (`sudo apt install ./file.deb`) |
| `NexoraKit-*.x86_64.rpm` | Fedora, RHEL, Rocky, AlmaLinux (`sudo dnf install ./file.rpm`) |
| `NexoraOneKit-android-*.apk` (+ `.apk.sha256`) | Android app and its checksum |
| `NexoraKit-*.zip`, `get.ps1`, `get.sh` | Command-line engine and bootstrappers |
| `SHA256SUMS` (+ `.sig`) | Signed checksums for the scripts and bundles |
| `latest.json`, `*.sig`, `*.app.tar.gz` | Signed files used by the desktop auto-updater |

**Check the Android APK:** `apksigner verify --print-certs NexoraOneKit-android-<version>.apk` must show the SHA-256 digest in [`android/signing-cert.sha256`](android/signing-cert.sha256).

## Build from source

**Desktop app** (`app/`: Tauri 2, Rust, Svelte 5, TypeScript):

```sh
cd app/ui && npm ci && npm run build
cd ../src-tauri && cargo test && cargo tauri build
```

**Android app** (`android/`: Kotlin, Jetpack Compose; needs JDK 17 and Android SDK 35):

```sh
cd android
./gradlew :app:testDebugUnitTest :app:lintDebug :app:assembleDebug
```

**Engine tests** (PowerShell 5.1 and 7):

```powershell
Invoke-Pester -Path .\tests
Invoke-ScriptAnalyzer -Path .\src -Recurse -Settings .\.PSScriptAnalyzerSettings.psd1
.\tools\Test-CatalogSchema.ps1
```

You can also try it in Windows Sandbox with `tests\sandbox\NexoraKit.wsb`.

## Project layout

| Path | What |
|---|---|
| `src/` | PowerShell engine (`Main.ps1`, modules) used by the app and the command line |
| `app/` | Desktop app: `src-tauri/` (Rust) and `ui/` (Svelte) |
| `android/` | Android app ([README](android/README.md)) |
| `catalog/` | App catalog (`apps.json`) and presets |
| `docs/` | Website (GitHub Pages): home, Android, privacy, terms, contact |
| `infra/` | Cloudflare Workers: command-line router and contact form |
| `tests/`, `tools/` | Pester tests, release and maintenance scripts |
| `.github/workflows/` | CI, release-please, signed desktop and Android releases |

**How releases work:** commits follow [Conventional Commits](https://www.conventionalcommits.org/). release-please opens a release PR; merging it tags `vX.Y.Z`, which builds and signs the desktop installers, the engine bundle and the Android APK into one GitHub release. See [CHANGELOG.md](CHANGELOG.md).

## Contributing, support and security

- **Contributing:** see [CONTRIBUTING.md](CONTRIBUTING.md) and the [Code of Conduct](CODE_OF_CONDUCT.md).
- **Help:** see [SUPPORT.md](SUPPORT.md), the [FAQ](https://nexorakit.nexoraonesolution.com/#faq) or the [contact form](https://nexorakit.nexoraonesolution.com/contact.html).
- **Security issues:** please report privately; see [SECURITY.md](SECURITY.md).
- **Business:** custom presets, branded builds and remote management from NexoraOne Solution: [info@nexoraonesolution.com](mailto:info@nexoraonesolution.com).

## License

[MIT](LICENSE) © 2026 NexoraOne Solution. Third-party licences: [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md). Names and logo: [TRADEMARKS.md](TRADEMARKS.md). Use of the apps and website: [terms](https://nexorakit.nexoraonesolution.com/terms.html) and [privacy policy](https://nexorakit.nexoraonesolution.com/privacy.html).

Provided **as is**, without warranty. Third-party software is downloaded from its official vendors under their own licences. "NexoraOne" and the logo are names of NexoraOne Solution; please rename modified versions you publish.
