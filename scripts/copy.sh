#!/usr/bin/env bash
# Verified copy command with --backup-dir protection against accidental overwrites.
# Never modifies or deletes source files.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TOOLKIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_COMPONENT="copy"
# shellcheck disable=SC1091
. "${TOOLKIT_ROOT}/lib/common.sh"
load_config
require_rclone

DRY_RUN="false"
NO_VERIFY="false"
NO_EXCLUDES="false"
SRC=""
DST=""

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run|-n)   DRY_RUN="true" ;;
    --no-verify)    NO_VERIFY="true" ;;
    --no-excludes)  NO_EXCLUDES="true" ;;
    -h|--help)
      echo "Usage: cloudstore copy <src> <dst> [--dry-run] [--no-verify] [--no-excludes]"
      echo "  Note: use 'primary:path' as shorthand for your configured primary remote."
      exit 0
      ;;
    *)
      if [ -z "$SRC" ]; then
        SRC="$1"
      elif [ -z "$DST" ]; then
        DST="$1"
      else
        die "Unexpected extra argument: $1"
      fi
      ;;
  esac
  shift
done

[ -n "$SRC" ] && [ -n "$DST" ] || die "Usage: cloudstore copy <src> <dst> [--dry-run] [--no-verify]"

expand_shorthand() {
  case "$1" in
    primary:*) resolve_primary_path "${1#primary:}" ;;
    *)         echo "$1" ;;
  esac
}

SRC="$(expand_shorthand "$SRC")"
DST="$(expand_shorthand "$DST")"

# Local destination free-space warning
if [[ "$DST" != *:* ]]; then
  check_free_space "$DST" "$MIN_LOCAL_FREE_MB" "warn" || true
fi

ARGS=("copy" "$SRC" "$DST" "--stats=15s" "--stats-one-line")

if [ "$NO_EXCLUDES" != "true" ] && [ -n "${DEFAULT_EXCLUDES:-}" ]; then
  local_ifs="$IFS"
  IFS=','
  for pat in $DEFAULT_EXCLUDES; do
    [ -n "$pat" ] && ARGS+=("--exclude" "$pat")
  done
  IFS="$local_ifs"
fi

# Accidental overwrite protection when copying to a remote
if [[ "$DST" == *:* ]]; then
  # Only add backup-dir when dst is not already inside trash
  case "$DST" in
    *"${TRASH_SUBDIR}"*) ;;
    *)
      BACKUP_DIR="$(resolve_trash_dir "copy-overwrite")"
      ARGS+=("--backup-dir" "$BACKUP_DIR")
      log_info "Overwrite protection enabled (--backup-dir ${BACKUP_DIR})"
      ;;
  esac
fi

if [ "$DRY_RUN" = "true" ]; then
  ARGS+=("--dry-run")
  log_info "DRY RUN: copying ${SRC} -> ${DST}"
else
  log_info "Copying ${SRC} -> ${DST}"
fi

rc_cmd "${ARGS[@]}"

if [ "$DRY_RUN" = "true" ]; then
  log_info "Dry run complete (no files changed)."
  exit 0
fi

if [ "$NO_VERIFY" = "true" ]; then
  log_warn "Skipping verification (--no-verify requested)."
  exit 0
fi

USE_EXC="true"
[ "$NO_EXCLUDES" = "true" ] && USE_EXC="false"
log_info "Verifying copied data..."
verify_pair "$SRC" "$DST" "$USE_EXC"
log_info "Copy and verification succeeded: ${SRC} -> ${DST}"
