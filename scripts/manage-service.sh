#!/usr/bin/env bash
# Cross-platform startup service manager:
#   - macOS: delegates to scripts/manage-launchagent.sh (LaunchAgent)
#   - Linux: manages systemd user service (~/.config/systemd/user/cloudstore-mount.service)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TOOLKIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
LOG_COMPONENT="service"
# shellcheck disable=SC1091
. "${TOOLKIT_ROOT}/lib/common.sh"
load_config

ACTION="${1:-status}"

if is_macos; then
  exec "${TOOLKIT_ROOT}/scripts/manage-launchagent.sh" "$ACTION"
fi

if ! is_linux; then
  die "Unsupported OS for service management: $(uname -s)"
fi

UNIT_NAME="cloudstore-mount.service"
USER_SYSTEMD_DIR="${HOME}/.config/systemd/user"
UNIT_PATH="${USER_SYSTEMD_DIR}/${UNIT_NAME}"
TEMPLATE_PATH="${TOOLKIT_ROOT}/systemd/${UNIT_NAME}.template"

render_unit() {
  [ -f "$TEMPLATE_PATH" ] || die "Missing systemd unit template: ${TEMPLATE_PATH}"
  mkdir -p "$USER_SYSTEMD_DIR" "$LOG_DIR"
  python3 - "$TEMPLATE_PATH" "$UNIT_PATH" "$TOOLKIT_ROOT" "$HOME" "$ACTIVE_CONF_FILE" "$LOG_DIR" <<'PY'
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
  if command -v systemd-analyze >/dev/null 2>&1; then
    systemd-analyze --user verify "$UNIT_PATH" >/dev/null 2>&1 || log_warn "systemd-analyze reported warnings for ${UNIT_PATH} (check unit syntax if needed)."
  fi
}

has_systemctl_user() {
  command -v systemctl >/dev/null 2>&1 && systemctl --user status >/dev/null 2>&1
}

case "$ACTION" in
  render)
    render_unit
    log_info "Rendered systemd user unit at ${UNIT_PATH}"
    ;;
  install)
    render_unit
    if has_systemctl_user; then
      systemctl --user daemon-reload
      systemctl --user enable --now "$UNIT_NAME"
      log_info "systemd user service enabled and started (${UNIT_NAME})."
      log_info "Tip: To keep running after logout, run: sudo loginctl enable-linger \"$(whoami)\""
    else
      log_warn "Rendered ${UNIT_PATH}, but 'systemctl --user' bus is not active in this session."
      log_warn "On a normal desktop/SSH login session, run: systemctl --user daemon-reload && systemctl --user enable --now ${UNIT_NAME}"
    fi
    ;;
  uninstall)
    if has_systemctl_user; then
      systemctl --user disable --now "$UNIT_NAME" 2>/dev/null || true
      systemctl --user daemon-reload 2>/dev/null || true
    fi
    rm -f "$UNIT_PATH"
    log_info "systemd user service removed (${UNIT_NAME})."
    ;;
  restart)
    [ -f "$UNIT_PATH" ] || die "systemd user service not installed. Run: cloudstore service install"
    if has_systemctl_user; then
      systemctl --user restart "$UNIT_NAME"
      log_info "systemd user service restarted (${UNIT_NAME})."
    else
      die "'systemctl --user' bus is not active in this session."
    fi
    ;;
  status)
    if [ -f "$UNIT_PATH" ]; then
      echo "Unit: ${UNIT_PATH} (installed)"
      if has_systemctl_user; then
        systemctl --user status "$UNIT_NAME" --no-pager 2>/dev/null | head -n 20 || true
      else
        echo "Note: 'systemctl --user' bus is not active in this session."
      fi
    else
      echo "systemd user service is not installed."
    fi
    ;;
  *)
    die "Usage: cloudstore service <install|uninstall|restart|status|render>"
    ;;
esac
