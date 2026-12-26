#!/usr/bin/env bash
# Shared library for the Cloud Storage Toolkit.
# Compatible with macOS default Bash 3.2+.

# Resolve repository root from caller script directory
TOOLKIT_ROOT="${TOOLKIT_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

# Default config file search order:
#   1. $CLOUDSTORE_CONF (explicit override, e.g. for tests)
#   2. ${HOME}/.config/cloudstore/cloud-storage.conf (per-user active config)
#   3. ${TOOLKIT_ROOT}/config/cloud-storage.conf (repo-local active config)
#   4. ${TOOLKIT_ROOT}/config/cloud-storage.conf.example (defaults)
load_config() {
  local conf_file=""
  if [ -n "${CLOUDSTORE_CONF:-}" ]; then
    if [ ! -f "$CLOUDSTORE_CONF" ]; then
      echo "ERROR: Config file not found: ${CLOUDSTORE_CONF}" >&2
      return 1
    fi
    conf_file="$CLOUDSTORE_CONF"
  elif [ -f "${HOME}/.config/cloudstore/cloud-storage.conf" ]; then
    conf_file="${HOME}/.config/cloudstore/cloud-storage.conf"
  elif [ -f "${TOOLKIT_ROOT}/config/cloud-storage.conf" ]; then
    conf_file="${TOOLKIT_ROOT}/config/cloud-storage.conf"
  else
    conf_file="${TOOLKIT_ROOT}/config/cloud-storage.conf.example"
  fi

  # Safe defaults before sourcing config
  PROVIDER_REMOTE="gdrive"
  REMOTE_ROOT="MacStorage"
  PRIMARY_ALIAS="cloudprimary"
  MOUNT_POINT="${HOME}/CloudDrive"
  MOUNT_MODE="auto"
  VOLUME_NAME="CloudDrive"
  TRASH_SUBDIR=".cloudstore-trash"
  RCLONE_BIN="${HOME}/.local/bin/rclone"
  RCLONE_CONFIG="${HOME}/.config/rclone/rclone.conf"
  STATE_DIR="${HOME}/.local/state/cloudstore"
  VFS_CACHE_DIR="${STATE_DIR}/vfs-cache"
  LOG_DIR="${STATE_DIR}/logs"
  LOG_FILE="${LOG_DIR}/cloudstore.log"
  MOUNT_LOG_FILE="${LOG_DIR}/mount.log"
  LOG_MAX_BYTES=10485760
  LOG_KEEP_FILES=3
  VFS_CACHE_MODE="full"
  VFS_CACHE_MAX_SIZE="1G"
  VFS_CACHE_MAX_AGE="1h"
  VFS_CACHE_MIN_FREE_SPACE="2G"
  VFS_CACHE_POLL_INTERVAL="1m"
  VFS_WRITE_BACK="5s"
  MIN_LOCAL_FREE_MB=1536
  BUFFER_SIZE="16M"
  VFS_READ_CHUNK_SIZE="32M"
  VFS_READ_CHUNK_SIZE_LIMIT="256M"
  VFS_READ_AHEAD="64M"
  DIR_CACHE_TIME="5m"
  POLL_INTERVAL="1m"
  ATTR_TIMEOUT="10s"
  DRIVE_USE_TRASH="true"
  DRIVE_CHUNK_SIZE="64M"
  NFS_BIND_ADDR="127.0.0.1:0"
  LOW_LEVEL_RETRIES=10
  RETRIES=5
  RETRIES_SLEEP="5s"
  CONTIMEOUT="15s"
  IO_TIMEOUT="60s"
  NETWORK_CHECK_HOST="www.googleapis.com"
  NETWORK_CHECK_PORT="443"
  NETWORK_RETRY_MIN_SEC=5
  NETWORK_RETRY_MAX_SEC=60
  RC_ENABLED="true"
  RC_ADDR="127.0.0.1:5572"
  RC_ENV_FILE="${STATE_DIR}/rc.env"
  EXTRA_MOUNT_FLAGS=""
  DEFAULT_EXCLUDES=".DS_Store,.localized,._*,.Spotlight-V100/**,.Trashes/**,.fseventsd/**"

  # shellcheck disable=SC1090
  . "$conf_file"
  ACTIVE_CONF_FILE="$conf_file"

  # Ensure base runtime directories exist
  mkdir -p "$STATE_DIR" "$VFS_CACHE_DIR" "$LOG_DIR"
}

# Platform helpers (macOS vs Linux)
is_macos() { [ "$(uname -s)" = "Darwin" ]; }
is_linux() { [ "$(uname -s)" = "Linux" ]; }

# Resolve effective mount mode: nfsmount (macOS default) or fuse (Linux default)
resolve_mount_mode() {
  local mode="${MOUNT_MODE:-auto}"
  if [ "$mode" = "auto" ]; then
    if is_macos; then
      echo "nfsmount"
    else
      echo "fuse"
    fi
  else
    echo "$mode"
  fi
}

# Portable file size in bytes (macOS stat -f%z vs Linux stat -c%s)
file_size_bytes() {
  local f="$1"
  if is_macos; then
    stat -f%z "$f" 2>/dev/null
  else
    stat -c%s "$f" 2>/dev/null
  fi
}

# Portable octal file permissions (macOS stat -f%Lp vs Linux stat -c%a)
file_mode_octal() {
  local f="$1"
  if is_macos; then
    stat -f%Lp "$f" 2>/dev/null || echo unknown
  else
    stat -c%a "$f" 2>/dev/null || echo unknown
  fi
}

# Portable MD5 hash helper
file_md5() {
  local f="$1"
  if command -v md5 >/dev/null 2>&1; then
    md5 -q "$f" 2>/dev/null || true
  elif command -v md5sum >/dev/null 2>&1; then
    md5sum "$f" 2>/dev/null | awk '{print $1}' || true
  fi
}

# Portable unmount helper (normal or force/lazy)
unmount_path() {
  local mp="$1"
  local force="${2:-false}"
  if is_macos; then
    if [ "$force" = "true" ]; then
      /sbin/umount -f "$mp" 2>/dev/null || /usr/sbin/diskutil unmount force "$mp" 2>/dev/null || true
    else
      /sbin/umount "$mp"
    fi
  else
    if [ "$force" = "true" ]; then
      if command -v fusermount3 >/dev/null 2>&1; then
        fusermount3 -uz "$mp" 2>/dev/null || umount -l "$mp" 2>/dev/null || true
      elif command -v fusermount >/dev/null 2>&1; then
        fusermount -uz "$mp" 2>/dev/null || umount -l "$mp" 2>/dev/null || true
      else
        umount -l "$mp" 2>/dev/null || true
      fi
    else
      if command -v fusermount3 >/dev/null 2>&1; then
        fusermount3 -u "$mp" 2>/dev/null || umount "$mp"
      elif command -v fusermount >/dev/null 2>&1; then
        fusermount -u "$mp" 2>/dev/null || umount "$mp"
      else
        umount "$mp"
      fi
    fi
  fi
}

rotate_log() {
  local file="$1"
  local max_bytes="${LOG_MAX_BYTES:-10485760}"
  local keep="${LOG_KEEP_FILES:-3}"
  [ -f "$file" ] || return 0
  local size
  size="$(file_size_bytes "$file" || echo 0)"
  if [ "$size" -ge "$max_bytes" ]; then
    local i="$keep"
    while [ "$i" -gt 1 ]; do
      local prev=$((i - 1))
      if [ -f "${file}.${prev}" ]; then
        mv -f "${file}.${prev}" "${file}.${i}"
      fi
      i=$prev
    done
    mv -f "$file" "${file}.1"
    : > "$file"
  fi
}

log_msg() {
  local level="$1"
  shift
  local component="${LOG_COMPONENT:-cloudstore}"
  local ts
  ts="$(date '+%Y-%m-%d %H:%M:%S')"
  local line="${ts} [${level}] [${component}] $*"
  if [ -n "${LOG_FILE:-}" ]; then
    mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || true
    rotate_log "$LOG_FILE" 2>/dev/null || true
    printf '%s\n' "$line" >> "$LOG_FILE" 2>/dev/null || true
  fi
  case "$level" in
    ERROR|WARN) printf '%s\n' "$line" >&2 ;;
    *)
      if [ "${QUIET:-false}" != "true" ]; then
        printf '%s\n' "$line"
      fi
      ;;
  esac
}

log_info()  { log_msg "INFO"  "$@"; }
log_warn()  { log_msg "WARN"  "$@"; }
log_error() { log_msg "ERROR" "$@"; }

die() {
  log_error "$@"
  exit 1
}

require_rclone() {
  if [ ! -x "$RCLONE_BIN" ]; then
    die "rclone not found at ${RCLONE_BIN}. Run: ${TOOLKIT_ROOT}/scripts/install-rclone.sh"
  fi
}

rc_cmd() {
  "$RCLONE_BIN" --config "$RCLONE_CONFIG" "$@"
}

# Portable check whether a remote name exists in rclone.conf
remote_exists() {
  local name="${1%:}"
  [ -f "$RCLONE_CONFIG" ] || return 1
  rc_cmd listremotes 2>/dev/null | grep -qx "${name}:"
}

# Print backend type (e.g. drive, local, s3, sftp, alias) for a remote name
remote_type() {
  local name="${1%:}"
  [ -f "$RCLONE_CONFIG" ] || return 1
  rc_cmd listremotes --long 2>/dev/null | awk -v target="${name}:" '$1 == target {print $2; exit}'
}

# Resolve the underlying backend type even if a remote is an alias (follows up to 4 hops)
effective_remote_type() {
  local name="${1%:}"
  local hops=0
  while [ "$hops" -lt 4 ]; do
    local t
    t="$(remote_type "$name" 2>/dev/null || true)"
    if [ -z "$t" ]; then
      echo ""
      return 1
    fi
    if [ "$t" != "alias" ]; then
      echo "$t"
      return 0
    fi
    local target
    target="$(rc_cmd config show "$name" 2>/dev/null | awk -F' = ' '/^remote = / {print $2; exit}')"
    if [ -z "$target" ]; then
      echo "alias"
      return 0
    fi
    name="${target%%:*}"
    hops=$((hops + 1))
  done
  echo "alias"
}

# Resolve the primary remote specification (e.g. "cloudprimary:" or "gdrive:MacStorage")
resolve_primary_spec() {
  if [ -n "${PRIMARY_ALIAS:-}" ] && remote_exists "$PRIMARY_ALIAS"; then
    echo "${PRIMARY_ALIAS}:"
    return 0
  fi
  if [ -n "${REMOTE_ROOT:-}" ]; then
    echo "${PROVIDER_REMOTE}:${REMOTE_ROOT}"
  else
    echo "${PROVIDER_REMOTE}:"
  fi
}

# Resolve a relative path under primary remote (strips leading slash)
resolve_primary_path() {
  local rel="${1:-}"
  rel="${rel#/}"
  local base
  base="$(resolve_primary_spec)"
  if [ -z "$rel" ]; then
    echo "$base"
  else
    case "$base" in
      *:) echo "${base}${rel}" ;;
      *)  echo "${base}/${rel}" ;;
    esac
  fi
}

# Resolve timestamped remote trash/backup directory for accidental overwrite/delete protection
resolve_trash_dir() {
  local tag="${1:-op}"
  local ts
  ts="$(date '+%Y%m%d-%H%M%S')"
  resolve_primary_path "${TRASH_SUBDIR}/${ts}-${tag}"
}

# Free disk space in MiB on the filesystem hosting the given path (walks up to existing parent)
free_disk_mb() {
  local p="${1:-$HOME}"
  while [ ! -e "$p" ] && [ "$p" != "/" ]; do
    p="$(dirname "$p")"
  done
  local kb
  kb="$(df -k "$p" 2>/dev/null | awk 'NR==2 {print $4}')"
  echo $(( ${kb:-0} / 1024 ))
}

# Check local disk free space against MIN_LOCAL_FREE_MB (or custom threshold)
check_free_space() {
  local target_path="$1"
  local min_mb="${2:-$MIN_LOCAL_FREE_MB}"
  local mode="${3:-warn}"   # warn | fail
  local avail
  avail="$(free_disk_mb "$target_path")"
  if [ "$avail" -lt "$min_mb" ]; then
    if [ "$mode" = "fail" ]; then
      die "Insufficient local disk space on ${target_path}: ${avail} MiB free (minimum required: ${min_mb} MiB)."
    else
      log_warn "Low local disk space on ${target_path}: ${avail} MiB free (recommended minimum: ${min_mb} MiB)."
    fi
    return 1
  fi
  return 0
}

# Detect if a path is currently an active mount point (NFS or FUSE, macOS or Linux)
is_mounted() {
  local mp="$1"
  [ -n "$mp" ] || return 1
  local norm="${mp%/}"
  # Resolve symlinks like macOS /var -> /private/var or /tmp -> /private/tmp
  local canon="$norm"
  if [ -d "$norm" ]; then
    canon="$(cd "$norm" 2>/dev/null && pwd -P || echo "$norm")"
  fi
  if is_linux && [ -r /proc/mounts ]; then
    awk -v m1="$norm" -v m2="$canon" '
      {
        p = $2
        gsub(/\\040/, " ", p)
        if (p == m1 || p == m2) found = 1
      }
      END { exit (found ? 0 : 1) }
    ' /proc/mounts
    return $?
  fi
  local mount_cmd="/sbin/mount"
  [ -x "$mount_cmd" ] || mount_cmd="mount"
  "$mount_cmd" | awk -v m1="$norm" -v m2="$canon" '
    {
      idx = index($0, " on ")
      if (idx > 0) {
        rest = substr($0, idx + 4)
        pidx = index(rest, " (")
        if (pidx == 0) pidx = index(rest, " type ")
        if (pidx > 0) {
          mp = substr(rest, 1, pidx - 1)
          if (mp == m1 || mp == m2) found = 1
        }
      }
    }
    END { exit (found ? 0 : 1) }
  '
}

# Check mount responsiveness with a short timeout so scripts never hang on stale NFS
is_mount_responsive() {
  local mp="$1"
  local timeout_sec="${2:-5}"
  python3 - "$mp" "$timeout_sec" <<'PY' >/dev/null 2>&1
import os, subprocess, sys
mp = sys.argv[1]
t = float(sys.argv[2])
try:
    res = subprocess.run(
        ["/bin/ls", "-1A", mp],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        timeout=t,
    )
    sys.exit(0 if res.returncode == 0 else 1)
except (subprocess.TimeoutExpired, OSError):
    sys.exit(1)
PY
}

# Count dirty (pending upload) files inside VFS metadata directory
count_dirty_meta() {
  local meta_root="${VFS_CACHE_DIR}/vfsMeta"
  [ -d "$meta_root" ] || { echo 0; return 0; }
  python3 - "$meta_root" <<'PY'
import json, os, sys
root = sys.argv[1]
dirty = 0
for dirpath, _, filenames in os.walk(root):
    for fn in filenames:
        fp = os.path.join(dirpath, fn)
        try:
            with open(fp, "r", encoding="utf-8") as f:
                data = json.load(f)
            if data.get("Dirty") is True:
                dirty += 1
        except Exception:
            pass
print(dirty)
PY
}

# Restrict sensitive config/credential files to owner read/write only (0600)
ensure_private_file() {
  local f="$1"
  if [ -f "$f" ]; then
    chmod 0600 "$f" 2>/dev/null || true
  fi
}

# Validate that an addr string binds to loopback only (127.0.0.1, localhost, or [::1])
is_loopback_addr() {
  local addr="$1"
  case "$addr" in
    127.0.0.1:*|localhost:*|\[::1\]:*) return 0 ;;
    *) return 1 ;;
  esac
}

# Probe TCP connectivity without external tools (uses Python 3 stdlib)
check_network() {
  local host="${1:-$NETWORK_CHECK_HOST}"
  local port="${2:-$NETWORK_CHECK_PORT}"
  python3 - "$host" "$port" <<'PY' >/dev/null 2>&1
import socket, sys
host = sys.argv[1]
port = int(sys.argv[2])
try:
    with socket.create_connection((host, port), timeout=5):
        sys.exit(0)
except OSError:
    sys.exit(1)
PY
}

# Ensure random loopback RC credentials exist with mode 0600 (never uses --rc-no-auth)
ensure_rc_env() {
  if [ "${RC_ENABLED:-true}" != "true" ]; then
    return 0
  fi
  if [ -f "$RC_ENV_FILE" ]; then
    chmod 0600 "$RC_ENV_FILE" 2>/dev/null || true
    # shellcheck disable=SC1090
    . "$RC_ENV_FILE"
    if [ -n "${RC_USER:-}" ] && [ -n "${RC_PASS:-}" ]; then
      return 0
    fi
  fi
  mkdir -p "$(dirname "$RC_ENV_FILE")"
  local pass
  pass="$(python3 -c 'import secrets; print(secrets.token_urlsafe(24))')"
  local old_umask
  old_umask="$(umask)"
  umask 077
  cat > "$RC_ENV_FILE" <<EOF
RC_USER="cloudstore"
RC_PASS="${pass}"
EOF
  umask "$old_umask"
  chmod 0600 "$RC_ENV_FILE"
  # shellcheck disable=SC1090
  . "$RC_ENV_FILE"
}

# Call rclone loopback RC endpoint; returns JSON on stdout or non-zero on failure
rc_api() {
  local endpoint="$1"
  local body="${2:-{}}"
  [ "${RC_ENABLED:-true}" = "true" ] || return 1
  [ -f "$RC_ENV_FILE" ] || return 1
  # shellcheck disable=SC1090
  . "$RC_ENV_FILE"
  [ -n "${RC_USER:-}" ] && [ -n "${RC_PASS:-}" ] || return 1
  curl -fsS -m 5 \
    -u "${RC_USER}:${RC_PASS}" \
    -H "Content-Type: application/json" \
    -d "$body" \
    "http://${RC_ADDR}/${endpoint}" 2>/dev/null
}

# Convert comma-separated DEFAULT_EXCLUDES into --exclude flags via a stdout newline list
# Callers read carefully for Bash 3.2 compatibility.
emit_exclude_flags() {
  local excludes="${1:-$DEFAULT_EXCLUDES}"
  [ -n "$excludes" ] || return 0
  local IFS=','
  local pat
  for pat in $excludes; do
    [ -n "$pat" ] || continue
    printf '%s\n' "--exclude"
    printf '%s\n' "$pat"
  done
}

# Return JSON list of advertised hashes for a remote (or local filesystem)
remote_hashes_json() {
  local spec="$1"
  if [[ "$spec" == *:* ]]; then
    local root="${spec%%:*}:"
    rc_cmd backend features "$root" 2>/dev/null | python3 -c '
import json, sys
try:
    print(json.dumps(json.load(sys.stdin).get("Hashes", [])))
except Exception:
    print("[]")
' 2>/dev/null || echo "[]"
  else
    # Local backend supports standard hashes
    echo '["md5","sha1","sha256"]'
  fi
}

# Check whether two specs share at least one common hash algorithm
specs_share_hash() {
  local src="$1"
  local dst="$2"
  local h1 h2
  h1="$(remote_hashes_json "$src")"
  h2="$(remote_hashes_json "$dst")"
  python3 - "$h1" "$h2" <<'PY' >/dev/null 2>&1
import json, sys
a = {x.lower() for x in json.loads(sys.argv[1])}
b = {x.lower() for x in json.loads(sys.argv[2])}
sys.exit(0 if (a & b) else 1)
PY
}

# Check whether a remote backend supports MD5/SHA/etc hashes (returns 0 if hashes exist)
remote_has_hashes() {
  local remote_spec="$1"
  local hashes
  hashes="$(remote_hashes_json "$remote_spec")"
  python3 - "$hashes" <<'PY' >/dev/null 2>&1
import json, sys
sys.exit(0 if len(json.loads(sys.argv[1])) > 0 else 1)
PY
}

# Human-readable byte size via Python 3
human_bytes() {
  python3 - "$1" <<'PY'
import sys
n = float(sys.argv[1])
for u in ["B", "KiB", "MiB", "GiB", "TiB"]:
    if n < 1024 or u == "TiB":
        print(f"{n:.2f} {u}" if u != "B" else f"{int(n)} B")
        break
    n /= 1024.0
PY
}

# Verify a local or remote copy cleanly using rclone check.
# Uses checksums whenever src and dst share a common hash algorithm; otherwise falls back to --size-only with warning.
verify_pair() {
  local src="$1"
  local dst="$2"
  local use_excludes="${3:-true}"
  local args=("check" "$src" "$dst" "--one-way" "--stats=0")
  if [ "$use_excludes" = "true" ] && [ -n "${DEFAULT_EXCLUDES:-}" ]; then
    local IFS=','
    local pat
    for pat in $DEFAULT_EXCLUDES; do
      [ -n "$pat" ] && args+=("--exclude" "$pat")
    done
  fi

  if specs_share_hash "$src" "$dst"; then
    log_info "Verifying with checksums: ${src} -> ${dst}"
  else
    log_warn "No common hash algorithm between source and destination; falling back to --size-only verification."
    args+=("--size-only")
  fi

  rc_cmd "${args[@]}"
}

# Acquire a portable single-instance mkdir lock; caller releases with release_lock
acquire_lock() {
  local lock_dir="$1"
  if mkdir "$lock_dir" 2>/dev/null; then
    echo "$$" > "${lock_dir}/pid"
    return 0
  fi
  if [ -f "${lock_dir}/pid" ]; then
    local old_pid
    old_pid="$(cat "${lock_dir}/pid" 2>/dev/null || true)"
    if [ -n "$old_pid" ] && ! kill -0 "$old_pid" 2>/dev/null; then
      log_warn "Removing stale lock ${lock_dir} (dead PID ${old_pid})."
      rm -rf "$lock_dir"
      if mkdir "$lock_dir" 2>/dev/null; then
        echo "$$" > "${lock_dir}/pid"
        return 0
      fi
    fi
  fi
  return 1
}

release_lock() {
  local lock_dir="$1"
  [ -d "$lock_dir" ] && rm -rf "$lock_dir"
}

# Timestamp string for trash/backup paths
timestamp_now() {
  date '+%Y%m%d-%H%M%S'
}
