# Security Guide

## Local Exposure Controls
1. **macOS NFS localhost-only binding:** `--addr 127.0.0.1:0` (default). `scripts/mount.sh` refuses non-loopback addresses unless `ALLOW_NON_LOCAL_NFS=true` is explicitly exported.
2. **Linux FUSE3:** Uses user-scoped FUSE3 mount (`rclone mount`), no network NFS listener opened at all.
3. **Authenticated loopback RC:** Binds strictly to `127.0.0.1:5572` with auto-generated `0600` credentials in `~/.local/state/cloudstore/rc.env`, passed via `RCLONE_RC_USER`/`RCLONE_RC_PASS` env vars (hidden from `ps`).
4. **OAuth token permissions:** `~/.config/rclone/rclone.conf` is enforced to `chmod 0600`.
5. **Download integrity:** `scripts/install-rclone.sh` verifies SHA-256 against official pinned `SHA256SUMS` (`shasum -a 256` on macOS, `sha256sum` on Linux).
6. **Optional client-side encryption:** Standard Google Drive is encrypted in transit and at rest by Google. For sensitive archives, layer an `rclone crypt` remote inside `gdrive:MacStorage/Vault`.

## Sensitive File Locations (Never Commit)

| Path | Contents | Mode |
| --- | --- | --- |
| `~/.config/rclone/rclone.conf` | OAuth tokens & remotes | `0600` |
| `~/.local/state/cloudstore/rc.env` | Loopback RC credentials | `0600` |
| `~/.config/cloudstore/cloud-storage.conf` | Local configuration | user-only |
| `~/.local/state/cloudstore/vfs-cache/` | Cached & dirty files | user-only |
| `~/.local/state/cloudstore/logs/` | Operational & mount logs | user-only |

## Secret & Personal-Path Scanning
```bash
python3 scripts/scan-secrets.py
```
Runs locally, inside `cloudstore.py github-init` / `github-pr`, and in every GitHub Actions CI job.
