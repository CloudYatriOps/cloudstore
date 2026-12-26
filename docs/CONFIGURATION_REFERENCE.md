# Configuration Reference

Active user config: `~/.config/cloudstore/cloud-storage.conf`
Template: `config/cloud-storage.conf.example`
Override: `CLOUDSTORE_CONF=/path/to/file` or `python3 cloudstore.py --config /path/to/file ...`

## Provider & Mount Identity

| Key | Default | Description |
| --- | --- | --- |
| `PROVIDER_REMOTE` | `"gdrive"` | Underlying rclone remote name |
| `REMOTE_ROOT` | `"MacStorage"` | Remote subfolder (`""` for remote root) |
| `PRIMARY_ALIAS` | `"cloudprimary"` | Provider-agnostic rclone alias |
| `MOUNT_POINT` | `"${HOME}/CloudDrive"` | Local mount point |
| `MOUNT_MODE` | `"auto"` | `auto` (`nfsmount` on macOS, `fuse` on Linux), `nfsmount`, or `fuse` |
| `VOLUME_NAME` | `"CloudDrive"` | Finder volume label (macOS `nfsmount` only) |
| `TRASH_SUBDIR` | `".cloudstore-trash"` | Remote folder for `--backup-dir` archives |

## Paths & Logging

| Key | Default | Description |
| --- | --- | --- |
| `RCLONE_BIN` | `"${HOME}/.local/bin/rclone"` | rclone binary path |
| `RCLONE_CONFIG` | `"${HOME}/.config/rclone/rclone.conf"` | rclone config & OAuth tokens (`0600`) |
| `STATE_DIR` | `"${HOME}/.local/state/cloudstore"` | Runtime state directory |
| `VFS_CACHE_DIR` | `"${STATE_DIR}/vfs-cache"` | Local VFS cache & `vfsMeta` directory |
| `LOG_DIR` | `"${STATE_DIR}/logs"` | Logs directory |
| `LOG_FILE` | `"${LOG_DIR}/cloudstore.log"` | CLI log |
| `MOUNT_LOG_FILE` | `"${LOG_DIR}/mount.log"` | Mount log |
| `LOG_MAX_BYTES` | `10485760` | Log rotation threshold (`10 MiB`) |
| `LOG_KEEP_FILES` | `3` | Rotated logs kept |

## VFS Cache & Low-Disk Guardrails

| Key | Default | Description |
| --- | --- | --- |
| `VFS_CACHE_MODE` | `"full"` | Required (`full` or `writes`) for read/write mounts |
| `VFS_CACHE_MAX_SIZE` | `"1G"` | Soft cache target (dirty/open files may exceed temporarily) |
| `VFS_CACHE_MAX_AGE` | `"1h"` | Evict clean cached files unused longer than this |
| `VFS_CACHE_MIN_FREE_SPACE` | `"2G"` | Free-space floor triggering clean cache eviction |
| `VFS_CACHE_POLL_INTERVAL` | `"1m"` | Cache limit check frequency |
| `VFS_WRITE_BACK` | `"5s"` | Delay before uploading closed modified files |
| `MIN_LOCAL_FREE_MB` | `1536` | Reserve enforced by `restore` and warned by `mount`/`copy` |

## Streaming & Backend Tuning

| Key | Default | Description |
| --- | --- | --- |
| `BUFFER_SIZE` | `"16M"` | Per-file memory read buffer |
| `VFS_READ_CHUNK_SIZE` | `"32M"` | Initial read chunk size |
| `VFS_READ_CHUNK_SIZE_LIMIT` | `"256M"` | Max chunk size after doubling |
| `VFS_READ_AHEAD` | `"64M"` | Read-ahead buffer in `full` mode |
| `DIR_CACHE_TIME` | `"5m"` | Directory listing cache lifetime |
| `POLL_INTERVAL` | `"1m"` | Remote change polling interval |
| `ATTR_TIMEOUT` | `"10s"` | Kernel attribute cache duration |
| `DRIVE_USE_TRASH` | `"true"` | Google Drive deletes go to Trash |
| `DRIVE_CHUNK_SIZE` | `"64M"` | Google Drive resumable upload chunk size |

## Network, Localhost Bindings & RC

| Key | Default | Description |
| --- | --- | --- |
| `NFS_BIND_ADDR` | `"127.0.0.1:0"` | Localhost-only NFS bind address (macOS `nfsmount`) |
| `LOW_LEVEL_RETRIES` | `10` | Per-request transient retry count |
| `RETRIES` | `5` | High-level retry count |
| `RETRIES_SLEEP` | `"5s"` | Wait between retries |
| `CONTIMEOUT` | `"15s"` | Connection timeout |
| `IO_TIMEOUT` | `"60s"` | Idle I/O timeout |
| `NETWORK_CHECK_HOST` | `"www.googleapis.com"` | Host probed before non-local mounts |
| `NETWORK_CHECK_PORT` | `"443"` | TCP port probed |
| `NETWORK_RETRY_MIN_SEC` | `5` | Initial offline retry backoff |
| `NETWORK_RETRY_MAX_SEC` | `60` | Maximum offline retry backoff |
| `RC_ENABLED` | `"true"` | Enable authenticated loopback RC |
| `RC_ADDR` | `"127.0.0.1:5572"` | Loopback-only RC bind address |
| `RC_ENV_FILE` | `"${STATE_DIR}/rc.env"` | Auto-generated `0600` RC credential file |

## Extras

| Key | Default | Description |
| --- | --- | --- |
| `EXTRA_MOUNT_FLAGS` | `""` | Optional comma-separated flags passed to `rclone mount`/`nfsmount` |
| `DEFAULT_EXCLUDES` | `".DS_Store,.localized,._*,.Spotlight-V100/**,.Trashes/**,.fseventsd/**"` | Default excludes for directory ops |
