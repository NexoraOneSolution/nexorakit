<div align="center">

```
 _   _                             _  ___ _   
| \ | | _____  _____  _ __ __ _   | |/ (_) |_ 
|  \| |/ _ \ \/ / _ \| '__/ _` |  | ' /| | __|
| |\  |  __/>  < (_) | | | (_| |  | . \| | |_ 
|_| \_|\___/_/\_\___/|_|  \__,_|  |_|\_\_|\__|
```

**NexoraKit — Free All-in-One PC Setup Toolkit by NexoraOne Solution**

*One command. Every app. Clean PC.*

[![Release](https://img.shields.io/github/v/release/NexoraOneSolution/nexorakit?style=flat-square)](https://github.com/NexoraOneSolution/nexorakit/releases)
[![Downloads](https://img.shields.io/github/downloads/NexoraOneSolution/nexorakit/total?style=flat-square)](https://github.com/NexoraOneSolution/nexorakit/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg?style=flat-square)](LICENSE)
[![CI](https://img.shields.io/github/actions/workflow/status/NexoraOneSolution/nexorakit/test.yml?label=CI&style=flat-square)](https://github.com/NexoraOneSolution/nexorakit/actions)

[Website](https://nexorakit.nexoraonesolution.com) · [Support](mailto:nexorakit-support@nexoraonesolution.com) · [Contact Form](https://nexorakit.nexoraonesolution.com/contact) · [Report Issue](https://github.com/NexoraOneSolution/nexorakit/issues)

</div>

---

NexoraKit is a free, open-source, one-line installer and PC maintenance toolkit for Windows (with Linux and macOS app install support). Pick a preset or individual apps, install everything silently from official vendor sources, and clean, debloat, or repair your PC — online or completely offline.

## Quick Start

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

### Offline Mode

Download the offline pack from [nexorakit-dl.nexoraonesolution.com](https://nexorakit-dl.nexoraonesolution.com/offline/latest.json), extract the zip, and run `Start.cmd` as Administrator. No internet connection is required.

---

## Features

| Feature | Description |
| --- | --- |
| **App Installer** | ~80 popular free apps installed silently via `winget`, `choco`, or verified official vendor URLs (`brew` on macOS; `apt`/`dnf`/`pacman`/`flatpak` on Linux). |
| **Presets** | Ready-made profiles: **Basic PC**, **Office PC**, **Developer**, **Gamer**, **IT Technician**, and custom JSON presets. |
| **Debloat** | Remove selected preinstalled Appx apps, disable consumer ads, Start suggestions, and lock screen tips. |
| **Cleanup** | Clean user/Windows temp, Windows Update cache, browser caches, Recycle Bin, thumbnails, and DISM component store, showing space freed. |
| **Repair** | Run `sfc /scannow`, `DISM /RestoreHealth`, Windows Update reset, network stack reset, and Microsoft Store reset. |
| **Privacy** | Toggle telemetry, advertising ID, activity history, Bing in Search, and Copilot/Recall — each with an Undo option. |
| **System Report** | Inspect CPU, RAM, disk SMART health, battery, drivers, and read-only Windows license status (`slmgr /dli`), exported to HTML. |
| **Extra Tools** | Encrypted Wi-Fi password backup, user files & PC migration pack, Windows Install USB maker, and Portable USB mode. |
| **Offline Mode** | Build a self-contained zip with `Build-OfflinePack.ps1` for air-gapped or slow-network deployments. |

---

## Screenshots

> *Screenshots will be added once the console TUI and WPF GUI phases are complete.*

---

## Silent & Unattended Usage

Pass switches directly to the bootstrapper for automated deployments:

```powershell
# Install the Office PC preset silently without prompts
& ([scriptblock]::Create((irm https://get.nexoraonesolution.com))) -Preset Office -Silent

# Install specific apps by catalog ID
& ([scriptblock]::Create((irm https://get.nexoraonesolution.com))) -Apps "7zip,vscode,git" -Silent

# Apply a JSON list of tweak IDs silently
& ([scriptblock]::Create((irm https://get.nexoraonesolution.com))) -Tweaks "tweaks.json" -Silent

# Launch the optional WPF dark-theme GUI
& ([scriptblock]::Create((irm https://get.nexoraonesolution.com))) -GUI
```

---

## App Catalog

All apps live in `catalog/apps.json`. Every entry specifies its `officialDomain` and package IDs or verified direct download metadata:

```json
{
  "id": "7zip",
  "name": "7-Zip",
  "category": "Utilities",
  "description": "Free file archiver with high compression ratio",
  "homepage": "https://www.7-zip.org/",
  "officialDomain": "7-zip.org",
  "publisher": "Igor Pavlov",
  "license": "LGPL-2.1",
  "redistributable": true,
  "os": ["windows"],
  "winget": "7zip.7zip",
  "choco": "7zip",
  "direct": {
    "url": "https://www.7-zip.org/a/7z2409-x64.exe",
    "sha256": "...",
    "silentArgs": "/S"
  }
}
```

CI verifies that every direct URL's host matches `officialDomain` and rejects third-party mirrors.

---

## Is It Safe?

- **100% Open Source & Readable**: Zero obfuscation, zero encoded PowerShell commands, and zero AV-evasion tricks.
- **Official Sources Only**: Uses `winget` (Microsoft), native OS package managers, or direct vendor domains.
- **Verified Downloads**: Release bundles and direct installers are checked with SHA256 (or Authenticode publisher signature when SHA256 is not published by the vendor).
- **No Telemetry**: Zero tracking or analytics by default.
- **Reversible Tweaks**: Creates a Windows System Restore point before applying tweaks, and every tweak includes an Undo option.

---

## FAQ

<details>
<summary><strong>Why did Windows Defender / SmartScreen show a warning?</strong></summary>

New or unsigned scripts downloaded from the internet can trigger SmartScreen heuristics. All NexoraKit scripts are plain text and inspectable on GitHub, and releases are SHA256-verified (with Authenticode signing supported in CI).
</details>

<details>
<summary><strong>What if winget is missing on my PC?</strong></summary>

NexoraKit detects if `winget` is missing and can install Microsoft's official App Installer package automatically, or fall back to Chocolatey / verified direct vendor downloads.
</details>

<details>
<summary><strong>Does it work behind a corporate proxy?</strong></summary>

Yes, `get.ps1` and `Main.ps1` respect Windows system proxy settings and TLS 1.2+. For air-gapped networks, use the Offline Pack.
</details>

<details>
<summary><strong>How do I undo a tweak or uninstall an app?</strong></summary>

Every tweak in the PC Tools menu has a built-in **Undo** action, and a System Restore point is created before any system modification. Apps can be uninstalled via Windows Settings or `winget uninstall <id>`.
</details>

---

## Contributing, Security & License

- **Contributing**: See [CONTRIBUTING.md](CONTRIBUTING.md)
- **Security Policy**: See [SECURITY.md](SECURITY.md)
- **License**: [MIT License](LICENSE) — Copyright (c) 2026 NexoraOne Solution
- **Third-Party Licenses**: See [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)

Made by **NexoraOne Solution** · [https://nexoraonesolution.com](https://nexoraonesolution.com)

---

## Disclaimer

NexoraKit is provided **"as-is"**, without warranty of any kind. It does **not** include, download, or support any unofficial Windows or Office activation, KMS emulation, or license-bypass tools. All third-party software is downloaded directly from its official vendors and remains subject to each vendor's respective license terms.
