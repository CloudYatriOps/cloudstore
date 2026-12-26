# Security Guide

## Threat Model & Local Exposure Controls

1. **NFS Server Is Localhost-Only:**
   `scripts/mount.sh` explicitly passes `--addr 127.0.0.1:0` (configurable via `NFS_BIND_ADDR`). It refuses non-loopback addresses (`0.0.0.0`, LAN IPs) unless `ALLOW_NON_LOCAL_NFS=true` is explicitly exported. No other device on your Wi-Fi/LAN can access the NFS server.
2. **Authenticated Loopback Remote Control (RC):**
   - Binds strictly to `127.0.0.1:5572` (never `--rc-no-auth`).
   - Random URL-safe password auto-generated into `~/.local/state/cloudstore/rc.env` with `chmod 0600`.
   - Passed via `RCLONE_RC_USER` and `RCLONE_RC_PASS` environment variables instead of CLI flags so credentials do not appear in `ps aux`.
3. **OAuth Token & Config Storage:**
   - Google OAuth tokens live in `~/.config/rclone/rclone.conf`.
   - `mount.sh` and `cloudstore.py setup` enforce `chmod 0600` on `~/.config/rclone/rclone.conf`.
   - `python3 cloudstore.py doctor` checks permissions and warns if either `rclone.conf` or `rc.env` is looser than `0600`.
   - For additional encryption of `rclone.conf` at rest, consider running `~/.local/bin/rclone config` → `s` (Set configuration password), though unattended LaunchAgent auto-mount requires passing the config password via a keyring helper if enabled.
4. **Binary Integrity:**
   - `scripts/install-rclone.sh` downloads from `downloads.rclone.org` over HTTPS, fetches the pinned version's official `SHA256SUMS`, verifies SHA-256 before installing, and replaces `~/.local/bin/rclone` atomically.
5. **Sensitive Data Encryption (Optional):**
   - Standard Google Drive storage is encrypted in transit (HTTPS/TLS) and at rest by Google, **not** end-to-end encrypted against Google account compromise. If you store sensitive personal files, consider adding an `rclone crypt` remote layered over `gdrive:MacStorage/Vault`.

## Where Secrets, Configs, Logs, and Cache Live

| Path | Contains | Should Be Committed? | Mode |
| --- | --- | --- | --- |
| `~/.config/rclone/rclone.conf` | OAuth tokens & remote definitions | **NEVER** | `0600` |
| `~/.local/state/cloudstore/rc.env` | Loopback RC credentials | **NEVER** | `0600` |
| `~/.config/cloudstore/cloud-storage.conf` | Local mount/cache settings | **NEVER** | `0600` / `0644` |
| `~/.local/state/cloudstore/vfs-cache/` | Cached & dirty (pending upload) files | **NEVER** | user-only |
| `~/.local/state/cloudstore/logs/` | Operational & mount logs | **NEVER** | user-only |

## Secret & Personal-Path Scanning

Run before every commit or PR:

```bash
python3 scripts/scan-secrets.py
```

The scanner checks tracked and non-ignored files for Google OAuth secrets/tokens, API keys, GitHub PATs, AWS keys, private key blocks, rclone refresh tokens, and hardcoded personal `/Users/<name>/` paths. It also runs automatically in GitHub Actions CI and inside `python3 cloudstore.py github-init` / `github-pr`.

## Incident Response (If Credentials Leak)

1. Revoke the OAuth Client Secret / token in [Google Cloud Console](https://console.cloud.google.com/) and Google Account → Security → Third-party access.
2. Rotate GitHub tokens if affected.
3. Re-run `~/.local/bin/rclone config reconnect gdrive:`.
4. Purge any leaked values from Git history (never assume deleting in a later commit removes them).
