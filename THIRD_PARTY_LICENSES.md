# Third-Party Licenses & Redistribution Notice

**NexoraOne Kit** itself is licensed under the [MIT License](LICENSE) (Copyright © 2026 NexoraOne Solution).
The names and logo are covered by the [trademark policy](TRADEMARKS.md), not by the MIT License.

## Open-source components built into the apps

The apps include these libraries, each under its own licence (full texts ship with the packages):

| Component | Used in | Licence |
|---|---|---|
| Tauri, tauri-plugin-* | Desktop app shell | MIT or Apache-2.0 |
| Svelte, Vite | Desktop user interface | MIT |
| qrcode-generator (Kazuhiko Arase) | QR code for phone backup on the desktop | MIT |
| sysinfo, starship-battery | Desktop system monitor | MIT / ISC |
| serde, serde_json, sha2, getrandom | Desktop app (data, checksums, keys) | MIT or Apache-2.0 |
| AndroidX, Jetpack Compose, Material 3, Biometric | Android app | Apache-2.0 |
| Kotlin standard library | Android app | Apache-2.0 |
| CameraX, ZXing core | Android QR scanner | Apache-2.0 |

## Apps installed from the catalogs

Apps in the desktop and Android catalogs are not part of NexoraOne Kit. They are downloaded from their
official source when you choose them, unmodified, and remain under their own licences and trademarks
(for example NectarLink is GPL-3.0-or-later and made by the NectarLink contributors).

## Online (Lite) Mode

In Online mode, NexoraKit does **not** host, mirror, or redistribute third-party installers. Software is downloaded directly from Microsoft (`winget`), OS package managers (`apt`, `dnf`, `pacman`, `flatpak`, `brew`), or the respective software vendor's official domain. Each application remains subject to its own vendor license.

## Offline (Full Pack) Mode

Public NexoraKit Offline Packs (`NexoraKit-Offline-*.zip`) **only** bundle applications marked `"redistributable": true` in `catalog/apps.json` (open-source or explicitly redistributable licenses such as MIT, Apache-2.0, BSD-3-Clause, GPL-2.0/3.0, LGPL-2.1, MPL-2.0, and AGPL-3.0).

Proprietary freeware/shareware applications (such as Google Chrome, Zoom, Adobe Acrobat Reader, Discord, Steam, and AnyDesk) are marked `"redistributable": false` and are **excluded** from public offline packs.
- If a PC running an offline pack is connected to the internet, NexoraKit automatically falls back to installing non-bundled apps from their official vendor sources.
- Internal IT teams may run `tools/Build-OfflinePack.ps1 -IncludeNonRedistributable` on their own machines for private internal deployment in accordance with each vendor's EULA.
