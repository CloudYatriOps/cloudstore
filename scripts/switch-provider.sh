#!/usr/bin/env bash
# Re-point the provider-agnostic PRIMARY_ALIAS without changing MOUNT_POINT or symlinks.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TOOLKIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_COMPONENT="switch-provider"
# shellcheck disable=SC1091
. "${TOOLKIT_ROOT}/lib/common.sh"
load_config
require_rclone

NEW_REMOTE="${1:-}"
if [ $# -ge 2 ]; then
  NEW_ROOT="$2"
else
  NEW_ROOT="$REMOTE_ROOT"
fi

if [ -z "$NEW_REMOTE" ] || [ "$NEW_REMOTE" = "-h" ] || [ "$NEW_REMOTE" = "--help" ]; then
  echo "Usage: cloudstore switch-provider <new_rclone_remote> [remote_root_subpath]"
  echo "Example: cloudstore switch-provider nas_sftp /volume1/MacStorage"
  echo "Example: cloudstore switch-provider gdrive MacStorage"
  exit 0
fi

NEW_REMOTE="${NEW_REMOTE%:}"
NEW_ROOT="${NEW_ROOT%/}"

remote_exists "$NEW_REMOTE" || die "Remote '${NEW_REMOTE}' does not exist in ${RCLONE_CONFIG}. Configure it first with 'rclone config'."

if [ "$NEW_REMOTE" = "$PRIMARY_ALIAS" ]; then
  die "Cannot point alias '${PRIMARY_ALIAS}' to itself."
fi

if is_mounted "$MOUNT_POINT"; then
  die "Mount point ${MOUNT_POINT} is currently mounted. Run 'cloudstore unmount' before switching providers."
fi

if [ -n "$NEW_ROOT" ]; then
  TARGET_SPEC="${NEW_REMOTE}:${NEW_ROOT}"
else
  TARGET_SPEC="${NEW_REMOTE}:"
fi

log_info "Updating rclone alias '${PRIMARY_ALIAS}' -> '${TARGET_SPEC}'"
if remote_exists "$PRIMARY_ALIAS"; then
  rc_cmd config update "$PRIMARY_ALIAS" "remote" "$TARGET_SPEC" --non-interactive >/dev/null
else
  rc_cmd config create "$PRIMARY_ALIAS" alias "remote=${TARGET_SPEC}" --non-interactive >/dev/null
fi

# Persist PROVIDER_REMOTE & REMOTE_ROOT into active user config if writable (not the example template)
TARGET_CONF="$ACTIVE_CONF_FILE"
if [ "$TARGET_CONF" = "${TOOLKIT_ROOT}/config/cloud-storage.conf.example" ]; then
  mkdir -p "${HOME}/.config/cloudstore"
  TARGET_CONF="${HOME}/.config/cloudstore/cloud-storage.conf"
  cp "${TOOLKIT_ROOT}/config/cloud-storage.conf.example" "$TARGET_CONF"
  log_info "Created user config at ${TARGET_CONF}"
fi

python3 - "$TARGET_CONF" "$NEW_REMOTE" "$NEW_ROOT" <<'PY'
import re, sys
path, new_remote, new_root = sys.argv[1], sys.argv[2], sys.argv[3]
with open(path, "r", encoding="utf-8") as f:
    text = f.read()
text = re.sub(r'^PROVIDER_REMOTE=.*$', f'PROVIDER_REMOTE="{new_remote}"', text, flags=re.M)
text = re.sub(r'^REMOTE_ROOT=.*$', f'REMOTE_ROOT="{new_root}"', text, flags=re.M)
with open(path, "w", encoding="utf-8") as f:
    f.write(text)
PY

log_info "Switched primary provider to ${TARGET_SPEC} (via alias ${PRIMARY_ALIAS}:)."
log_info "Mount point ${MOUNT_POINT} and all symlinks are unchanged. Run 'cloudstore mount' to activate."
