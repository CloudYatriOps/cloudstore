# Architecture

## Cross-Platform Overview

```mermaid
flowchart LR
    Py["cloudstore.py (Python stdlib)"] --> CLI["bin/cloudstore & scripts/*.sh (Bash 3.2+)"]
    Apps["File Manager / Terminal / Symlinks"] --> MP["~/CloudDrive"]
    MP --> OS{"Platform Auto-Detect"}
    OS -- "macOS (x86_64 / arm64)" --> NFS["rclone nfsmount (127.0.0.1:0) + LaunchAgent"]
    OS -- "Linux (x86_64 / arm64)" --> FUSE["rclone mount (FUSE3) + systemd user service"]
    NFS --> VFS["VFS Cache (1G target, 2G free floor)"]
    FUSE --> VFS
    VFS --> Alias["cloudprimary: (Provider-Agnostic Alias)"]
    Alias --> GD["gdrive:MacStorage (Google Drive)"]
    Alias -. "switch-provider" .-> Alt["B2 / S3 / OneDrive / NAS"]
```

## Platform Differences

| Component | macOS (`x86_64` / `arm64`) | Linux (`x86_64` / `arm64`) |
| --- | --- | --- |
| Mount backend (`MOUNT_MODE=auto`) | `rclone nfsmount` (`127.0.0.1:0` loopback NFSv3) | `rclone mount` (FUSE3) |
| External driver needed | None (built-in `/sbin/mount_nfs`, no Homebrew/kext) | `fuse3` (`fusermount3`) |
| Unmount command | `/sbin/umount` (force: `-f` / `diskutil`) | `fusermount3 -u` / `umount` (lazy: `-uz` / `-l`) |
| Startup service | LaunchAgent (`~/Library/LaunchAgents/com.local.cloudstorage.mount.plist`) | systemd user unit (`~/.config/systemd/user/cloudstore-mount.service`) |
| Checksum verifier in installer | `shasum -a 256` | `sha256sum` |
| File metadata helpers | `stat -f%z` / `stat -f%Lp` / `md5 -q` | `stat -c%s` / `stat -c%a` / `md5sum` |

## Shared Core Components

1. **Local buffering & network resilience:**
   - `--vfs-cache-mode full` buffers reads and writes in `~/.local/state/cloudstore/vfs-cache`.
   - Writes upload after `--vfs-write-back 5s`.
   - Un-uploaded ("dirty") files remain in `vfsMeta` (`"Dirty": true`) across restarts and resume uploading once mounted online.
   - Network retries: `--low-level-retries 10`, `--retries 5`, `--retries-sleep 5s`, `--contimeout 15s`, `--timeout 60s`.
   - Offline daemon backoff: `5s` → `60s` probing `www.googleapis.com:443`.
2. **Provider-independent alias layer (`cloudprimary:`):**
   - Decouples `~/CloudDrive` and offloaded symlinks from the underlying cloud provider.
3. **Safety guardrails:**
   - `--drive-use-trash=true` on Google Drive backends.
   - `--backup-dir` archives overwrites to `.cloudstore-trash/<timestamp>-<op>`.
   - `offload` streams directly (bypassing VFS cache), verifies before removing local source, and rolls back symlink creation on failure.
   - `unmount` and `cache purge` inspect both live RC stats and on-disk `vfsMeta` dirty markers.
   - `is_mount_responsive()` enforces a 5-second timeout so stale mounts cannot hang scripts.
4. **Security:**
   - macOS NFS binds strictly to `127.0.0.1:0`.
   - RC binds strictly to `127.0.0.1:5572` with `0600` credentials passed via `RCLONE_RC_USER` / `RCLONE_RC_PASS` env vars (not CLI args).
   - `rclone.conf` enforced to `chmod 0600`.
   - `rclone` archive verified against official pinned `SHA256SUMS`.
