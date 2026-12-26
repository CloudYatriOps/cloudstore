# Architecture

## Overview

```mermaid
flowchart LR
    Apps["Finder & Terminal"] --> MP["~/CloudDrive (Stable Mount Point)"]
    Links["Offloaded Symlinks"] --> MP
    MP --> NFS["macOS Built-in NFS Client (No FUSE / No Kext)"]
    NFS --> RC["rclone nfsmount (127.0.0.1:0 loopback only)"]
    RC --> VFS["VFS Cache (1G target, 2G free floor)"]
    RC --> Alias["cloudprimary: (Provider-Agnostic Alias)"]
    Alias --> GD["gdrive:MacStorage (Google Drive)"]
    Alias -. "switch-provider" .-> Alt["B2 / S3 / OneDrive / NAS SFTP"]
    Py["cloudstore.py"] --> CLI["bin/cloudstore & scripts/*.sh"]
    CLI --> Alias
```

## Key Design Decisions

### 1. Zero-Kext Localhost-Only NFS Mount (`rclone nfsmount`)
macOS 15 Sequoia aggressively restricts kernel extensions. `rclone nfsmount` runs an embedded NFSv3 server bound explicitly to `--addr 127.0.0.1:0` (ephemeral loopback port — never exposed to LAN) and mounts it via macOS's built-in `/sbin/mount_nfs`. `scripts/mount.sh` refuses non-loopback addresses by default.

### 2. Local Buffering, Restarts, and Network Resilience
- `--vfs-cache-mode full` is required for reliable read/write NFS behavior.
- Reads stream in chunks (`32M` doubling up to `256M`) and cache locally in `~/.local/state/cloudstore/vfs-cache`.
- Writes buffer locally first and upload after `--vfs-write-back 5s`.
- Un-uploaded ("dirty") files are tracked on disk in `vfsMeta` JSON files (`"Dirty": true`), surviving Mac restarts. On login, the LaunchAgent remounts and rclone resumes uploading pending files.
- Network resilience flags: `--low-level-retries 10`, `--retries 5`, `--retries-sleep 5s`, `--contimeout 15s`, `--timeout 60s`.
- Un-cached cloud files **cannot** be opened offline.
- Large uploads (> ~500 MB) should use `cloudstore offload`, which streams directly without consuming the VFS cache.

### 3. Provider-Agnostic Alias Layer
All commands and symlinks target `~/CloudDrive` and the rclone alias `cloudprimary:`. Only `~/.config/rclone/rclone.conf` (`[cloudprimary]`) and `~/.config/cloudstore/cloud-storage.conf` (`PROVIDER_REMOTE`, `REMOTE_ROOT`) know which backend is active.

### 4. Deletion & Overwrite Safety
- Google Drive mounts enable `--drive-use-trash=true`.
- `copy`, `offload`, and `migrate` use `--backup-dir` pointing to `.cloudstore-trash/<timestamp>-<op>`.
- `offload` is dry-run by default, verifies remote copy (common checksum when supported, size fallback otherwise, MD5/size for renamed single files) **before** removing local data, uses atomic staging rename, and rolls back automatically if symlink creation or mount verification fails.
- `unmount` and `cache purge` inspect **both** live RC stats and on-disk `vfsMeta` dirty flags before proceeding.
- `is_mount_responsive` uses a 5-second timeout so stale NFS mounts never hang scripts.

### 5. Single LaunchAgent & Thin Python Orchestrator
- Only one LaunchAgent exists (`com.local.cloudstorage.mount`), running `scripts/mount.sh --daemon`. If not yet configured, it polls every 60s instead of exiting with code 0 (so it starts automatically as soon as setup finishes).
- `cloudstore.py` uses only the Python standard library and delegates execution to `bin/cloudstore` and `scripts/*.sh` instead of duplicating shell logic.

### 6. Security
- No `--rc-no-auth`: loopback RC binds to `127.0.0.1:5572` with random credentials in `~/.local/state/cloudstore/rc.env` (`chmod 0600`), passed via `RCLONE_RC_USER` / `RCLONE_RC_PASS` environment variables so secrets do not appear in `ps` arguments.
- `rclone.conf` is enforced to `chmod 0600`.
- `rclone` downloads are verified against the official pinned version's `SHA256SUMS`.
