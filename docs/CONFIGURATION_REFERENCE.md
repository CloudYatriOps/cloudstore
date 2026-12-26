# Configuration Reference

Active user configuration path: `~/.config/cloudstore/cloud-storage.conf`
Repository template: `config/cloud-storage.conf.example`

Override path for any command via `CLOUDSTORE_CONF=/path/to/file` or `python3 cloudstore.py --config /path/to/file ...`.

## Provider & Mount Identity

| Key | Default | Description |
| --- | --- | --- |
| `PROVIDER_REMOTE` | `"gdrive"` | Underlying rclone remote name in `RCLONE_CONFIG` |
| `REMOTE_ROOT` | `"MacStorage"` | Top-level folder inside `PROVIDER_REMOTE` (use `""` for root) |
| `PRIMARY_ALIAS` | `"cloudprimary"` | Provider-agnostic rclone alias used by all scripts |
| `MOUNT_POINT` | `"${HOME}/CloudDrive"` | Local directory path accessible in Finder and Terminal |
| `VOLUME_NAME` | `"CloudDrive"` | Display name shown in Finder |
| `TRASH_SUBDIR` | `".cloudstore-trash"` | Remote folder for `--backup-dir` overwrite archives |

## Paths & Logging

| Key | Default | Description |
| --- | --- | --- |
| `RCLONE_BIN` | `"${HOME}/.local/bin/rclone"` | Path to rclone executable |
| `RCLONE_CONFIG` | `"${HOME}/.config/rclone/rclone.conf"` | Path to rclone remotes/OAuth token file (should be `0600`) |
| `STATE_DIR` | `"${HOME}/.local/state/cloudstore"` | Base runtime state directory |
| `VFS_CACHE_DIR` | `"${STATE_DIR}/vfs-cache"` | Local VFS read/write cache & `vfsMeta` directory |
| `LOG_DIR` | `"${STATE_DIR}/logs"` | Log directory |
| `LOG_FILE` | `"${LOG_DIR}/cloudstore.log"` | Toolkit CLI log |
| `MOUNT_LOG_FILE` | `"${LOG_DIR}/mount.log"` | `rclone nfsmount` log |
| `LOG_MAX_BYTES` | `10485760` | Log rotation threshold (`10 MiB`) |
| `LOG_KEEP_FILES` | `3` | Number of rotated log backups retained |

## VFS Cache & Low-Disk Guardrails

| Key | Default | Description |
| --- | --- | --- |
| `VFS_CACHE_MODE` | `"full"` | Required (`full` or `writes`) for read/write NFS mounts |
| `VFS_CACHE_MAX_SIZE` | `"1G"` | Soft cache target (dirty/open files may exceed temporarily) |
| `VFS_CACHE_MAX_AGE` | `"1h"` | Evict clean cached files unused longer than this |
| `VFS_CACHE_MIN_FREE_SPACE` | `"2G"` | Target local free-space floor triggering clean cache eviction |
| `VFS_CACHE_POLL_INTERVAL` | `"1m"` | Frequency of VFS cache limit checks |
| `VFS_WRITE_BACK` | `"5s"` | Delay before uploading a closed modified file |
| `MIN_LOCAL_FREE_MB` | `1536` | Minimum free MiB safety reserve enforced by `restore` and warned by `mount`/`copy` |

## Streaming & Backend Tuning

| Key | Default | Description |
| --- | --- | --- |
| `BUFFER_SIZE` | `"16M"` | Per-file in-memory read buffer |
| `VFS_READ_CHUNK_SIZE` | `"32M"` | Initial chunk size for streamed reads |
| `VFS_READ_CHUNK_SIZE_LIMIT` | `"256M"` | Max chunk size after doubling |
| `VFS_READ_AHEAD` | `"64M"` | Read-ahead buffer in `full` cache mode |
| `DIR_CACHE_TIME` | `"5m"` | Directory listing cache lifetime |
| `POLL_INTERVAL` | `"1m"` | Remote change polling interval |
| `ATTR_TIMEOUT` | `"10s"` | Kernel file-attribute cache duration |
| `DRIVE_USE_TRASH` | `"true"` | Send Google Drive deletes to Trash (30-day recovery) |
| `DRIVE_CHUNK_SIZE` | `"64M"` | Google Drive resumable upload chunk size |

## Network, Localhost Bindings & RC

| Key | Default | Description |
| --- | --- | --- |
| `NFS_BIND_ADDR` | `"127.0.0.1:0"` | Localhost-only NFS bind address (`mount.sh` refuses non-loopback by default) |
| `LOW_LEVEL_RETRIES` | `10` | Per-request retry count for transient HTTP/network errors |
| `RETRIES` | `5` | High-level operation retry count |
| `RETRIES_SLEEP` | `"5s"` | Wait between high-level retries |
| `CONTIMEOUT` | `"15s"` | Connection timeout |
| `IO_TIMEOUT` | `"60s"` | Idle read/write I/O timeout |
| `NETWORK_CHECK_HOST` | `"www.googleapis.com"` | Host probed before starting non-local mounts |
| `NETWORK_CHECK_PORT` | `"443"` | TCP port probed for internet reachability |
| `NETWORK_RETRY_MIN_SEC` | `5` | Initial offline retry backoff |
| `NETWORK_RETRY_MAX_SEC` | `60` | Maximum offline retry backoff |
| `RC_ENABLED` | `"true"` | Enable authenticated loopback RC for live upload stats |
| `RC_ADDR` | `"127.0.0.1:5572"` | Loopback-only RC bind address |
| `RC_ENV_FILE` | `"${STATE_DIR}/rc.env"` | Auto-generated `0600` RC credential file |

## Extras

| Key | Default | Description |
| --- | --- | --- |
| `EXTRA_MOUNT_FLAGS` | `""` | Optional comma-separated extra flags appended to `rclone nfsmount` |
| `DEFAULT_EXCLUDES` | `".DS_Store,.localized,._*,.Spotlight-V100/**,.Trashes/**,.fseventsd/**"` | Comma-separated excludes for directory copy/offload/verify/migrate |
