#!/usr/bin/env bash
# Restore cloud-stored data back to a local directory with pre-flight free-space protection & verification.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TOOLKIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_COMPONENT="restore"
# shellcheck disable=SC1091
. "${TOOLKIT_ROOT}/lib/common.sh"
load_config
require_rclone

EXECUTE="false"
ASSUME_YES="false"
REMOTE_REL=""
LOCAL_DST=""

while [ $# -gt 0 ]; do
  case "$1" in
    --execute) EXECUTE="true" ;;
    --yes|-y)  ASSUME_YES="true" ;;
    -h|--help)
      echo "Usage: cloudstore restore <remote_rel_path> <local_destination> [--execute] [--yes]"
      echo "  Checks available local disk space BEFORE downloading so your SSD cannot fill up."
      exit 0
      ;;
    *)
      if [ -z "$REMOTE_REL" ]; then
        REMOTE_REL="$1"
      elif [ -z "$LOCAL_DST" ]; then
        LOCAL_DST="$1"
      else
        die "Unexpected extra argument: $1"
      fi
      ;;
  esac
  shift
done

[ -n "$REMOTE_REL" ] && [ -n "$LOCAL_DST" ] || die "Usage: cloudstore restore <remote_rel_path> <local_destination> [--execute]"

REMOTE_SRC="$(resolve_primary_path "$REMOTE_REL")"

# Compute remote size via rclone size --json
log_info "Checking remote size for ${REMOTE_SRC} ..."
SIZE_JSON="$(rc_cmd size "$REMOTE_SRC" --json 2>/dev/null || true)"
if [ -z "$SIZE_JSON" ]; then
  die "Could not inspect remote path ${REMOTE_SRC}. Verify it exists and network is reachable."
fi

REMOTE_BYTES="$(python3 -c 'import json,sys; print(int(json.loads(sys.argv[1]).get("bytes",0)))' "$SIZE_JSON")"
REMOTE_COUNT="$(python3 -c 'import json,sys; print(int(json.loads(sys.argv[1]).get("count",0)))' "$SIZE_JSON")"
REMOTE_MB=$(( (REMOTE_BYTES + 1048575) / 1048576 ))
REMOTE_HUMAN="$(human_bytes "$REMOTE_BYTES")"

AVAIL_MB="$(free_disk_mb "$LOCAL_DST")"
REQUIRED_MB=$(( REMOTE_MB + MIN_LOCAL_FREE_MB ))

log_info "Restore plan:"
log_info "  Remote source:   ${REMOTE_SRC} (${REMOTE_COUNT} file(s), ${REMOTE_HUMAN})"
log_info "  Local dest:      ${LOCAL_DST}"
log_info "  Local free now:  ${AVAIL_MB} MiB"
log_info "  Required w/buf:  ${REQUIRED_MB} MiB (data ${REMOTE_MB} MiB + safety reserve ${MIN_LOCAL_FREE_MB} MiB)"

if [ "$AVAIL_MB" -lt "$REQUIRED_MB" ]; then
  die "REFUSED: Not enough free space to restore safely. Need ${REQUIRED_MB} MiB, have ${AVAIL_MB} MiB free."
fi

# Handle case where LOCAL_DST is a symlink pointing to CloudDrive
if [ -L "$LOCAL_DST" ]; then
  TARGET="$(readlink "$LOCAL_DST")"
  log_warn "${LOCAL_DST} is currently a symlink -> ${TARGET}."
  if [ "$EXECUTE" = "true" ]; then
    if [ "$ASSUME_YES" != "true" ]; then
      [ -t 0 ] || die "Non-interactive shell: pass --yes to replace symlink ${LOCAL_DST} with local copy."
      printf 'Replace symlink %s (-> %s) with restored local copy? [y/N]: ' "$LOCAL_DST" "$TARGET"
      read -r ans
      [ "$ans" = "y" ] || [ "$ans" = "Y" ] || { log_info "Aborted."; exit 0; }
    fi
  fi
fi

if [ "$EXECUTE" != "true" ]; then
  log_info "DRY RUN mode (pass --execute to restore). Remote copy is never deleted."
  rc_cmd copy "$REMOTE_SRC" "$LOCAL_DST" --dry-run --stats=0
  exit 0
fi

# If replacing a symlink, restore into a temp sibling directory FIRST, verify, then swap!
if [ -L "$LOCAL_DST" ]; then
  PARENT_DIR="$(cd "$(dirname "$LOCAL_DST")" && pwd)"
  BASE_NAME="$(basename "$LOCAL_DST")"
  STAGE_DST="${PARENT_DIR}/.${BASE_NAME}.cloudstore-restore-$(timestamp_now)"
  log_info "Restoring into staging dir ${STAGE_DST} before replacing symlink..."
  mkdir -p "$STAGE_DST"
  rc_cmd copy "$REMOTE_SRC" "$STAGE_DST" --stats=15s --stats-one-line
  verify_pair "$REMOTE_SRC" "$STAGE_DST" "false"
  rm "$LOCAL_DST"
  mv "$STAGE_DST" "$LOCAL_DST"
  log_info "Restored and verified at ${LOCAL_DST} (symlink replaced). Remote copy preserved."
  exit 0
fi

mkdir -p "$LOCAL_DST"
rc_cmd copy "$REMOTE_SRC" "$LOCAL_DST" --stats=15s --stats-one-line
verify_pair "$REMOTE_SRC" "$LOCAL_DST" "false"
log_info "Restore and verification PASSED: ${REMOTE_SRC} -> ${LOCAL_DST} (remote copy preserved)."
