#!/usr/bin/env bash
# Cross-platform, network-aware rclone mount runner:
#   - macOS: rclone nfsmount (built-in loopback NFSv3, no FUSE/kext/Homebrew)
#   - Linux: rclone mount (FUSE3)
# Runs in foreground in --daemon mode (used by LaunchAgent / systemd user unit).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TOOLKIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_COMPONENT="mount"
# shellcheck disable=SC1091
. "${TOOLKIT_ROOT}/lib/common.sh"
load_config
require_rclone

DAEMON_MODE="false"
FOREGROUND_MODE="false"

while [ $# -gt 0 ]; do
  case "$1" in
    --daemon)     DAEMON_MODE="true"; FOREGROUND_MODE="true" ;;
    --foreground) FOREGROUND_MODE="true" ;;
    -h|--help)
      echo "Usage: cloudstore mount [--daemon|--foreground]"
      exit 0
      ;;
    *)
      die "Unknown option for mount: $1"
      ;;
  esac
  shift
done

EFFECTIVE_MOUNT_MODE="$(resolve_mount_mode)"
case "$EFFECTIVE_MOUNT_MODE" in
  nfsmount|fuse) ;;
  *) die "Unsupported MOUNT_MODE='${EFFECTIVE_MOUNT_MODE}'. Use 'auto', 'nfsmount', or 'fuse'." ;;
esac

# Verify FUSE dependency clearly on Linux FUSE mounts
if [ "$EFFECTIVE_MOUNT_MODE" = "fuse" ] && is_linux; then
  if ! command -v fusermount3 >/dev/null 2>&1 && ! command -v fusermount >/dev/null 2>&1; then
    die "FUSE3 is required on Linux for rclone mount. Install with: sudo apt install fuse3 (Debian/Ubuntu) or sudo dnf install fuse3 (Fedora) or sudo pacman -S fuse3 (Arch)."
  fi
fi

LOCK_DIR="${STATE_DIR}/mount.lock"
if ! acquire_lock "$LOCK_DIR"; then
  if is_mounted "$MOUNT_POINT"; then
    log_info "Already mounted at ${MOUNT_POINT}."
    exit 0
  fi
  die "Another mount process holds ${LOCK_DIR}. Check logs or wait a moment."
fi

cleanup_lock() {
  release_lock "$LOCK_DIR"
}
trap cleanup_lock EXIT INT TERM

# Resolve remote spec and verify configuration exists
PRIMARY_SPEC="$(resolve_primary_spec)"
PRIMARY_NAME="${PRIMARY_SPEC%%:*}"

if ! remote_exists "$PRIMARY_NAME"; then
  msg="Remote '${PRIMARY_NAME}' is not configured in ${RCLONE_CONFIG}. Run 'python3 cloudstore.py setup' first."
  if [ "$DAEMON_MODE" = "true" ]; then
    log_warn "$msg Polling every 60s until configured..."
    while ! remote_exists "$PRIMARY_NAME"; do
      sleep 60
      load_config
      PRIMARY_SPEC="$(resolve_primary_spec)"
      PRIMARY_NAME="${PRIMARY_SPEC%%:*}"
    done
    log_info "Remote '${PRIMARY_NAME}' detected; proceeding to mount."
  else
    die "$msg"
  fi
fi

# Enforce localhost-only NFS binding by default (prevents LAN exposure)
if [ "$EFFECTIVE_MOUNT_MODE" = "nfsmount" ] && ! is_loopback_addr "${NFS_BIND_ADDR:-127.0.0.1:0}" && [ "${ALLOW_NON_LOCAL_NFS:-false}" != "true" ]; then
  die "REFUSED: NFS_BIND_ADDR='${NFS_BIND_ADDR}' is not a loopback address. Keep it on 127.0.0.1:0 (or localhost:port)."
fi
if [ "${RC_ENABLED:-true}" = "true" ] && ! is_loopback_addr "${RC_ADDR:-127.0.0.1:5572}"; then
  die "REFUSED: RC_ADDR='${RC_ADDR}' is not a loopback address. Keep it on 127.0.0.1:<port>."
fi

# Ensure rclone.conf (contains OAuth tokens) is private to current user
ensure_private_file "$RCLONE_CONFIG"

REMOTE_BACKEND="$(effective_remote_type "$PRIMARY_NAME" 2>/dev/null || echo "unknown")"

# Check local disk headroom before mounting (warn only; allow mount so user can offload!)
check_free_space "$VFS_CACHE_DIR" "$MIN_LOCAL_FREE_MB" "warn" || true

# Check if already mounted and responsive (timeout-bounded so stale mounts never hang)
if is_mounted "$MOUNT_POINT"; then
  if is_mount_responsive "$MOUNT_POINT" 5; then
    log_info "Mount point ${MOUNT_POINT} is already mounted and healthy."
    exit 0
  fi
  log_warn "Mount point ${MOUNT_POINT} appears stale/unresponsive; attempting force unmount before remount."
  unmount_path "$MOUNT_POINT" "true" || true
  sleep 2
fi

mkdir -p "$MOUNT_POINT" "$VFS_CACHE_DIR" "$LOG_DIR"
rotate_log "$MOUNT_LOG_FILE"

# Wait for network if remote is non-local
wait_for_network() {
  if [ "$REMOTE_BACKEND" = "local" ]; then
    return 0
  fi
  local delay="${NETWORK_RETRY_MIN_SEC:-5}"
  local max_delay="${NETWORK_RETRY_MAX_SEC:-60}"
  while ! check_network "$NETWORK_CHECK_HOST" "$NETWORK_CHECK_PORT"; do
    log_warn "Network unreachable (${NETWORK_CHECK_HOST}:${NETWORK_CHECK_PORT}). Retrying in ${delay}s..."
    if [ "$DAEMON_MODE" != "true" ]; then
      die "Cannot mount ${PRIMARY_SPEC}: network appears offline."
    fi
    sleep "$delay"
    delay=$((delay * 2))
    if [ "$delay" -gt "$max_delay" ]; then
      delay="$max_delay"
    fi
  done
}

# Build rclone mount/nfsmount arguments
build_mount_args() {
  local subcmd="nfsmount"
  [ "$EFFECTIVE_MOUNT_MODE" = "fuse" ] && subcmd="mount"

  MOUNT_ARGS=(
    "$subcmd"
    "$PRIMARY_SPEC"
    "$MOUNT_POINT"
    "--config" "$RCLONE_CONFIG"
    "--cache-dir" "$VFS_CACHE_DIR"
    "--vfs-cache-mode" "$VFS_CACHE_MODE"
    "--vfs-cache-max-size" "$VFS_CACHE_MAX_SIZE"
    "--vfs-cache-max-age" "$VFS_CACHE_MAX_AGE"
    "--vfs-cache-min-free-space" "$VFS_CACHE_MIN_FREE_SPACE"
    "--vfs-cache-poll-interval" "$VFS_CACHE_POLL_INTERVAL"
    "--vfs-write-back" "$VFS_WRITE_BACK"
    "--vfs-read-chunk-size" "$VFS_READ_CHUNK_SIZE"
    "--vfs-read-chunk-size-limit" "$VFS_READ_CHUNK_SIZE_LIMIT"
    "--vfs-read-ahead" "$VFS_READ_AHEAD"
    "--buffer-size" "$BUFFER_SIZE"
    "--dir-cache-time" "$DIR_CACHE_TIME"
    "--poll-interval" "$POLL_INTERVAL"
    "--attr-timeout" "$ATTR_TIMEOUT"
    "--low-level-retries" "${LOW_LEVEL_RETRIES:-10}"
    "--retries" "${RETRIES:-5}"
    "--retries-sleep" "${RETRIES_SLEEP:-5s}"
    "--contimeout" "${CONTIMEOUT:-15s}"
    "--timeout" "${IO_TIMEOUT:-60s}"
    "--log-file" "$MOUNT_LOG_FILE"
    "--log-level" "${MOUNT_LOG_LEVEL:-INFO}"
  )

  if [ "$EFFECTIVE_MOUNT_MODE" = "nfsmount" ]; then
    MOUNT_ARGS+=(
      "--addr" "${NFS_BIND_ADDR:-127.0.0.1:0}"
      "--volname" "$VOLUME_NAME"
    )
  fi

  # Apply Google Drive specific safety/performance flags only on drive backends
  if [ "$REMOTE_BACKEND" = "drive" ]; then
    MOUNT_ARGS+=(
      "--drive-use-trash=${DRIVE_USE_TRASH}"
      "--drive-chunk-size=${DRIVE_CHUNK_SIZE}"
    )
  fi

  # Enable authenticated loopback RC via env vars (keeps credentials out of `ps` args!)
  if [ "${RC_ENABLED:-true}" = "true" ]; then
    ensure_rc_env
    export RCLONE_RC_USER="$RC_USER"
    export RCLONE_RC_PASS="$RC_PASS"
    MOUNT_ARGS+=(
      "--rc"
      "--rc-addr" "$RC_ADDR"
    )
  fi

  # Optional comma-separated extra flags
  if [ -n "${EXTRA_MOUNT_FLAGS:-}" ]; then
    local IFS=','
    local fl
    for fl in $EXTRA_MOUNT_FLAGS; do
      [ -n "$fl" ] && MOUNT_ARGS+=("$fl")
    done
  fi
}

if [ "$DAEMON_MODE" = "true" ]; then
  log_info "Starting daemon ${EFFECTIVE_MOUNT_MODE} supervisor for ${PRIMARY_SPEC} (${REMOTE_BACKEND}) -> ${MOUNT_POINT}"
  wait_for_network
  build_mount_args
  log_info "Mounting ${PRIMARY_SPEC} at ${MOUNT_POINT} (mode: ${EFFECTIVE_MOUNT_MODE}, cache cap: ${VFS_CACHE_MAX_SIZE}, min free: ${VFS_CACHE_MIN_FREE_SPACE})"
  "$RCLONE_BIN" "${MOUNT_ARGS[@]}" &
  RCLONE_PID=$!
  echo "$RCLONE_PID" > "${STATE_DIR}/mount.pid"
  trap 'kill -TERM "$RCLONE_PID" 2>/dev/null || true; wait "$RCLONE_PID" 2>/dev/null || true; rm -f "${STATE_DIR}/mount.pid"; cleanup_lock' INT TERM
  wait "$RCLONE_PID"
  RC=$?
  rm -f "${STATE_DIR}/mount.pid"
  log_warn "rclone ${EFFECTIVE_MOUNT_MODE} exited with code ${RC}."
  exit "$RC"
fi

if [ "$FOREGROUND_MODE" = "true" ]; then
  wait_for_network
  build_mount_args
  log_info "Mounting ${PRIMARY_SPEC} (${REMOTE_BACKEND}, mode: ${EFFECTIVE_MOUNT_MODE}) at ${MOUNT_POINT} in foreground..."
  echo "$$" > "${STATE_DIR}/mount.pid"
  trap 'rm -f "${STATE_DIR}/mount.pid"; cleanup_lock' EXIT INT TERM
  "$RCLONE_BIN" "${MOUNT_ARGS[@]}"
  exit $?
fi

# Interactive background mount
wait_for_network
build_mount_args
log_info "Mounting ${PRIMARY_SPEC} (${REMOTE_BACKEND}, mode: ${EFFECTIVE_MOUNT_MODE}) at ${MOUNT_POINT} (cache cap: ${VFS_CACHE_MAX_SIZE}, min free: ${VFS_CACHE_MIN_FREE_SPACE})..."
nohup "$RCLONE_BIN" "${MOUNT_ARGS[@]}" >/dev/null 2>&1 &
RCLONE_PID=$!
echo "$RCLONE_PID" > "${STATE_DIR}/mount.pid"

# Wait up to 15 seconds for mount to appear
tries=0
while [ "$tries" -lt 30 ]; do
  if is_mounted "$MOUNT_POINT"; then
    log_info "Mounted successfully at ${MOUNT_POINT} (mode: ${EFFECTIVE_MOUNT_MODE}, PID ${RCLONE_PID})."
    rm -f "${LOCK_DIR}/pid"
    exit 0
  fi
  if ! kill -0 "$RCLONE_PID" 2>/dev/null; then
    rm -f "${STATE_DIR}/mount.pid"
    log_error "rclone ${EFFECTIVE_MOUNT_MODE} exited early. Last 20 lines of ${MOUNT_LOG_FILE}:"
    tail -n 20 "$MOUNT_LOG_FILE" >&2 || true
    exit 1
  fi
  sleep 0.5
  tries=$((tries + 1))
done

log_warn "Mount process (PID ${RCLONE_PID}) is running, but ${MOUNT_POINT} did not appear within 15s. Check: cloudstore logs mount"
exit 1
