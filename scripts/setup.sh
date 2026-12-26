#!/usr/bin/env bash
# Interactive setup bootstrap for Cloud Storage Toolkit (NO Homebrew, safe for existing data).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TOOLKIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_COMPONENT="setup"
# shellcheck disable=SC1091
. "${TOOLKIT_ROOT}/lib/common.sh"

USER_CONF_DIR="${HOME}/.config/cloudstore"
USER_CONF="${USER_CONF_DIR}/cloud-storage.conf"

echo "=== Cloud Storage Toolkit Setup ==="
echo "Toolkit root: ${TOOLKIT_ROOT}"
echo ""

# 1. Ensure rclone is installed (checksum-verified, no Homebrew)
if [ ! -x "${HOME}/.local/bin/rclone" ]; then
  echo "[1/5] Installing rclone (no Homebrew)..."
  "${TOOLKIT_ROOT}/scripts/install-rclone.sh"
else
  echo "[1/5] rclone already installed: $("${HOME}/.local/bin/rclone" version | head -n 1)"
fi

# 2. Ensure per-user config exists (never overwrites an existing config!)
mkdir -p "$USER_CONF_DIR"
if [ ! -f "$USER_CONF" ]; then
  cp "${TOOLKIT_ROOT}/config/cloud-storage.conf.example" "$USER_CONF"
  echo "[2/5] Created user config at ${USER_CONF}"
else
  echo "[2/5] Keeping existing user config at ${USER_CONF}"
fi

CLOUDSTORE_CONF="$USER_CONF" load_config
require_rclone

# 3. Ensure runtime dirs and mount point exist
mkdir -p "$MOUNT_POINT" "$VFS_CACHE_DIR" "$LOG_DIR" "$(dirname "$RCLONE_CONFIG")"
ensure_rc_env
ensure_private_file "$RCLONE_CONFIG"
echo "[3/5] Verified directories:"
echo "      Mount point: ${MOUNT_POINT}"
echo "      VFS cache:   ${VFS_CACHE_DIR} (target cap: ${VFS_CACHE_MAX_SIZE}, min free floor: ${VFS_CACHE_MIN_FREE_SPACE})"
echo "      Logs:        ${LOG_DIR}"
echo "      Free space:  $(free_disk_mb "$VFS_CACHE_DIR") MiB"

# 4. Guide Google Drive OAuth remote configuration if missing
echo ""
if remote_exists "$PROVIDER_REMOTE"; then
  echo "[4/5] Remote '${PROVIDER_REMOTE}' is already configured in ${RCLONE_CONFIG}."
else
  echo "[4/5] Remote '${PROVIDER_REMOTE}' is NOT yet configured."
  echo "      Tip: For best speed/quotas, create your own Google Cloud OAuth Client ID first"
  echo "      (see ${TOOLKIT_ROOT}/docs/INSTALLATION.md)."
  printf 'Configure Google Drive remote "%s" interactively now? [y/N]: ' "$PROVIDER_REMOTE"
  read -r do_cfg
  if [ "$do_cfg" = "y" ] || [ "$do_cfg" = "Y" ]; then
    "$RCLONE_BIN" --config "$RCLONE_CONFIG" config
  else
    echo "      Skipped. When ready, run: ${RCLONE_BIN} config"
  fi
fi

# Create provider-agnostic alias if underlying remote now exists
if remote_exists "$PROVIDER_REMOTE" && ! remote_exists "$PRIMARY_ALIAS"; then
  if [ -n "$REMOTE_ROOT" ]; then
    target_spec="${PROVIDER_REMOTE}:${REMOTE_ROOT}"
  else
    target_spec="${PROVIDER_REMOTE}:"
  fi
  rc_cmd config create "$PRIMARY_ALIAS" alias "remote=${target_spec}" --non-interactive >/dev/null
  echo "      Created provider-agnostic alias '${PRIMARY_ALIAS}' -> '${target_spec}'"
fi

# 5. Optional LaunchAgent install
echo ""
echo "[5/5] Auto-mount LaunchAgent (single background service, reconnects when online)"
if remote_exists "$PROVIDER_REMOTE"; then
  printf 'Install and start LaunchAgent now? [y/N]: '
  read -r do_la
  if [ "$do_la" = "y" ] || [ "$do_la" = "Y" ]; then
    "${TOOLKIT_ROOT}/scripts/manage-launchagent.sh" install
  else
    echo "      Skipped. Install later with: ${TOOLKIT_ROOT}/bin/cloudstore launchagent install"
  fi
else
  echo "      Skipped until remote '${PROVIDER_REMOTE}' is configured."
fi

echo ""
echo "=== Setup Complete ==="
echo "Convenience tip (optional): add to ~/.zshrc:"
echo "  export PATH=\"${TOOLKIT_ROOT}/bin:\${HOME}/.local/bin:\$PATH\""
echo ""
echo "Next commands:"
echo "  ${TOOLKIT_ROOT}/bin/cloudstore status"
echo "  ${TOOLKIT_ROOT}/bin/cloudstore mount"
echo "  ${TOOLKIT_ROOT}/bin/cloudstore test"
