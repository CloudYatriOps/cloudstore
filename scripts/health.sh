#!/usr/bin/env bash
# Health & status dashboard for mount, free disk space, VFS cache, pending uploads, and logs.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TOOLKIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_COMPONENT="health"
# shellcheck disable=SC1091
. "${TOOLKIT_ROOT}/lib/common.sh"
load_config

echo "=== Cloud Storage Toolkit Status ==="
echo "Config file:      ${ACTIVE_CONF_FILE}"
if [ -x "$RCLONE_BIN" ]; then
  echo "rclone binary:    ${RCLONE_BIN} ($("$RCLONE_BIN" version | head -n 1))"
else
  echo "rclone binary:    MISSING (${RCLONE_BIN})"
fi

PRIMARY_SPEC="$(resolve_primary_spec)"
PRIMARY_NAME="${PRIMARY_SPEC%%:*}"
if remote_exists "$PRIMARY_NAME"; then
  BACKEND="$(effective_remote_type "$PRIMARY_NAME" 2>/dev/null || echo "unknown")"
  echo "Primary remote:   ${PRIMARY_SPEC} (backend: ${BACKEND})"
else
  BACKEND="unconfigured"
  echo "Primary remote:   NOT CONFIGURED (${PRIMARY_NAME} missing in ${RCLONE_CONFIG})"
fi

echo "Mount point:      ${MOUNT_POINT}"
EFFECTIVE_MOUNT_MODE="$(resolve_mount_mode)"
echo "Mount mode:       ${EFFECTIVE_MOUNT_MODE} (platform: $(uname -s) $(uname -m))"
if [ "$EFFECTIVE_MOUNT_MODE" = "nfsmount" ]; then
  echo "NFS bind addr:    ${NFS_BIND_ADDR:-127.0.0.1:0} (localhost-only)"
fi
if is_mounted "$MOUNT_POINT"; then
  echo "Mount state:      MOUNTED"
  if is_mount_responsive "$MOUNT_POINT" 5; then
    echo "Mount responsive: YES"
  else
    echo "Mount responsive: NO (stale or unreachable)"
  fi
else
  echo "Mount state:      NOT MOUNTED"
fi

if [ -f "$RCLONE_CONFIG" ]; then
  RCLONE_PERM="$(file_mode_octal "$RCLONE_CONFIG")"
  echo "rclone.conf mode: ${RCLONE_PERM} (recommended: 600)"
fi

if [ -f "${STATE_DIR}/mount.pid" ]; then
  mpid="$(cat "${STATE_DIR}/mount.pid" 2>/dev/null || true)"
  if [ -n "$mpid" ] && kill -0 "$mpid" 2>/dev/null; then
    echo "Mount PID:        ${mpid} (running)"
  else
    echo "Mount PID:        ${mpid:-none} (stale pid file)"
  fi
fi

# Network status (skip for local backend)
if [ "$BACKEND" = "local" ]; then
  echo "Network check:    SKIPPED (local backend)"
elif check_network "$NETWORK_CHECK_HOST" "$NETWORK_CHECK_PORT"; then
  echo "Network check:    ONLINE (${NETWORK_CHECK_HOST}:${NETWORK_CHECK_PORT})"
else
  echo "Network check:    OFFLINE (${NETWORK_CHECK_HOST}:${NETWORK_CHECK_PORT})"
fi

# Local disk free space
FREE_MB="$(free_disk_mb "$VFS_CACHE_DIR")"
echo ""
echo "=== Local Disk & VFS Cache ==="
echo "Local free space: ${FREE_MB} MiB (min guardrail: ${MIN_LOCAL_FREE_MB} MiB; rclone floor: ${VFS_CACHE_MIN_FREE_SPACE})"
echo "Cache directory:  ${VFS_CACHE_DIR}"
echo "Cache target:     ${VFS_CACHE_MAX_SIZE} (max age: ${VFS_CACHE_MAX_AGE}, mode: ${VFS_CACHE_MODE})"
if [ -d "$VFS_CACHE_DIR" ]; then
  CACHE_USAGE="$(du -sh "$VFS_CACHE_DIR" 2>/dev/null | awk '{print $1}')"
  echo "Cache disk used:  ${CACHE_USAGE:-0B}"
  echo "Dirty meta files: $(count_dirty_meta)"
fi

# Live RC stats when mounted
STATS_JSON="$(rc_api "vfs/stats" "{}" 2>/dev/null || true)"
if [ -n "$STATS_JSON" ]; then
  python3 - "$STATS_JSON" <<'PY'
import json, sys
try:
    d = json.loads(sys.argv[1])
    dc = d.get("diskCache", {}) or {}
    used = int(dc.get("bytesUsed", 0) or 0)
    files = int(dc.get("files", 0) or 0)
    in_prog = int(dc.get("uploadsInProgress", 0) or 0)
    queued = int(dc.get("uploadsQueued", 0) or 0)
    errored = int(dc.get("erroredFiles", 0) or 0)
    oof = dc.get("outOfSpace", False)
    def fmt(n):
        for u in ["B", "KiB", "MiB", "GiB"]:
            if n < 1024 or u == "GiB":
                return f"{n:.2f} {u}" if u != "B" else f"{int(n)} B"
            n /= 1024.0
    print(f"VFS active files: {files} ({fmt(used)})")
    print(f"Uploads pending:  {in_prog} in progress, {queued} queued")
    print(f"Errored files:    {errored}")
    print(f"Out of space:     {oof}")
except Exception as exc:
    print(f"RC stats parse error: {exc}")
PY
else
  echo "Live RC stats:    unavailable (mount not running or RC disabled)"
fi

# Recent errors
echo ""
echo "=== Recent Errors (last 5) ==="
if [ -f "$MOUNT_LOG_FILE" ]; then
  ERRS="$(grep -E 'ERROR|CRITICAL|Failed' "$MOUNT_LOG_FILE" 2>/dev/null | tail -n 5 || true)"
  if [ -n "$ERRS" ]; then
    echo "$ERRS"
  else
    echo "None in ${MOUNT_LOG_FILE}"
  fi
else
  echo "No mount log yet."
fi

# Platform-native startup service status
if is_macos; then
  PLIST_PATH="${HOME}/Library/LaunchAgents/com.local.cloudstorage.mount.plist"
  echo ""
  echo "=== Startup Service (macOS LaunchAgent) ==="
  if [ -f "$PLIST_PATH" ]; then
    echo "Installed:        ${PLIST_PATH}"
  else
    echo "Installed:        NO (run 'cloudstore service install' to auto-mount at login)"
  fi
else
  UNIT_PATH="${HOME}/.config/systemd/user/cloudstore-mount.service"
  echo ""
  echo "=== Startup Service (Linux systemd user unit) ==="
  if [ -f "$UNIT_PATH" ]; then
    echo "Installed:        ${UNIT_PATH}"
  else
    echo "Installed:        NO (run 'cloudstore service install' to auto-mount at login)"
  fi
fi
