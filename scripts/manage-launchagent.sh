#!/usr/bin/env bash
# Manage the single LaunchAgent for login auto-mount and network reconnect.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TOOLKIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_COMPONENT="launchagent"
# shellcheck disable=SC1091
. "${TOOLKIT_ROOT}/lib/common.sh"
load_config

LABEL="com.local.cloudstorage.mount"
LAUNCH_AGENTS_DIR="${HOME}/Library/LaunchAgents"
PLIST_PATH="${LAUNCH_AGENTS_DIR}/${LABEL}.plist"
TEMPLATE_PATH="${TOOLKIT_ROOT}/launchd/${LABEL}.plist.template"
LAUNCHCTL="/bin/launchctl"
UID_NUM="$(id -u)"

ACTION="${1:-status}"

render_plist() {
  [ -f "$TEMPLATE_PATH" ] || die "Missing plist template: ${TEMPLATE_PATH}"
  mkdir -p "$LAUNCH_AGENTS_DIR" "$LOG_DIR"
  python3 - "$TEMPLATE_PATH" "$PLIST_PATH" "$TOOLKIT_ROOT" "$HOME" "$ACTIVE_CONF_FILE" "$LOG_DIR" <<'PY'
import sys
tmpl_path, out_path, root, home, conf, log_dir = sys.argv[1:7]
with open(tmpl_path, "r", encoding="utf-8") as f:
    text = f.read()
text = (
    text.replace("__TOOLKIT_ROOT__", root)
        .replace("__HOME__", home)
        .replace("__CONF_FILE__", conf)
        .replace("__LOG_DIR__", log_dir)
)
with open(out_path, "w", encoding="utf-8") as f:
    f.write(text)
PY
  plutil -lint "$PLIST_PATH" >/dev/null
}

case "$ACTION" in
  install)
    render_plist
    log_info "Rendered and validated ${PLIST_PATH}"
    "$LAUNCHCTL" bootout "gui/${UID_NUM}" "$PLIST_PATH" 2>/dev/null || true
    "$LAUNCHCTL" bootstrap "gui/${UID_NUM}" "$PLIST_PATH"
    "$LAUNCHCTL" enable "gui/${UID_NUM}/${LABEL}" 2>/dev/null || true
    log_info "LaunchAgent installed and started (${LABEL})."
    ;;
  uninstall)
    "$LAUNCHCTL" bootout "gui/${UID_NUM}" "$PLIST_PATH" 2>/dev/null || true
    rm -f "$PLIST_PATH"
    log_info "LaunchAgent removed (${LABEL})."
    ;;
  restart)
    [ -f "$PLIST_PATH" ] || die "LaunchAgent not installed. Run: cloudstore launchagent install"
    "$LAUNCHCTL" kickstart -k "gui/${UID_NUM}/${LABEL}"
    log_info "LaunchAgent restarted (${LABEL})."
    ;;
  status)
    if [ -f "$PLIST_PATH" ]; then
      echo "Plist: ${PLIST_PATH} (installed)"
      "$LAUNCHCTL" print "gui/${UID_NUM}/${LABEL}" 2>/dev/null | head -n 20 || echo "Service is not currently loaded."
    else
      echo "LaunchAgent is not installed."
    fi
    ;;
  *)
    die "Usage: cloudstore launchagent <install|uninstall|restart|status>"
    ;;
esac
