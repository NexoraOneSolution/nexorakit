# Changelog

All notable changes to **NexoraKit** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Phase 10 (Standout Features): `src/modules/HealthSecurity.psm1` (PC Health Score 0-100, Fix All Safe Issues, Before/After comparison, Security Audit, and Hardware-Aware Driver Tool Recommendations).
- Phase 10: `src/modules/Journal.psm1` (Undo Timeline `journal.json` with date-based rollback) and `locales/en.json` i18n base.
- Phase 10: `src/modules/MoreTools.psm1` (App leftover scanner, Disk Analyzer with Recycle Bin deletion, DNS Switcher, Cloudflare Speed Test, Hosts viewer, Windows Update pause/resume, Explorer tweaks, and Weekly Maintenance Scheduler).
- Phase 10: `New-UnattendedAnswerFile` (`autounattend.xml` generator) in `UsbMaker.psm1`, `Export-TechnicianJobReportHtml` in `Report.psm1`, and `tests/Standout.Tests.ps1`.
- Phase 9: Opt-in, disabled-by-default remote management agent (`src/modules/CloudAgent.psm1`) with `nexorakit enroll <token>` / `nexorakit unenroll`, HMAC-SHA256 command verification, strict action allowlist, and `tests/CloudAgent.Tests.ps1`.
- Phase 9: Separate private `nexorakit-cloud` repository (`d:\AI\Antigravity IDE\projects\nexorakit-cloud`) with Cloudflare Worker, D1 schema, Cloudflare Access fleet dashboard, and Vitest tests.
- Phase 8: POSIX `sh` bootstrapper & engine (`get.sh`) for Linux (apt/dnf/pacman/flatpak, journal/cache cleanup, `zenity`/`whiptail`/TUI, `/opt/nexorakit`) and macOS (Homebrew prompt, `brew cleanup`, DNS flush, `osascript`, `/usr/local/nexorakit`), plus `-Json` streaming mode.
- Phase 8: Added `-Json` and `-Action` streaming event output to `src/Main.ps1` for Tauri integration.
- Phase 8: Tauri 2 cross-platform desktop app (`/app/src-tauri` Rust backend + `/app/ui` Svelte 5 TypeScript frontend with Ctrl+K palette, dark/light theme, strict capabilities, and `.github/workflows/tauri-release.yml`).
- Phase 7: GitHub Actions CI/CD (`.github/workflows/lint.yml`, `test.yml`, `release.yml`, `release-please.yml`, `update-catalog.yml`), `tools/Test-CatalogSchema.ps1`, and `tools/Update-Catalog.ps1`.
- Phase 7: Cloudflare Router Worker (`infra/nexorakit-router/`) for `nexorakit.nexoraonesolution.com` User-Agent routing (`PowerShell` -> `get.ps1`, `curl`/`Wget` -> `get.sh`, Browser -> GitHub Pages).
- Phase 7: Cloudflare Forms & Share-Code Worker (`infra/nexorakit-forms/`) for `nexorakit-forms.nexoraonesolution.com` with D1, R2 attachments, Turnstile, rate limiting, SMTP + Resend backup, admin CSV/status APIs, and `NXK-XXXX` 90-day preset share codes.
- Phase 7: GitHub Pages landing site (`docs/index.html`, `docs/contact.html`, `docs/CNAME`) with OS-detecting one-liner and dynamic contact form.
- Phase 6: `src/modules/Offline.psm1` (offline `packages\` + `offline-manifest.json` detection, SHA256 verification, silent offline install, and automatic online fallback for non-bundled apps).
- Phase 6: `tools/Build-OfflinePack.ps1` (full or per-preset `-Preset` offline zip builder respecting `redistributable: true`), `THIRD_PARTY_LICENSES.md`, and `tests/Offline.Tests.ps1`.
- Phase 6 (Workflow Hygiene): Initialized Git repository, added Windows Sandbox config (`tests/sandbox/NexoraKit.wsb`), `.github/ISSUE_TEMPLATE/*`, `.github/PULL_REQUEST_TEMPLATE.md`, `.github/CODEOWNERS`, and `.github/dependabot.yml`.
- Phase 5: `src/modules/WifiBackup.psm1` (AES-256-CBC + PBKDF2 encrypted `.nxkwifi` Wi-Fi profile backup/restore with immediate plaintext XML cleanup).
- Phase 5: `src/modules/Backup.psm1` (User files & settings backup via `robocopy`, bookmarks, `winget export`, drivers, wallpaper, `migration-manifest.json`, and Old-to-New PC Migration).
- Phase 5: `src/modules/UsbMaker.psm1` (Removable-USB-only Windows 10/11 install USB creator with typed disk-number confirmation, GPT+FAT32, and DISM `install.wim` > 4 GB splitting).
- Phase 5: Portable USB mode detection (`Test-PortableUsbMode`) and Extra Tools integration in both WPF GUI and `src/Main.ps1`, plus `tests/ExtraTools.Tests.ps1`.
- Phase 4: WPF Dark/Light GUI (`src/gui/MainWindow.xaml`, `src/gui/GuiApp.ps1`) with all 16 sidebar pages, background runspaces, live log panel, and confirmation dialogs.
- Phase 4: Permanent PC installation (`src/modules/SelfInstall.psm1`), Start Menu/Desktop shortcuts with `assets/nexorakit.ico`, `nexorakit` PATH command, Apps & Features registration, `Uninstall.ps1`, daily SHA256-verified auto-update check, and Inno Setup script (`installer/NexoraKit.iss`).
- Phase 4: Updated all primary URLs to `https://nexorakit.nexoraonesolution.com` (`nexorakit-dl.`, `nexorakit-forms.`, `nexorakit-cloud.`) and added `tests/SelfInstall.Tests.ps1`.
- Phase 3: `catalog/tweaks.json` and `src/modules/Tweaks.psm1` (Debloat, Privacy, Performance, Power Plans, Startup Apps, System Restore point creation, and `undo-state.json` rollback).
- Phase 3: `src/modules/Cleanup.psm1` (Temp, Windows Update cache, closed browser caches, Recycle Bin, Thumbnail cache, Prefetch, Delivery Optimization, DISM cleanup with MB freed reporting).
- Phase 3: `src/modules/Repair.psm1` (SFC, DISM RestoreHealth, Windows Update reset, Network reset, Store reset, Print Spooler fix, Search Index rebuild).
- Phase 3: `src/modules/Drivers.psm1` (`pnputil` backup/restore and optional driver updates), `src/modules/Licensing.psm1` (official-only status & key entry), and `src/modules/Report.psm1` (branded HTML system report + battery report).
- Phase 3: PC Tools & System Report menus and `-Tweaks` silent flag in `src/Main.ps1`, plus `tests/Tools.Tests.ps1`.
- Phase 2: `catalog/apps.json` with 101 free apps across 10 categories, including `officialDomain`, `publisher`, and `redistributable` metadata (Skype excluded; Signal included).
- Phase 2: 6 built-in presets (`basic`, `office`, `developer`, `gamer`, `it-technician`, `student`) in `catalog/presets/` plus custom JSON preset export/import.
- Phase 2: `src/modules/Install.psm1` install engine (`winget` -> `choco` -> verified direct vendor URL with `officialDomain` + SHA256/Authenticode checks, skip-installed, single retry, bulk `winget upgrade --all`).
- Phase 2: Interactive preset/category/search TUI and silent `-Preset` / `-Apps` execution in `src/Main.ps1` and `src/modules/UI.psm1`.
- Phase 2: `tests/Catalog.Tests.ps1` and `tests/Install.Tests.ps1` (22 passing Pester tests).
- Phase 1: Repository skeleton, MIT license, security policy, and README.
- Phase 1: `get.ps1` Windows bootstrapper with TLS 1.2+, UAC elevation, SHA256 bundle verification, and silent switch forwarding.
- Phase 1: `Start.cmd` launcher for local and offline execution.
- Phase 1: `Detect.psm1` OS, architecture, disk space, winget, and connectivity detection.
- Phase 1: `UI.psm1` branded console banner, colors, and interactive menu helpers.
- Phase 1: `Main.ps1` entry point with Auto-detect / manual OS selection and main toolkit menu.
