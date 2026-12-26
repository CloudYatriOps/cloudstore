# cloudstore-macos

A Homebrew-free cloud storage toolkit for Intel and Apple Silicon Macs with limited internal SSD space. It mounts Google Drive (or any other rclone-supported cloud provider or NAS) at `~/CloudDrive` using **`rclone nfsmount`** — macOS's built-in NFS client with **no FUSE drivers, no kernel extensions, and no Homebrew**.

## What Problem It Solves

Small-SSD Macs (for example, 128 GB / 256 GB MacBooks) frequently run out of local disk space for archives, downloads, videos, datasets, and backups. `cloudstore-macos` turns large cloud storage (such as 5 TB Google Drive) into an on-demand virtual disk while enforcing strict local cache targets, free-space guardrails, and verified upload/restore workflows.

## Important Honest Limitations

- **Cloud-only files require internet access.** Un-cached files cannot be opened offline.
- **Writes buffer locally before upload.** `--vfs-cache-mode full` writes modified files into `~/.local/state/cloudstore/vfs-cache` first, then uploads them in the background after `VFS_WRITE_BACK` (`5s`). It is **not** a zero-buffer direct-to-cloud write.
- **`1G` is a soft target during active writes.** Open or not-yet-uploaded ("dirty") files cannot be evicted until upload finishes. For folders larger than ~500 MB, use **`cloudstore offload`** instead of dragging into Finder — it streams directly to the remote without consuming the VFS cache.
- **Do not run active workloads on the mount.** Avoid SQLite databases, Photos libraries, Docker/Podman VM disks, active Git working trees, `.venv`, or `node_modules` inside `~/CloudDrive`.
- **Mac restart / sleep:** Un-uploaded dirty files persist in `~/.local/state/cloudstore/vfs-cache` across restarts and resume uploading when the mount restarts online.

## Supported Platforms & Prerequisites

- **Tested environment:** Intel Mac (`x86_64`), macOS 15.8.1 (Sequoia), `/bin/bash` 3.2.57, Python 3.14, `rclone v1.76.1`.
- **Designed to support (not directly hardware-tested here):** Apple Silicon (`arm64`) Macs running macOS with built-in `/sbin/mount_nfs` and Python 3.9+.
- **Required built-in tools (no Homebrew):** `/bin/bash`, `curl`, `unzip`, `shasum`, `plutil`, `/sbin/mount_nfs`, `/sbin/umount`, `python3`.
- **Optional:** GitHub CLI (`gh`) for repository and PR automation.

## Architecture Overview

```text
Finder / Terminal / Symlinks
            |
            v
     ~/CloudDrive  (stable mount point)
            |
            v
   macOS mount_nfs  (built-in, no FUSE/kext)
            |
            v
  rclone nfsmount  (127.0.0.1:0 loopback only)
       |        \
       v         v
  VFS Cache    cloudprimary:  (provider-agnostic alias)
 (1G target,         |
  2G floor)          v
              gdrive:MacStorage  (swappable to S3/B2/OneDrive/NAS)
```

## Main Features

- **Universal Python entrypoint (`cloudstore.py`)** orchestrating Bash 3.2 scripts with zero external Python packages.
- **Homebrew-free SHA-256-verified `rclone` installer** (`~/.local/bin/rclone`).
- **Strict localhost-only NFS & RC bindings** (`127.0.0.1:0` and `127.0.0.1:5572`, RC credentials via environment variables with `0600` file storage).
- **Idempotent 11-step setup wizard** (`python3 cloudstore.py setup`) and read-only health/security diagnostics (`python3 cloudstore.py doctor`).
- **Network-aware single LaunchAgent** (`com.local.cloudstorage.mount`) for login auto-mount and exponential-backoff reconnect (`5s` → `60s`).
- **Verified, deletion-safe operations:**
  - `copy` — `--backup-dir` overwrite protection + automatic checksum/size verification.
  - `offload` — dry-run by default, direct streaming (bypasses VFS cache), verifies remote upload **before** deleting local data, atomic symlink rollback.
  - `restore` — checks local free space **before** downloading; stages into temp directory before replacing symlinks.
  - `migrate` & `switch-provider` — copy & verify to another provider/NAS, then swap `cloudprimary:` without breaking `~/CloudDrive` or symlinks.
  - `unmount` & `cache purge` — check both live RC stats and on-disk `vfsMeta` dirty flags to avoid losing un-uploaded writes.

## Quick Start

```bash
git clone https://github.com/kpstack/cloudstore-macos.git
cd cloudstore-macos

# 1. Run isolated sample-file tests (touches zero real data)
./bin/cloudstore test
python3 scripts/test-python.py

# 2. Run the 11-step interactive setup wizard
python3 cloudstore.py setup

# 3. Verify health, bindings, permissions, and disk headroom
python3 cloudstore.py doctor
python3 cloudstore.py status
```

## Everyday Commands

| Command | Purpose |
| --- | --- |
| `python3 cloudstore.py setup` | Idempotent 11-step setup wizard |
| `python3 cloudstore.py status` | Mount, disk free space, cache, pending uploads, errors |
| `python3 cloudstore.py doctor` | Full health, config, binding, and permission audit |
| `python3 cloudstore.py update` | Check/upgrade checksum-verified `rclone` (no Homebrew) |
| `python3 cloudstore.py uninstall` | Remove LaunchAgent & clean cache (never deletes cloud/personal data) |
| `./bin/cloudstore mount` / `unmount` / `remount` | Manage `~/CloudDrive` mount safely |
| `./bin/cloudstore offload <local> <remote_rel> [--execute] [--delete-local] [--symlink]` | Stream large folders directly to cloud with verification |
| `./bin/cloudstore restore <remote_rel> <local> [--execute]` | Restore cloud data locally after free-space check |
| `./bin/cloudstore copy <src> <dst>` | Verified copy with `--backup-dir` overwrite protection |
| `./bin/cloudstore verify <src> <dst>` | Verify checksums (common hash) or size fallback |
| `./bin/cloudstore migrate <src_remote> <dst_remote> [--execute]` | Verified migration to another cloud provider or NAS |
| `./bin/cloudstore switch-provider <remote> [root]` | Repoint `cloudprimary:` without changing `~/CloudDrive` |
| `./bin/cloudstore cache <status\|purge>` | Inspect or safely clear clean VFS cache |
| `./bin/cloudstore logs [mount\|main] [lines]` | View toolkit or mount logs |

## Cache Configuration

Defaults in `~/.config/cloudstore/cloud-storage.conf`:
- `VFS_CACHE_MODE="full"`
- `VFS_CACHE_MAX_SIZE="1G"` (soft target; active writes may exceed temporarily)
- `VFS_CACHE_MAX_AGE="1h"`
- `VFS_CACHE_MIN_FREE_SPACE="2G"`
- `MIN_LOCAL_FREE_MB=1536`

## Security Considerations

- OAuth tokens live locally in `~/.config/rclone/rclone.conf` (enforced `chmod 0600`).
- Loopback RC credentials live in `~/.local/state/cloudstore/rc.env` (`chmod 0600`) and are passed via environment variables (not CLI flags visible in `ps`).
- NFS binds strictly to `127.0.0.1:0` (`mount.sh` refuses non-loopback addresses by default).
- `.gitignore` and `scripts/scan-secrets.py` block credentials, tokens, configs, logs, caches, and hardcoded personal paths.

## Testing Status

- **Tested on Intel macOS 15.8.1:** Bash 3.2 syntax checks, `rclone` SHA-256 install, copy/backup-dir/excludes, tamper detection, directory & single-file offload + symlinks, restore free-space guardrail + atomic symlink replacement, provider migration & alias switching (including absolute NAS/local paths), dirty-cache purge protection, `plutil -lint`, live loopback `rclone nfsmount` read/write/RC/unmount smoke test, Python automation unit/integration tests, secret scan, and doc validation.
- **Requires manual user verification:** Real Google Drive OAuth login, real Google Drive uploads/downloads, long-duration sleep/wake cycles, mid-upload Wi-Fi disconnect recovery against Google Drive servers, and Apple Silicon (`arm64`) hardware.

## Documentation

- [ARCHITECTURE.md](docs/ARCHITECTURE.md) — How `nfsmount`, VFS caching, retry handling, and provider abstraction work
- [INSTALLATION.md](docs/INSTALLATION.md) — Automated setup & Google Cloud OAuth Client ID guide
- [MANUAL_INSTALLATION.md](docs/MANUAL_INSTALLATION.md) — Step-by-step installation without automation
- [NEW_DEVICE_SETUP.md](docs/NEW_DEVICE_SETUP.md) — Setting up on another compatible Mac
- [CONFIGURATION_REFERENCE.md](docs/CONFIGURATION_REFERENCE.md) — Every config parameter, default, and file location
- [OPERATIONS.md](docs/OPERATIONS.md) — Daily workflows, offloading, restoring, cache management, logging
- [MIGRATION.md](docs/MIGRATION.md) — Moving to S3, Backblaze B2, OneDrive, or NAS with zero restructuring
- [DATA_RECOVERY.md](docs/DATA_RECOVERY.md) — Recovering from disconnects, restarts, dirty caches, and deleted/overwritten files
- [SECURITY.md](docs/SECURITY.md) — Local bindings, credentials, permissions, and secret hygiene
- [GITHUB_SETUP.md](docs/GITHUB_SETUP.md) — Public repo, branch protection, PR workflow, and CI
- [TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) — Common macOS Sequoia / `nfsmount` / Finder / OAuth fixes

## License

[MIT License](LICENSE)
