#!/usr/bin/env bash
# Standalone upload/copy verification tool using rclone check.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TOOLKIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_COMPONENT="verify"
# shellcheck disable=SC1091
. "${TOOLKIT_ROOT}/lib/common.sh"
load_config
require_rclone

NO_EXCLUDES="false"
SRC=""
DST=""

while [ $# -gt 0 ]; do
  case "$1" in
    --no-excludes) NO_EXCLUDES="true" ;;
    -h|--help)
      echo "Usage: cloudstore verify <src> <dst> [--no-excludes]"
      echo "  Use 'primary:path' as shorthand for your configured primary remote."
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

[ -n "$SRC" ] && [ -n "$DST" ] || die "Usage: cloudstore verify <src> <dst> [--no-excludes]"

expand_shorthand() {
  case "$1" in
    primary:*) resolve_primary_path "${1#primary:}" ;;
    *)         echo "$1" ;;
  esac
}

SRC="$(expand_shorthand "$SRC")"
DST="$(expand_shorthand "$DST")"

USE_EXC="true"
[ "$NO_EXCLUDES" = "true" ] && USE_EXC="false"

verify_pair "$SRC" "$DST" "$USE_EXC"
log_info "Verification PASSED: ${SRC} matches ${DST}."
