# Third-Party Licenses & Redistribution Notice

**NexoraKit** itself is licensed under the [MIT License](LICENSE) (Copyright © 2026 NexoraOne Solution).

## Online (Lite) Mode

In Online mode, NexoraKit does **not** host, mirror, or redistribute third-party installers. Software is downloaded directly from Microsoft (`winget`), OS package managers (`apt`, `dnf`, `pacman`, `flatpak`, `brew`), or the respective software vendor's official domain. Each application remains subject to its own vendor license.

## Offline (Full Pack) Mode

Public NexoraKit Offline Packs (`NexoraKit-Offline-*.zip`) **only** bundle applications marked `"redistributable": true` in `catalog/apps.json` (open-source or explicitly redistributable licenses such as MIT, Apache-2.0, BSD-3-Clause, GPL-2.0/3.0, LGPL-2.1, MPL-2.0, and AGPL-3.0).

Proprietary freeware/shareware applications (such as Google Chrome, Zoom, Adobe Acrobat Reader, Discord, Steam, and AnyDesk) are marked `"redistributable": false` and are **excluded** from public offline packs.
- If a PC running an offline pack is connected to the internet, NexoraKit automatically falls back to installing non-bundled apps from their official vendor sources.
- Internal IT teams may run `tools/Build-OfflinePack.ps1 -IncludeNonRedistributable` on their own machines for private internal deployment in accordance with each vendor's EULA.
