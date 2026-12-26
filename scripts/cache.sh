#!/usr/bin/env bash
# Inspect or safely purge clean VFS cache files.
# NEVER deletes dirty/un-uploaded cached files unless user explicitly confirms --force.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TOOLKIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_COMPONENT="cache"
# shellcheck disable=SC1091
. "${TOOLKIT_ROOT}/lib/common.sh"
load_config

ACTION="${1:-status}"
shift || true

FORCE="false"
while [ $# -gt 0 ]; do
  case "$1" in
    --force) FORCE="true" ;;
    -h|--help)
      echo "Usage: cloudstore cache <status|purge [--force]>"
      exit 0
      ;;
    *) die "Unknown option: $1" ;;
  esac
  shift
done

show_status() {
  echo "VFS cache dir:    ${VFS_CACHE_DIR}"
  echo "Target max size:  ${VFS_CACHE_MAX_SIZE}"
  echo "Max age:          ${VFS_CACHE_MAX_AGE}"
  echo "Min free floor:   ${VFS_CACHE_MIN_FREE_SPACE}"
  if [ -d "$VFS_CACHE_DIR" ]; then
    echo "Disk usage:       $(du -sh "$VFS_CACHE_DIR" 2>/dev/null | awk '{print $1}')"
    echo "Dirty (un-synced) files: $(count_dirty_meta)"
  else
    echo "Disk usage:       0B (directory not created)"
  fi
  echo "Local free space: $(free_disk_mb "$VFS_CACHE_DIR") MiB"
}

case "$ACTION" in
  status)
    show_status
    ;;
  purge)
    dirty_count="$(count_dirty_meta)"
    if is_mounted "$MOUNT_POINT"; then
      log_info "Mount is active; asking rclone RC to forget directory cache (safe, does not drop dirty writes)."
      if rc_api "vfs/forget" "{}" >/dev/null; then
        log_info "Directory cache forgotten via RC."
      else
        log_warn "RC vfs/forget unavailable."
      fi
      if [ "$dirty_count" -gt 0 ]; then
        die "Refusing to purge VFS cache files while mounted with ${dirty_count} dirty (un-uploaded) file(s). Wait for upload to finish."
      fi
      log_info "To clear all cached file bodies safely, unmount first ('cloudstore unmount') then run 'cloudstore cache purge'."
      exit 0
    fi

    if [ "$dirty_count" -gt 0 ] && [ "$FORCE" != "true" ]; then
      die "REFUSED: Found ${dirty_count} dirty (un-uploaded) file(s) in ${VFS_CACHE_DIR}. Remount so rclone finishes uploading them first! (Passing --force would destroy un-uploaded data.)"
    fi

    if [ -d "$VFS_CACHE_DIR/vfs" ]; then
      before="$(du -sh "$VFS_CACHE_DIR" 2>/dev/null | awk '{print $1}')"
      rm -rf "${VFS_CACHE_DIR}/vfs" "${VFS_CACHE_DIR}/vfsMeta"
      mkdir -p "$VFS_CACHE_DIR"
      log_info "Purged VFS cache (was ${before}). Local free space is now $(free_disk_mb "$VFS_CACHE_DIR") MiB."
    else
      log_info "VFS cache is already empty."
    fi
    ;;
  *)
    die "Unknown cache action: ${ACTION}. Use 'status' or 'purge'."
    ;;
esac
