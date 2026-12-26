#!/usr/bin/env bash
# Safely unmount the virtual cloud disk, protecting pending (un-uploaded) writes.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TOOLKIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_COMPONENT="unmount"
# shellcheck disable=SC1091
. "${TOOLKIT_ROOT}/lib/common.sh"
load_config

FORCE="false"
while [ $# -gt 0 ]; do
  case "$1" in
    --force) FORCE="true" ;;
    -h|--help)
      echo "Usage: cloudstore unmount [--force]"
      exit 0
      ;;
    *) die "Unknown option for unmount: $1" ;;
  esac
  shift
done

# Check pending uploads via loopback RC before unmounting
check_pending_uploads() {
  local json
  json="$(rc_api "vfs/stats" "{}" 2>/dev/null || true)"
  [ -n "$json" ] || return 0
  python3 - "$json" <<'PY'
import json, sys
try:
    d = json.loads(sys.argv[1])
    dc = d.get("diskCache", {}) or {}
    in_prog = int(dc.get("uploadsInProgress", 0) or 0)
    queued = int(dc.get("uploadsQueued", 0) or 0)
    print(f"{in_prog} {queued}")
except Exception:
    print("0 0")
PY
}

if is_mounted "$MOUNT_POINT"; then
  pending="$(check_pending_uploads)"
  in_prog="$(echo "$pending" | awk '{print $1}')"
  queued="$(echo "$pending" | awk '{print $2}')"
  dirty_meta="$(count_dirty_meta)"
  if [ "${in_prog:-0}" -gt 0 ] || [ "${queued:-0}" -gt 0 ] || [ "${dirty_meta:-0}" -gt 0 ]; then
    if [ "$FORCE" != "true" ]; then
      die "Refusing to unmount: ${in_prog:-0} upload(s) in progress, ${queued:-0} queued, ${dirty_meta:-0} dirty cache file(s). Wait for uploads to finish (check 'cloudstore status'), or pass --force."
    else
      log_warn "Force-unmounting with pending writes (in-progress=${in_prog:-0}, queued=${queued:-0}, dirty-meta=${dirty_meta:-0}). Local VFS cache retains dirty files until next mount."
    fi
  fi

  log_info "Unmounting ${MOUNT_POINT}..."
  if ! /sbin/umount "$MOUNT_POINT" 2>/dev/null; then
    if [ "$FORCE" = "true" ]; then
      log_warn "Normal umount failed; trying /sbin/umount -f ${MOUNT_POINT}"
      /sbin/umount -f "$MOUNT_POINT" || /usr/sbin/diskutil unmount force "$MOUNT_POINT" || true
    else
      die "Failed to unmount ${MOUNT_POINT} (possibly busy). Close Finder windows/terminals inside it or pass --force."
    fi
  fi
fi

# Stop tracked rclone nfsmount process cleanly (SIGTERM triggers graceful shutdown)
if [ -f "${STATE_DIR}/mount.pid" ]; then
  pid="$(cat "${STATE_DIR}/mount.pid" 2>/dev/null || true)"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    log_info "Stopping rclone nfsmount PID ${pid}..."
    kill -TERM "$pid" 2>/dev/null || true
    waited=0
    while kill -0 "$pid" 2>/dev/null && [ "$waited" -lt 20 ]; do
      sleep 0.5
      waited=$((waited + 1))
    done
    if kill -0 "$pid" 2>/dev/null && [ "$FORCE" = "true" ]; then
      log_warn "PID ${pid} did not stop cleanly; sending SIGKILL."
      kill -KILL "$pid" 2>/dev/null || true
    fi
  fi
  rm -f "${STATE_DIR}/mount.pid"
fi

# Clean stale lock if mount process is gone
if [ -d "${STATE_DIR}/mount.lock" ]; then
  release_lock "${STATE_DIR}/mount.lock"
fi

log_info "Unmounted cleanly."
