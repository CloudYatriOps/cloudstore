#!/usr/bin/env bash
# Provider-to-provider / NAS migration tool with backup-dir protection and full verification.
# Does NOT delete data from source provider.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TOOLKIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_COMPONENT="migrate"
# shellcheck disable=SC1091
. "${TOOLKIT_ROOT}/lib/common.sh"
load_config
require_rclone

EXECUTE="false"
NO_EXCLUDES="false"
SRC_SPEC=""
DST_SPEC=""

while [ $# -gt 0 ]; do
  case "$1" in
    --execute)     EXECUTE="true" ;;
    --no-excludes) NO_EXCLUDES="true" ;;
    -h|--help)
      cat <<'EOF'
Usage: cloudstore migrate <src_remote:path> <dst_remote:path> [--execute] [--no-excludes]

Copies data directly from one remote provider (e.g. primary: or gdrive:MacStorage)
to another provider or NAS (e.g. b2_backup:mac-archive or nas_sftp:/volume1/MacStorage),
verifies every file, and preserves any overwritten destination files in a backup dir.

Default is --dry-run preview. Source data is NEVER deleted.
After verified migration, run: cloudstore switch-provider <new_remote> <new_root>
EOF
      exit 0
      ;;
    *)
      if [ -z "$SRC_SPEC" ]; then
        SRC_SPEC="$1"
      elif [ -z "$DST_SPEC" ]; then
        DST_SPEC="$1"
      else
        die "Unexpected extra argument: $1"
      fi
      ;;
  esac
  shift
done

[ -n "$SRC_SPEC" ] && [ -n "$DST_SPEC" ] || die "Usage: cloudstore migrate <src_remote:path> <dst_remote:path> [--execute]"

if [ "$SRC_SPEC" = "primary:" ]; then
  SRC_SPEC="$(resolve_primary_spec)"
fi
case "$SRC_SPEC" in
  primary:*) SRC_SPEC="$(resolve_primary_path "${SRC_SPEC#primary:}")" ;;
esac

# Validate remote names exist
SRC_NAME="${SRC_SPEC%%:*}"
DST_NAME="${DST_SPEC%%:*}"
[[ "$SRC_SPEC" == *:* ]] && remote_exists "$SRC_NAME" || die "Source remote '${SRC_NAME}' not found in ${RCLONE_CONFIG}."
[[ "$DST_SPEC" == *:* ]] && remote_exists "$DST_NAME" || die "Destination remote '${DST_NAME}' not found in ${RCLONE_CONFIG}."

log_info "Migration plan:"
log_info "  Source:      ${SRC_SPEC} (type: $(effective_remote_type "$SRC_NAME" 2>/dev/null || echo unknown))"
log_info "  Destination: ${DST_SPEC} (type: $(effective_remote_type "$DST_NAME" 2>/dev/null || echo unknown))"
log_info "  Execute:     ${EXECUTE} (source is NEVER deleted)"

ARGS=("copy" "$SRC_SPEC" "$DST_SPEC" "--stats=15s" "--stats-one-line")
if [ "$NO_EXCLUDES" != "true" ] && [ -n "${DEFAULT_EXCLUDES:-}" ]; then
  old_ifs="$IFS"
  IFS=','
  for pat in $DEFAULT_EXCLUDES; do
    [ -n "$pat" ] && ARGS+=("--exclude" "$pat")
  done
  IFS="$old_ifs"
fi

if [ "$EXECUTE" != "true" ]; then
  ARGS+=("--dry-run")
  log_info "DRY RUN migration preview (pass --execute to actually migrate)."
  rc_cmd "${ARGS[@]}"
  exit 0
fi

# Backup dir on destination root to avoid silent overwrites
DST_ROOT="${DST_SPEC%%:*}:"
TS="$(timestamp_now)"
BACKUP_DIR="${DST_ROOT}${TRASH_SUBDIR}/${TS}-migrate-overwrite"
ARGS+=("--backup-dir" "$BACKUP_DIR")

log_info "Phase 1/2: Copying ${SRC_SPEC} -> ${DST_SPEC} (--backup-dir ${BACKUP_DIR})"
rc_cmd "${ARGS[@]}"

log_info "Phase 2/2: Verifying migrated data..."
USE_EXC="true"
[ "$NO_EXCLUDES" = "true" ] && USE_EXC="false"
verify_pair "$SRC_SPEC" "$DST_SPEC" "$USE_EXC"

log_info "Migration and verification PASSED!"
log_info "Next steps (when ready to cut over):"
log_info "  1. Unmount current storage:    cloudstore unmount"
log_info "  2. Switch provider alias:      cloudstore switch-provider ${DST_NAME} <new_root_subpath>"
log_info "  3. Remount at same path:       cloudstore mount"
log_info "  4. Your ~/CloudDrive path and all existing symlinks remain unchanged!"
