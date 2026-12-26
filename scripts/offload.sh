#!/usr/bin/env bash
# Safely offload a local folder/file directly to cloud storage (bypasses VFS cache!).
# Safety guarantees:
#   - Dry-run by default unless --execute is passed.
#   - NEVER deletes local source unless remote copy + verification BOTH succeed AND --delete-local is passed.
#   - When --symlink --delete-local is used, atomically moves source aside, creates & validates symlink,
#     and rolls back automatically if symlink creation fails.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TOOLKIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_COMPONENT="offload"
# shellcheck disable=SC1091
. "${TOOLKIT_ROOT}/lib/common.sh"
load_config
require_rclone

EXECUTE="false"
CREATE_SYMLINK="false"
DELETE_LOCAL="false"
ASSUME_YES="false"
NO_EXCLUDES="false"
LOCAL_SRC=""
REMOTE_REL=""

while [ $# -gt 0 ]; do
  case "$1" in
    --execute)      EXECUTE="true" ;;
    --symlink)      CREATE_SYMLINK="true" ;;
    --delete-local) DELETE_LOCAL="true" ;;
    --yes|-y)       ASSUME_YES="true" ;;
    --no-excludes)  NO_EXCLUDES="true" ;;
    -h|--help)
      cat <<'EOF'
Usage:
  cloudstore offload <local_path> <remote_rel_path> [options]

Options:
  --execute       Actually perform upload (default is dry-run preview)
  --symlink       Replace local path with a symlink to ${MOUNT_POINT}/<remote_rel_path>
                  (requires --delete-local)
  --delete-local  Remove local source ONLY after verified remote upload
  --yes           Skip interactive confirmation prompt for local deletion
  --no-excludes   Include macOS metadata files (.DS_Store, ._*, etc.)

Examples:
  # 1. Safe dry-run preview
  cloudstore offload ~/Downloads/BigArchive Archives/BigArchive

  # 2. Upload & verify (keeps local copy untouched)
  cloudstore offload ~/Downloads/BigArchive Archives/BigArchive --execute

  # 3. Upload, verify, replace local folder with symlink to CloudDrive
  cloudstore offload ~/Downloads/BigArchive Archives/BigArchive --execute --delete-local --symlink
EOF
      exit 0
      ;;
    *)
      if [ -z "$LOCAL_SRC" ]; then
        LOCAL_SRC="$1"
      elif [ -z "$REMOTE_REL" ]; then
        REMOTE_REL="$1"
      else
        die "Unexpected extra argument: $1"
      fi
      ;;
  esac
  shift
done

[ -n "$LOCAL_SRC" ] && [ -n "$REMOTE_REL" ] || die "Usage: cloudstore offload <local_path> <remote_rel_path> [--execute] [--delete-local] [--symlink]"

if [ "$CREATE_SYMLINK" = "true" ] && [ "$DELETE_LOCAL" != "true" ]; then
  die "--symlink requires --delete-local (cannot replace an existing path with a symlink while keeping it in place)."
fi

# Resolve source path safely
if [ ! -e "$LOCAL_SRC" ] && [ ! -L "$LOCAL_SRC" ]; then
  die "Local source does not exist: ${LOCAL_SRC}"
fi
if [ -L "$LOCAL_SRC" ]; then
  die "Refusing to offload a symlink: ${LOCAL_SRC} (already pointing to $(readlink "$LOCAL_SRC"))."
fi

ABS_SRC_DIR="$(cd "$(dirname "$LOCAL_SRC")" && pwd)"
ABS_SRC_BASE="$(basename "$LOCAL_SRC")"
ABS_SRC="${ABS_SRC_DIR}/${ABS_SRC_BASE}"

# Refuse offloading critical system roots or mount point itself
case "$ABS_SRC" in
  /|/Users|/System|/Library|/Applications|/bin|/sbin|/usr|/var|"$HOME"|"$MOUNT_POINT"|"$MOUNT_POINT"/*)
    die "REFUSED: Cannot offload protected path: ${ABS_SRC}"
    ;;
esac

REMOTE_REL="${REMOTE_REL#/}"
REMOTE_REL="${REMOTE_REL%/}"
REMOTE_DST="$(resolve_primary_path "$REMOTE_REL")"
LOCAL_MOUNT_TARGET="${MOUNT_POINT}/${REMOTE_REL}"

PRIMARY_SPEC="$(resolve_primary_spec)"
PRIMARY_NAME="${PRIMARY_SPEC%%:*}"
remote_exists "$PRIMARY_NAME" || die "Primary remote '${PRIMARY_NAME}' is not configured. Run 'cloudstore setup'."

# Compute source size
SRC_SIZE="$(du -sh "$ABS_SRC" 2>/dev/null | awk '{print $1}')"
IS_DIR="false"
[ -d "$ABS_SRC" ] && IS_DIR="true"

log_info "Offload plan:"
log_info "  Source (local):    ${ABS_SRC} (${SRC_SIZE})"
log_info "  Destination:       ${REMOTE_DST} (direct stream — bypasses 1G VFS cache)"
log_info "  Delete local:      ${DELETE_LOCAL}"
log_info "  Replace w/symlink: ${CREATE_SYMLINK} -> ${LOCAL_MOUNT_TARGET}"

# Build exclude args
EXC_ARGS=()
if [ "$NO_EXCLUDES" != "true" ] && [ -n "${DEFAULT_EXCLUDES:-}" ]; then
  old_ifs="$IFS"
  IFS=','
  for pat in $DEFAULT_EXCLUDES; do
    [ -n "$pat" ] && EXC_ARGS+=("--exclude" "$pat")
  done
  IFS="$old_ifs"
fi

if [ "$EXECUTE" != "true" ]; then
  log_info "DRY RUN mode (pass --execute to actually upload)."
  if [ "$IS_DIR" = "true" ]; then
    COPY_ARGS=("copy" "$ABS_SRC" "$REMOTE_DST" "--dry-run" "--stats=0")
    if [ "${#EXC_ARGS[@]}" -gt 0 ]; then
      COPY_ARGS+=("${EXC_ARGS[@]}")
    fi
  else
    COPY_ARGS=("copyto" "$ABS_SRC" "$REMOTE_DST" "--dry-run" "--stats=0")
  fi
  rc_cmd "${COPY_ARGS[@]}"
  log_info "Dry run finished. No local or remote files were modified."
  exit 0
fi

# Phase 1: Backup dir for any existing remote files that might be overwritten
BACKUP_DIR="$(resolve_trash_dir "offload-overwrite")"
if [ "$IS_DIR" = "true" ]; then
  COPY_ARGS=("copy" "$ABS_SRC" "$REMOTE_DST" "--backup-dir" "$BACKUP_DIR" "--stats=15s" "--stats-one-line")
  if [ "${#EXC_ARGS[@]}" -gt 0 ]; then
    COPY_ARGS+=("${EXC_ARGS[@]}")
  fi
else
  COPY_ARGS=("copyto" "$ABS_SRC" "$REMOTE_DST" "--backup-dir" "$BACKUP_DIR" "--stats=15s" "--stats-one-line")
fi

log_info "Phase 1/3: Streaming upload to ${REMOTE_DST} ..."
rc_cmd "${COPY_ARGS[@]}"

# Phase 2: Verify upload before touching ANY local file!
log_info "Phase 2/3: Verifying remote upload integrity ..."
USE_EXC="true"
[ "$NO_EXCLUDES" = "true" ] && USE_EXC="false"
if [ "$IS_DIR" = "true" ]; then
  VERIFY_OK="false"
  if verify_pair "$ABS_SRC" "$REMOTE_DST" "$USE_EXC"; then
    VERIFY_OK="true"
  fi
else
  # Single-file verification: compare against parent remote dir filtered to exact filename
  REMOTE_PARENT_REL="$(dirname "$REMOTE_REL")"
  REMOTE_PARENT_BASE="$(basename "$REMOTE_REL")"
  if [ "$REMOTE_PARENT_REL" = "." ]; then
    REMOTE_PARENT="$(resolve_primary_spec)"
  else
    REMOTE_PARENT="$(resolve_primary_path "$REMOTE_PARENT_REL")"
  fi
  VERIFY_OK="false"
  if [ "$ABS_SRC_BASE" = "$REMOTE_PARENT_BASE" ]; then
    if rc_cmd check "$ABS_SRC_DIR" "$REMOTE_PARENT" --one-way --include "/${ABS_SRC_BASE}" --stats=0; then
      VERIFY_OK="true"
    fi
  else
    # Renamed single file: compare exact byte size and MD5 checksum when available
    LOCAL_SIZE="$(stat -f%z "$ABS_SRC")"
    REMOTE_SIZE="$(rc_cmd size "$REMOTE_DST" --json 2>/dev/null | python3 -c 'import json,sys; print(int(json.loads(sys.stdin.read()).get("bytes",-1)))' 2>/dev/null || echo -1)"
    if [ "$LOCAL_SIZE" = "$REMOTE_SIZE" ]; then
      if command -v md5 >/dev/null 2>&1 && specs_share_hash "$ABS_SRC_DIR" "$REMOTE_PARENT"; then
        LOCAL_MD5="$(md5 -q "$ABS_SRC" 2>/dev/null || true)"
        REMOTE_MD5="$(rc_cmd hashsum md5 "$REMOTE_DST" 2>/dev/null | awk '{print $1; exit}' || true)"
        if [ -n "$LOCAL_MD5" ] && [ -n "$REMOTE_MD5" ] && [ "$LOCAL_MD5" = "$REMOTE_MD5" ]; then
          VERIFY_OK="true"
        elif [ -z "$REMOTE_MD5" ]; then
          log_warn "Remote did not return MD5 for renamed file; verified exact byte size (${LOCAL_SIZE} bytes)."
          VERIFY_OK="true"
        fi
      else
        log_warn "Verified renamed single file by exact byte size (${LOCAL_SIZE} bytes)."
        VERIFY_OK="true"
      fi
    fi
  fi
fi
if [ "$VERIFY_OK" != "true" ]; then
  die "VERIFICATION FAILED! Local source ${ABS_SRC} was NOT deleted or altered. Investigate before retrying."
fi
log_info "Verification PASSED: all uploaded files match remote."

if [ "$DELETE_LOCAL" != "true" ]; then
  log_info "Phase 3/3: Local copy preserved at ${ABS_SRC} (pass --delete-local to free SSD space)."
  exit 0
fi

# Phase 3: Confirm and safely remove local copy (with atomic rollback if symlink fails)
if [ "$ASSUME_YES" != "true" ]; then
  if [ ! -t 0 ]; then
    die "Non-interactive shell: pass --yes with --delete-local to confirm deletion of verified local copy."
  fi
  printf '\nRemote verification succeeded for %s -> %s.\n' "$ABS_SRC" "$REMOTE_DST"
  printf 'Local space to reclaim: ~%s\n' "$SRC_SIZE"
  if [ "$CREATE_SYMLINK" = "true" ]; then
    printf 'WARNING: Cloud-only files at %s will require INTERNET ACCESS.\n' "$LOCAL_MOUNT_TARGET"
  fi
  printf 'Type DELETE to remove local source %s: ' "$ABS_SRC"
  read -r confirm
  if [ "$confirm" != "DELETE" ]; then
    log_info "Deletion aborted by user. Local source kept untouched; remote copy remains verified."
    exit 0
  fi
fi

# Atomic stage rename on the same directory/filesystem before deleting
STAGED_LOCAL="${ABS_SRC_DIR}/.${ABS_SRC_BASE}.cloudstore-staged-$(timestamp_now)"
log_info "Staging local source aside: ${STAGED_LOCAL}"
mv "$ABS_SRC" "$STAGED_LOCAL"

if [ "$CREATE_SYMLINK" = "true" ]; then
  if ! ln -s "$LOCAL_MOUNT_TARGET" "$ABS_SRC"; then
    log_error "Symlink creation failed! Rolling back ${STAGED_LOCAL} -> ${ABS_SRC}"
    mv "$STAGED_LOCAL" "$ABS_SRC"
    exit 1
  fi
  if is_mounted "$MOUNT_POINT"; then
    if ! is_mount_responsive "$ABS_SRC" 5; then
      log_warn "Symlink created -> ${LOCAL_MOUNT_TARGET}, waiting briefly for directory cache refresh..."
      sleep 2
      if ! is_mount_responsive "$ABS_SRC" 5; then
        log_error "Mount cannot yet read ${LOCAL_MOUNT_TARGET}; rolling back symlink to protect access!"
        rm -f "$ABS_SRC"
        mv "$STAGED_LOCAL" "$ABS_SRC"
        exit 1
      fi
    fi
  else
    log_warn "Mount point ${MOUNT_POINT} is not currently mounted; symlink created pointing to ${LOCAL_MOUNT_TARGET} (accessible once mounted)."
  fi
fi

log_info "Removing verified local staging copy: ${STAGED_LOCAL}"
rm -rf "$STAGED_LOCAL"

log_info "Offload complete! Local free space is now $(free_disk_mb "$ABS_SRC_DIR") MiB."
if [ "$CREATE_SYMLINK" = "true" ]; then
  log_info "REMINDER: ${ABS_SRC} now points to ${LOCAL_MOUNT_TARGET} (requires internet access when uncached)."
fi
