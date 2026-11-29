# Security Policy

## Supported Versions

Only the latest release of **NexoraKit** is supported with security updates and catalog hash updates.

## Reporting a Vulnerability

If you discover a security vulnerability, malicious or compromised catalog URL, or hash mismatch in NexoraKit:

1. **Do not** open a public GitHub issue with exploit details.
2. Contact NexoraOne Solution via [https://nexoraonesolution.com](https://nexoraonesolution.com) or open a private GitHub Security Advisory at [https://github.com/NexoraOneSolution/nexorakit/security/advisories](https://github.com/NexoraOneSolution/nexorakit/security/advisories).
3. Include steps to reproduce, the affected version, and any relevant logs.

## Security Guarantees

- **No obfuscation**: All scripts are plain, readable PowerShell and POSIX shell.
- **Official sources only**: Packages are installed via `winget`, `brew`, native Linux package managers, or direct vendor URLs verified by `officialDomain` in CI.
- **Integrity verification**: Release bundles and direct downloads are verified via SHA256 (or Authenticode signature where the vendor does not publish a SHA256).
- **No telemetry**: NexoraKit collects zero telemetry by default.
