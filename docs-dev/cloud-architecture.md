# NexoraOne Kit Cloud: architecture and security design

Status: **draft for owner review** (issue #119). No cloud code is written until the owner approves this
document and answers the decisions in section 2. Later issues (#120 to #125) follow it.

## 1. What we are building

One web dashboard where a family, a repair shop or an IT team sees and looks after many PCs and phones
running NexoraOne Kit: health, alerts, inventory, a fixed list of remote actions, and when updates roll out.

**Goals**
- The desktop and Android apps stay free and work fully without an account. The cloud is opt-in per device.
- A device is only ever managed after someone with access to that device agrees (enrolment on the device).
- Remote actions are limited to the tools the apps already have (the AppBridge / engine allowlist).
  There is **never** a free-form command, shell, file browser or screen view.
- Minimal data: inventory and health only. No files, messages, passwords, browsing or personal content.
- Every action is recorded in an audit log the organisation can read and export.

**Not in scope**
- Remote desktop, file transfer, keylogging, location tracking or anything that works without the device
  user being able to see that the device is managed.
- Storing phone backups in the cloud (backups stay on the user's own devices; see the phone-to-PC backup).

## 2. Owner decisions (answered 7 December 2026)

| # | Decision | Owner's answer |
|---|---|---|
| D1 | Hosting | **Our own VPS** (not Cloudflare). Cloudflare stays in front only as DNS/proxy and DDoS shield. |
| D2 | Email for sign-in, resets and alerts | **Our own mail server** (SMTP with SPF, DKIM and DMARC on nexoraonesolution.com). |
| D3 | Sign-in | **Email or username plus password.** Passwords hashed with Argon2id; optional TOTP two-step verification (required for admins); lockout and rate limits; password reset by email. |
| D4 | Billing | **Our own self-hosted billing system, connected later.** Plans, trials and device limits are modelled in the database now; the biller will plug in through a signed webhook. |
| D5 | Data | **Our own database server.** PostgreSQL (we also run MySQL; PostgreSQL is chosen for row-level security and JSONB). Stored on our VPS. |
| D6 | Leaving management | **Only the account admin** can add or remove devices. Admins can **assign roles** to users (see 2.2). The device always shows "Managed by <organisation>" and what the organisation can do. |
| D7 | Retention | **Chosen by each customer, minimum 1 year.** The admin sets health-history and audit-log retention (1, 2, 3 or 5 years); deleted organisations are erased 30 days after deletion. |
| D8 | Plans | **No free plan.** A **14-day trial limited to 3 devices**, then a paid plan. |

### 2.1 What changes in the design

Where later sections mention Cloudflare services, read them as:

| Earlier text | Now |
|---|---|
| Workers (API) | **API service** on our VPS (container behind a reverse proxy with TLS) |
| D1 (SQL) | **PostgreSQL** on our database server, one schema, row-level security per organisation |
| Durable Objects (live connections) | **WebSocket hub** inside the API service (Redis pub/sub if we run more than one instance) |
| R2 (files, reports) | **Object storage on the VPS** (S3-compatible, for example MinIO) with encrypted backups |
| Cloudflare secrets | Secrets in the server's secret store / environment, never in the repository |
| Email service API | **Our SMTP server** (submission port with authentication) |

Unchanged: devices still hold their own ECDSA P-256 key, only allow-listed actions run, every action is signed by the cloud and written to the audit log, and managed updates decide only *when*, never *what*.

### 2.2 Roles (D6)

| Role | Can |
|---|---|
| Owner | Everything, including billing, deleting the organisation and transferring ownership. One per organisation. |
| Admin | Add and remove devices and users, assign roles, run any allow-listed action, set retention. |
| Technician | See devices and run low- and medium-risk actions on the device groups they are given. |
| Viewer | See devices, health and reports. No actions. |

Custom roles (pick permissions one by one) can follow later. Every role change is in the audit log.

### 2.3 Plans (D4, D8)

- Trial: 14 days, up to 3 devices, all features. After it ends, devices stay listed read-only until a plan is chosen.
- Paid plans: device-count tiers (names and prices set by the owner in #125).
- The database keeps `plans`, `subscriptions` and `invoices_ref` tables now; the self-hosted biller updates them through a signed webhook later.

## 3. Overview

```
 PCs (desktop app + engine)            Phones (Android app)
        |  outbound WebSocket (TLS)          |  outbound WebSocket / periodic check-in
        v                                    v
 +-------------------- Cloudflare ---------------------+
 |  Worker "nexorakit-cloud" (API + dashboard assets)  |
 |    /api/auth/*   /api/orgs/*   /api/devices/*       |
 |    /api/agent/*  (device endpoints, key-signed)     |
 |  Durable Object per device: live connection, queue  |
 |  D1: accounts, orgs, devices, actions, audit        |
 |  R2: health reports (HTML/PDF), audit exports       |
 +-----------------------------------------------------+
        ^
        |  HTTPS, session cookie, passkeys
   Web dashboard (browser)
```

Devices only make **outbound** connections; nothing listens on the device for the cloud.

## 4. Accounts and sign-in (#120)

- Sign-in by email one-time link (15 minutes, single use, bound to the browser that asked) and passkeys
  (WebAuthn). Passwords are not stored at all.
- Sessions: random 256-bit id in an `HttpOnly; Secure; SameSite=Lax` cookie, stored hashed in D1,
  14-day idle expiry, listed and revocable under "Your sessions".
- Owners and admins must add a passkey (second factor) before they can run high-risk actions.
- Desktop and Android apps never hold a user session; they are devices, not users (section 5).
- CSRF: all state-changing API calls need the `SameSite` cookie plus a per-session CSRF token header.

### Organisations and roles

| Role | See devices | Low-risk actions | High-risk actions | Approve | Manage people, billing |
|---|---|---|---|---|---|
| Owner | yes | yes | yes | yes | yes |
| Admin | yes | yes | yes | yes | people only |
| Technician | yes | yes | request only | no | no |
| Viewer | yes | no | no | no | no |

A personal account is an organisation with one owner.

## 5. Device enrolment and identity (#121)

**Key pair per device.** Each device makes its own ECDSA P-256 key pair when it enrols. P-256 works in
the Android Keystore on every supported Android version (8.0+), in Windows CNG, and in the Workers
WebCrypto API, so one scheme covers all three.
- Windows: key in the Microsoft Software Key Storage Provider, machine scope, non-exportable.
- Android: key in the Android Keystore (hardware-backed where the phone has it), non-exportable.
- The cloud stores only the **public** key. A database leak gives nobody the power to act as a device.

**Enrolment flow**
1. An admin clicks "Add device" and gets a one-time code (8 characters, 15 minutes, single use) and a QR.
2. On the device the user opens NexoraOne Kit > Cloud, enters or scans the code, sees the organisation name
   and the list of what it will be able to do, and confirms.
3. The device sends: code, public key, app version, OS, model, and the minimal inventory (section 9).
4. The cloud checks the code, creates the device, and returns its device id and the organisation name.
5. The app shows "Managed by <organisation>" from then on (Home on Android, title bar and About on desktop).

**Every device request is signed**: `METHOD \n path?query \n unix-time \n nonce \n SHA-256(body)`,
with a ±120 s window and single-use nonces, the same pattern as the phone-to-PC backup link.

**Revocation**: an admin can remove a device; the user can leave (D6). Either deletes the public key, so
the device's next request fails and the app returns to unmanaged mode.

**Replaces the current CloudAgent design.** `src/modules/CloudAgent.psm1` enrols by receiving a shared
`deviceSecret` from the server. That secret also sits in the server database, so a database leak could
impersonate devices or forge commands. It will be replaced by the key pair above; its action allowlist and
"off by default" behaviour are kept.

## 6. Live connection

- Each enrolled device keeps one outbound WebSocket to its own Durable Object (hibernating when idle, so an
  idle device costs almost nothing). If WebSockets are blocked, it checks in over HTTPS every 15 minutes.
- Android: no permanent connection (battery). The phone checks in with WorkManager every few hours and
  when the user opens the app; urgent actions use a high-priority push only if we later add FCM (not at
  launch).
- The Durable Object holds the device's online state and its queue of approved actions.

## 7. Remote actions with approval and audit (#123)

**Only allowlisted tools.** Each cloud action maps to one existing tool id with validated arguments, for
example `apps.update`, `cleanup.run`, `health.overview`, `drivers.scanUpdates`. The device checks the tool
id against its **own** compiled-in allowlist (engine `is_allowed_action` / `is_valid_engine_arg` on the
desktop) and refuses anything else, even if the cloud were compromised.

| Tier | Examples | Who can start | Approval |
|---|---|---|---|
| Read | health report, inventory refresh, installed apps | technician and up | none |
| Low | update apps, cleanup, flush DNS, restart a stuck print queue | technician and up | none; device shows a notice |
| High | install or remove apps, apply debloat/tweak presets, restart the PC, managed update now | admin and up (technician can request) | a second admin, or the device user on the device |

**Commands are signed by the cloud.** The cloud has its own signing key (ECDSA P-256) kept as a Workers
secret; its public key is pinned in the apps the same way as the release key. A device runs an action only
if the command carries a valid cloud signature, names this device id, is not expired (10 minutes) and has
not been seen before.

**Audit log**: who asked, who approved, which device, tool and arguments, when it ran and the result.
Append-only in D1 (no update or delete API), exportable as CSV/JSON by owners and admins.

## 8. Managed updates (#124)

The cloud only decides **when** a device updates, never **what** it installs. Devices still download the
official release from GitHub and verify it with the pinned release key (desktop updater signature, Android
APK certificate). A compromised cloud can therefore delay updates but never push a different binary.
- Rings: Pilot, Broad (and optional custom groups). Staged rollout by percentage with pause and resume.
- Update windows per group (for example nights or weekends) and "defer up to N days".

## 9. Data collected

| Data | Why | Kept |
|---|---|---|
| Device name, model, OS and version, app version | identify the device | while enrolled |
| CPU, RAM, disk sizes and health, battery health | health and alerts | 90 days of history |
| Security state (antivirus on, firewall, pending updates, screen lock on phones) | alerts | 90 days |
| Installed app names and versions (desktop) | updates and inventory | latest snapshot only |
| Action requests, approvals and results | audit | 1 year |

Never collected: files, documents, photos, messages, contacts, call logs, browsing, passwords, Wi-Fi keys,
location, screen content, keystrokes.

**Rights (GDPR and India DPDP Act 2023)**: export and delete per organisation and per device from the
dashboard; a person can ask us at info@nexoraonesolution.com. The privacy policy gets a Cloud section
before launch, and the dashboard shows it at sign-up.

## 10. Data model (D1, first cut)

```
users(id, email_hash, email_enc, created_at)
passkeys(id, user_id, credential_id, public_key, sign_count, created_at)
sessions(id_hash, user_id, csrf, created_at, last_seen_at, expires_at)
orgs(id, name, plan, created_at, deleted_at)
memberships(org_id, user_id, role)
enrol_codes(code_hash, org_id, created_by, expires_at, used_at)
devices(id, org_id, kind, name, model, os, app_version, public_key, enrolled_at, last_seen_at, ring)
health(device_id, at, json)            -- trimmed to 90 days
actions(id, org_id, device_id, tool, args_json, tier, requested_by, approved_by, status, created_at, finished_at, result_json)
audit(id, org_id, at, actor, event, device_id, details_json)   -- append-only
```

Email addresses are stored encrypted (AES-GCM, key in Workers secrets) with a hash for lookups.

## 11. Threat model

| Threat | Protection |
|---|---|
| Someone uses the cloud as spyware on another person's device | Enrolment needs the device in hand and the user's confirmation; "Managed by" is always visible; no screen, file, location or message access exists in the allowlist. |
| Cloud database leaked | Only device public keys, hashed session ids, encrypted emails. Leaked data cannot sign device requests or cloud commands. |
| Cloud fully compromised (code and secrets) | Devices still refuse non-allowlisted tools and unsigned binaries; worst case is misuse of allowlisted actions, limited by tiers and visible in the device's own local log. |
| Stolen admin session | Passkey step-up for high-risk actions; short sessions; session list and revoke; alerts on new sign-ins. |
| Rogue technician | Cannot run high-risk actions alone; everything audited. |
| Replay or tampering on the network | TLS, signed requests with time window and single-use nonces, signed commands bound to device id and expiry. |
| Enrolment code leaked | 15-minute single use; the device user still sees and confirms the organisation name. |
| Abuse and denial of service | Cloudflare rate limiting per IP, per account and per device; enrolment and sign-in endpoints have tight limits and Turnstile on sign-in. |

## 12. Build order and acceptance

1. **#119** this document approved (decisions D1 to D8 answered).
2. **#120** accounts: sign-in link, passkeys, sessions, orgs and roles; tests for session expiry and CSRF.
3. **#121** enrolment: key pairs on Windows and Android, signed requests, revoke; CloudAgent migrated.
4. **#122** dashboard: device list, health, alerts, inventory; works on phones too.
5. **#123** actions: tiers, approvals, cloud-signed commands, audit export.
6. **#124** managed updates: rings, staged rollout, windows.
7. **#125** plans and pricing page; billing provider after D4.

Each step ships behind a feature flag and is reviewed by Claude (security) before merge, as for the engine
bridge. Nothing is enabled for customers until 2, 3 and 5 are done and a security review is complete.
