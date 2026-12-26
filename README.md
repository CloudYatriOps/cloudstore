# cloudstore

A cross-platform, Homebrew-free cloud storage toolkit powered by **`rclone`**. It mounts cloud storage (starting with **Google Drive**) as an on-demand virtual disk at `~/CloudDrive` with configurable caching, local free-space protection, safe offloading, verified restores, and provider-independent migration.

## Why It Exists

Laptops and workstations with limited internal SSD space (such as 128 GB / 256 GB MacBooks or compact Linux machines) quickly fill up with downloads, archives, videos, datasets, and backups. `cloudstore` keeps those files in large cloud storage (such as 5 TB Google Drive) while letting you browse them on demand, keep local cache usage bounded, and move data safely without accidental deletion.

## Supported Platforms

| Platform | Arch | Mount Backend | Startup Service | Status |
| --- | --- | --- | --- | --- |
| macOS 15 (Intel) | `x86_64` | `rclone nfsmount` (built-in NFS, no FUSE/kext/Homebrew) | LaunchAgent | Tested locally & CI |
| macOS (Apple Silicon) | `arm64` | `rclone nfsmount` (built-in NFS, no FUSE/kext/Homebrew) | LaunchAgent | CI-verified (`macos-latest`) |
| Linux (Ubuntu/Debian/Fedora/Arch) | `x86_64` | `rclone mount` (FUSE3) | systemd user service | CI-verified (`ubuntu-latest`) |
| Linux | `arm64` | `rclone mount` (FUSE3) | systemd user service | Supported by code; not hardware-tested |

*Windows is not targeted in this release.*

## Architecture

```text
File Manager / Terminal / Symlinks
                |
                v
         ~/CloudDrive  (stable mount point)
                |
     +----------+----------+
     |                     |
   macOS                 Linux
rclone nfsmount      rclone mount (FUSE3)
(127.0.0.1:0)        (fusermount3)
LaunchAgent          systemd user service
     |                     |
     +----------+----------+
                |
                v
      VFS Cache (1G target, 2G free floor)
                |
                v
      cloudprimary: (provider-agnostic alias)
                |
                v
       gdrive:MacStorage (Google Drive — swappable to S3/B2/OneDrive/NAS)
```

## Supported Storage Providers

- **Primary initial provider:** Google Drive (OAuth Desktop App flow).
- **Provider-independent migration:** Any backend supported by `rclone` (Backblaze B2, AWS S3, Cloudflare R2, OneDrive, Dropbox, SFTP/NAS, WebDAV) can replace Google Drive behind the `cloudprimary:` alias without changing `~/CloudDrive` or existing symlinks.

## Features

- **Unified Python CLI (`cloudstore.py`):** stdlib-only orchestrator over portable Bash 3.2-compatible scripts (`setup`, `status`, `doctor`, `update`, `uninstall`, `github-status`, `github-init`, `github-pr`, plus pass-through to all data commands).
- **Automatic OS & architecture detection:** selects `nfsmount` + LaunchAgent on macOS and FUSE3 + systemd user service on Linux. Never uses LaunchAgents on Linux and never requires Homebrew on macOS.
- **Checksum-verified `rclone` installer:** fetches official pinned `SHA256SUMS` from `downloads.rclone.org`.
- **Safe low-disk guardrails:** `1G` VFS cache soft target, `1h` max age, `2G` free-space eviction floor, `1536 MiB` reserve check before restores.
- **Verified, deletion-safe operations:** `--backup-dir` overwrite archives (`.cloudstore-trash`), checksum verification (common hash or explicit size fallback), dry-run default on `offload`/`restore`/`migrate`, atomic symlink rollback, and dirty-cache protection in `unmount` and `cache purge`.

## Important Limitations

- **Cloud-only files require internet access.** Un-cached files cannot be opened offline.
- **Writes buffer locally before upload.** `--vfs-cache-mode full` writes modified files into `~/.local/state/cloudstore/vfs-cache` first, then uploads after `5s`.
- **`1G` is a soft target during active writes.** Open or not-yet-uploaded ("dirty") files cannot be evicted until upload finishes. Use `./bin/cloudstore offload` for large folders (> ~500 MB) to stream directly without consuming the VFS cache.
- **Do not run active workloads on the mount:** avoid SQLite databases, Photos libraries, Docker/Podman VMs, active Git repos, `.venv`, or `node_modules`.
- **Google Drive OAuth:** Real Google Drive authentication requires interactive browser sign-in via `python3 cloudstore.py setup`. CI tests use an isolated local backend — never personal Google credentials.

## Quick Start

```bash
git clone https://github.com/CloudYatriOps/cloudstore.git
cd cloudstore

# Run the cross-platform 11-step setup wizard
python3 cloudstore.py setup

# Verify health, permissions, bindings, and disk headroom
python3 cloudstore.py doctor
python3 cloudstore.py status
```

## Common Commands

| Command | Purpose |
| --- | --- |
| `python3 cloudstore.py setup` | Idempotent OS-aware setup wizard |
| `python3 cloudstore.py status` | Mount, disk free space, cache, pending uploads, service status |
| `python3 cloudstore.py doctor` | Full health, config, prerequisite, binding, and permission audit |
| `python3 cloudstore.py update` | Check/upgrade checksum-verified `rclone` |
| `python3 cloudstore.py uninstall` | Remove service & clean cache (never deletes cloud/personal data) |
| `./bin/cloudstore mount` / `unmount` / `remount` | Manage `~/CloudDrive` safely |
| `./bin/cloudstore service <install\|uninstall\|restart\|status>` | Manage LaunchAgent (macOS) or systemd user unit (Linux) |
| `./bin/cloudstore offload <local> <remote_rel> [--execute] [--delete-local] [--symlink]` | Stream large folders directly to cloud with verification |
| `./bin/cloudstore restore <remote_rel> <local> [--execute]` | Restore cloud data after SSD space check + verification |
| `./bin/cloudstore copy <src> <dst>` | Verified copy with `--backup-dir` overwrite protection |
| `./bin/cloudstore verify <src> <dst>` | Verify checksums (common hash) or size fallback |
| `./bin/cloudstore migrate <src_remote> <dst_remote> [--execute]` | Verified migration to another provider or NAS |
| `./bin/cloudstore switch-provider <remote> [root]` | Repoint `cloudprimary:` without changing `~/CloudDrive` |
| `./bin/cloudstore cache <status\|purge>` | Inspect or safely clear clean VFS cache |
| `./bin/cloudstore logs [mount\|main] [lines]` | View operational or mount logs |

## Security

- OAuth tokens live locally in `~/.config/rclone/rclone.conf` (`chmod 0600`).
- Loopback RC credentials live in `~/.local/state/cloudstore/rc.env` (`chmod 0600`), passed via environment variables (not CLI args visible in `ps`).
- macOS NFS binds strictly to `127.0.0.1:0` (refuses non-loopback by default).
- `.gitignore` and `scripts/scan-secrets.py` block secrets, OAuth tokens, configs, caches, logs, and hardcoded personal paths.

## Testing

```bash
python3 scripts/scan-secrets.py
python3 scripts/validate-docs.py
python3 scripts/test-python.py
./bin/cloudstore test
```

GitHub Actions CI runs `ubuntu-verify` (`ubuntu-latest`), `macos-arm64-verify` (`macos-latest`), and `macos-intel-verify` (`macos-15-intel`) against an isolated **local** backend (no real Google Drive credentials in CI).

## Migration

Swap Google Drive for another provider or NAS with zero restructuring — see [MIGRATION.md](docs/MIGRATION.md).

## Documentation

- [ARCHITECTURE.md](docs/ARCHITECTURE.md) — Cross-platform design, mount modes, retries, and provider abstraction
- [INSTALLATION.md](docs/INSTALLATION.md) — macOS & Linux setup + Google Cloud OAuth guide
- [MANUAL_INSTALLATION.md](docs/MANUAL_INSTALLATION.md) — Manual installation without the Python wizard
- [NEW_DEVICE_SETUP.md](docs/NEW_DEVICE_SETUP.md) — Setting up on a new Mac or Linux machine
- [OPERATIONS.md](docs/OPERATIONS.md) — Daily workflows, offloading, restoring, cache & service management
- [CONFIGURATION_REFERENCE.md](docs/CONFIGURATION_REFERENCE.md) — Every config parameter, default, and file location
- [TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) — macOS, Linux, FUSE3, NFS, OAuth, and cache fixes
- [MIGRATION.md](docs/MIGRATION.md) — Moving to S3, Backblaze B2, OneDrive, or NAS
- [SECURITY.md](docs/SECURITY.md) — Credentials, permissions, localhost bindings, and secret scanning
- [DATA_RECOVERY.md](docs/DATA_RECOVERY.md) — Recovering from disconnects, restarts, dirty caches, and deletions
- [GITHUB_SETUP.md](docs/GITHUB_SETUP.md) — Public repo, single-owner branch protection, PR workflow, and CI

## License

[MIT License](LICENSE)
