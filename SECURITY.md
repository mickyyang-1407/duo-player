# Security Policy

## Security Architecture

- **Keychain-only secrets**: Server passwords and custom HTTP auth tokens are stored strictly in the iOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`) and never written to JSON state, logs, or backups.
- **Diagnostic log redaction**: Optional VLC network diagnostics automatically mask `://user:pass@` URLs and active password strings before display.
- **PIN-protected Wi-Fi transfer**: The optional LAN upload server binds only to Wi-Fi interfaces (`en0` / `en1`, excluding cellular), enforces a per-session 6-digit PIN, sanitizes uploaded filenames against path traversal, prevents silent overwrites, and streams directly to disk with a 4 GB cap.
- **Package check**: Release builds are scanned before distribution to ensure zero embedded secrets or personal paths.

## Reporting a Vulnerability

Please report security issues privately via GitHub Security Advisories at:
https://github.com/mickyyang-1407/duo-player/security/advisories/new
