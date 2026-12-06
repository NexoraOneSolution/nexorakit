<div align="center">

<img src="docs/img/logo.png" alt="NexoraOne Kit" width="96" height="96">

# NexoraOne Kit

**Set up, speed up and fix your PC, all in one app.**

Free · No ads · No tracking · Open source · by **NexoraOne Solution**

[![Release](https://img.shields.io/github/v/release/NexoraOneSolution/nexorakit?style=flat-square&color=FF3400)](https://github.com/NexoraOneSolution/nexorakit/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/NexoraOneSolution/nexorakit/total?style=flat-square)](https://github.com/NexoraOneSolution/nexorakit/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-black.svg?style=flat-square)](LICENSE)
[![CI](https://img.shields.io/github/actions/workflow/status/NexoraOneSolution/nexorakit/test.yml?label=CI&style=flat-square)](https://github.com/NexoraOneSolution/nexorakit/actions)

[Website](https://nexorakit.nexoraonesolution.com) · [Download](https://github.com/NexoraOneSolution/nexorakit/releases/latest) · [Contact & support](https://nexorakit.nexoraonesolution.com/contact.html) · [Report an issue](https://github.com/NexoraOneSolution/nexorakit/issues)

<img src="docs/img/app-dashboard.png" alt="NexoraOne Kit dashboard" width="860">

</div>

## Download

| System | Installer |
|---|---|
| **Windows 10 / 11** | [`NexoraKit_x64-setup.exe`](https://github.com/NexoraOneSolution/nexorakit/releases/latest) (recommended) or `.msi` for managed deployment |
| **macOS** (Intel + Apple Silicon) | [`NexoraKit_universal.dmg`](https://github.com/NexoraOneSolution/nexorakit/releases/latest) |
| **Linux** | [`.AppImage`, `.deb` or `.rpm`](https://github.com/NexoraOneSolution/nexorakit/releases/latest) |
| **Android 8+** | [Signed APK](https://github.com/NexoraOneSolution/nexorakit/releases/latest) |

The app updates itself. Every update is signed by NexoraOne Solution and verified before it installs.

## What it does

- **Dashboard:** live CPU, memory, disks, network, temperature and battery health, 4 power modes, and a mini monitor that stays on top.
- **Install apps:** 100+ free apps from their official sources (winget, Homebrew, Flatpak, apt…), a setup wizard and ready-made sets.
- **Updates:** update every installed app at once.
- **PC health, Debloat & privacy, Performance, Repair & clean:** safe one-click fixes; a restore point first, and every change can be undone.
- **Backup & restore, USB maker, Licensing:** encrypted Wi-Fi and driver backup, PC-to-PC migration, a bootable Windows USB from Microsoft's ISO, and genuine product-key entry.
- **Android app:** phone diagnostics, a storage cleaner for large files and duplicate photos, and an app catalog for official app sources.
- **Your way:** choose the start page, turn off pages you don't need, light or dark theme.

> NexoraOne Kit never includes or downloads activation tools. It only shows activation status and accepts your own genuine key.

---

## Command line (for IT pros)

The same engine also runs without installing anything, from any terminal, a USB stick or fully offline.


### Windows (Run PowerShell as Administrator)

```powershell
irm https://nexorakit.nexoraonesolution.com | iex
```

Fallback (direct GitHub raw):

```powershell
irm https://raw.githubusercontent.com/NexoraOneSolution/nexorakit/main/get.ps1 | iex
```

### Linux / macOS

```sh
curl -fsSL https://nexorakit.nexoraonesolution.com | sh
```

### Native Desktop App (Windows, Linux & macOS)

Download the native installer for your OS from [GitHub Releases](https://github.com/NexoraOneSolution/nexorakit/releases) by matching the file extension:

#### Windows
| File Name / Extension | What It Is |
| --- | --- |
| `NexoraKit_*_x64-setup.exe` | **Windows Installer** (recommended — double-click to install the native desktop app) |
| `NexoraKit_*_x64_en-US.msi` | **Windows MSI Installer** (for enterprise / Intune / GPO deployment) |
| `NexoraKit-*.zip` | **Windows Lite Script Bundle** (~85 KB — used by `get.ps1` or `Start.cmd`, no install needed) |
| `get.ps1` | **Windows One-Liner Bootstrapper** |

#### macOS
| File Name / Extension | What It Is |
| --- | --- |
| `NexoraKit_*_universal.dmg` | **macOS Disk Image** (Apple Silicon M1–M4 + Intel — open and drag to Applications) |
| `NexoraKit.app.tar.gz` | **macOS Auto-Updater Bundle** (used internally by the Tauri updater) |

#### Linux
| File Name / Extension | What It Is |
| --- | --- |
| `NexoraKit_*_amd64.deb` | **Ubuntu / Debian / Linux Mint / Pop!_OS** (`sudo apt install ./NexoraKit_*.deb`) |
| `NexoraKit-*.x86_64.rpm` | **Fedora / RHEL / Rocky / AlmaLinux** (`sudo dnf install ./NexoraKit-*.rpm`) |
| `NexoraKit_*_amd64.AppImage` | **Any Linux distro** (portable single file: `chmod +x` and run) |

#### Security / Verification Files (All Systems)
| File Name | What It Is |
| --- | --- |
| `SHA256SUMS` | Checksums used by `get.ps1` to verify downloads haven't been tampered with |
| `latest.json` / `*.sig` | Signed manifest files used by the desktop app's built-in auto-updater |

### Offline Mode

Download the self-contained offline pack from [nexorakit-dl.nexoraonesolution.com](https://nexorakit-dl.nexoraonesolution.com/offline/latest.json), extract the zip, and run `Start.cmd` as Administrator. No internet connection is required.

---

## Features

| Feature | Description |
| --- | --- |
| **App Installer** | 101 free apps installed silently via `winget`, `choco`, `brew`, `apt`/`dnf`/`pacman`/`flatpak`, or verified official vendor URLs. |
| **6 Built-in Presets** | **Basic PC**, **Office PC**, **Developer**, **Gamer**, **IT Technician**, **Student** + custom JSON & `NXK-XXXX` share codes. |
| **Health & Security** | PC Health Score (0–100), "Fix All Safe Issues", Before/After snapshots, Security Audit (Defender, Firewall, BitLocker, Secure Boot, TPM, SMBv1), and hardware-aware driver tool suggestions. |
| **Debloat & Privacy** | Remove preinstalled Appx bloatware (Store/Calculator/Photos/Terminal protected), disable Start ads, Copilot/Recall, Bing search, telemetry, and camera/mic access — all with **Undo**. |
| **Cleanup & Repair** | Clean user/Windows temp, WU cache, closed browser caches, Recycle Bin, and DISM store; run SFC, DISM, WU reset, network reset, Store reset, spooler, and search rebuild. |
| **Undo Timeline** | Local `journal.json` records every change with date-based rollback + System Restore point creation. |
| **Extra Technician Tools** | AES-256 encrypted Wi-Fi backup (`.nxkwifi`), user files & PC migration (`robocopy`), removable-USB-only Windows ISO creator (`autounattend.xml` + `install.wim` splitting), and Disk Analyzer. |
| **System & Job Reports** | Branded HTML hardware/SMART/battery reports + printable Technician Service Job Reports. |
| **Offline Mode** | Build full or per-preset offline packs (`tools/Build-OfflinePack.ps1`) with SHA256 verification and automatic online fallback. |
| **Opt-in Fleet Cloud** | Disabled by default (`nexorakit enroll <token>`). Polls `nexorakit-cloud.nexoraonesolution.com` over HTTPS with HMAC-signed allowlisted actions only. |

---

## Silent & Unattended Usage

```powershell
# Install the Office PC preset silently
& ([scriptblock]::Create((irm https://nexorakit.nexoraonesolution.com))) -Preset Office -Silent

# Install specific apps by catalog ID
& ([scriptblock]::Create((irm https://nexorakit.nexoraonesolution.com))) -Apps "7zip,vscode,git" -Silent

# Apply a JSON list of tweak IDs silently
& ([scriptblock]::Create((irm https://nexorakit.nexoraonesolution.com))) -Tweaks "tweaks.json" -Silent

# Stream JSON progress events (used by the Tauri 2 desktop app)
.\src\Main.ps1 -Json -Action detect
```

---

## Building the Native Desktop App Locally

The cross-platform desktop app lives in `/app` (**Tauri 2 + Rust + Svelte 5 + TypeScript**):

```sh
cd app/ui
npm install
npm run build

cd ../src-tauri
cargo test
cargo tauri build
```

GitHub Actions (`.github/workflows/tauri-release.yml`) automatically builds and publishes Windows, Linux, and macOS bundles whenever a `v*` tag is pushed.

---

## Testing & Verification

```powershell
# Run all 52 Pester unit & integration tests
Invoke-Pester -Path .\tests

# Validate catalog/apps.json schema and officialDomain enforcement
.\tools\Test-CatalogSchema.ps1

# Test cleanly in Windows Sandbox
# Open .\tests\sandbox\NexoraKit.wsb
```

---

## Is It Safe?

- **100% Open Source & Readable**: Zero obfuscation, zero encoded PowerShell commands, and zero AV-evasion tricks.
- **Official Sources Only**: Uses `winget`, native OS package managers, or direct vendor domains verified by `officialDomain` in CI.
- **Verified Downloads**: Release bundles and direct installers are checked with SHA256 (or Authenticode publisher signature).
- **No Telemetry**: Zero tracking or analytics by default.
- **Reversible Tweaks**: Creates a Windows System Restore point before applying tweaks, and every tweak includes an Undo action.

---

## License & Disclaimer

- **License**: [MIT License](LICENSE) — Copyright (c) 2026 NexoraOne Solution
- **Third-Party Licenses**: See [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)
- **Security Policy**: See [SECURITY.md](SECURITY.md)

NexoraKit is provided **"as-is"**, without warranty of any kind. It does **not** include, download, or support any unofficial Windows or Office activation, KMS emulation, or license-bypass tools. All third-party software is downloaded directly from its official vendors under their respective licenses.
