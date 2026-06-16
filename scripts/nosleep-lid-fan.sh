#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=nosleep-lid-common.sh
source "${SCRIPT_DIR}/nosleep-lid-common.sh"

LABEL="com.mac-nosleep.lid-fan"
INSTALL_DIR="${HOME}/bin"
NOSLEEP_SCRIPT="${INSTALL_DIR}/nosleep"
WATCHER_SCRIPT="${INSTALL_DIR}/nosleep-lid-fan-watcher.sh"
COMMON_SCRIPT="${INSTALL_DIR}/nosleep-lid-common.sh"
MANAGER_SCRIPT="${INSTALL_DIR}/nosleep-lid-fan.sh"
PLIST_PATH="${HOME}/Library/LaunchAgents/${LABEL}.plist"

usage() {
  cat <<USAGE
Usage:
  nosleep-lid-fan.sh start   # Install and run lid-close fan watcher
  nosleep-lid-fan.sh stop    # Stop watcher and restore saved/auto fan preset
  nosleep-lid-fan.sh status  # Show watcher and lid state
USAGE
}

start_watcher() {
  load_config
  mkdir -p "${STATE_DIR}" "${HOME}/Library/LaunchAgents" "${INSTALL_DIR}"
  cp "${SCRIPT_DIR}/nosleep-lid-common.sh" "${COMMON_SCRIPT}"
  cp "${SCRIPT_DIR}/nosleep-lid-fan-watcher.sh" "${WATCHER_SCRIPT}"
  cp "${SCRIPT_DIR}/nosleep-lid-fan.sh" "${MANAGER_SCRIPT}"
  if [[ -f "${SCRIPT_DIR}/nosleep" ]]; then
    cp "${SCRIPT_DIR}/nosleep" "${NOSLEEP_SCRIPT}"
    chmod +x "${NOSLEEP_SCRIPT}"
  fi
  chmod +x "${COMMON_SCRIPT}" "${WATCHER_SCRIPT}" "${MANAGER_SCRIPT}"
  if bool_true "${DIM_ON_CLOSE}"; then
    ensure_brightness_cli || echo "Warning: brightness CLI setup failed; lid-close dimming may not work."
  fi

  cat > "${PLIST_PATH}" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${LABEL}</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>${WATCHER_SCRIPT}</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>${HOME}/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>${LOG_FILE}</string>
  <key>StandardErrorPath</key>
  <string>${LOG_FILE}</string>
</dict>
</plist>
PLIST

  launchctl bootout "gui/$(id -u)/${LABEL}" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "${PLIST_PATH}"
  launchctl enable "gui/$(id -u)/${LABEL}"
  launchctl kickstart -k "gui/$(id -u)/${LABEL}"

  if lid_closed; then
    if bool_true "${REQUIRE_AC_WHEN_CLOSED}" && ! ac_power_connected; then
      echo "Lid is closed and AC is not connected; refusing closed-lid no-sleep."
      record_event "ac_required_start_blocked" "lid=closed power=battery"
      return 1
    fi
    save_fan_preset_for_lid_close
    save_brightness || true
    set_brightness_zero || true
    apply_fan_max 1 || true
    record_event "lid_closed" "fans=max brightness=0"
    echo "Lid is closed: fans 100%, brightness 0% now."
  fi

  log "lid-close watcher started"
  echo "Lid-close fan watcher started."
}

stop_watcher() {
  launchctl bootout "gui/$(id -u)/${LABEL}" 2>/dev/null || true
  rm -f "${PLIST_PATH}"

  restore_saved_fan_preset || true
  restore_brightness || true
  log "lid-close watcher stopped"
  echo "Lid-close fan watcher stopped."
}

show_status() {
  echo "== lid-close fan watcher =="
  if watcher_running; then
    echo "Watcher: running (${LABEL})"
  else
    echo "Watcher: not running"
  fi

  if lid_closed; then
    echo "Lid: closed"
  else
    echo "Lid: open"
  fi

  if [[ -f "${SAVED_PRESET_FILE}" ]]; then
    echo "Saved fan preset: $(cat "${SAVED_PRESET_FILE}")"
  else
    echo "Saved fan preset: (none)"
  fi

  if [[ -f "${LAST_USER_PRESET_FILE}" ]]; then
    echo "Last user fan preset: $(cat "${LAST_USER_PRESET_FILE}")"
  fi

  if [[ -f "${SAVED_BRIGHTNESS_FILE}" ]]; then
    echo "Saved brightness: $(cat "${SAVED_BRIGHTNESS_FILE}")"
  fi

  if [[ -d "/Applications/${MACS_FAN_APP}.app" ]]; then
    echo "Active fan preset: $(defaults read com.crystalidea.macsfancontrol ActivePreset 2>/dev/null || echo unknown)"
  else
    echo "Macs Fan Control: not installed"
  fi

  if [[ -x "${BRIGHTNESS_BIN}" ]]; then
    echo "Current brightness: $(read_brightness 2>/dev/null || echo unknown)"
  fi

  if [[ -f "${LOG_FILE}" ]]; then
    echo
    echo "Recent watcher log:"
    tail -8 "${LOG_FILE}" || true
  fi
}

cmd="${1:-status}"
case "${cmd}" in
  start) start_watcher ;;
  stop) stop_watcher ;;
  status) show_status ;;
  -h|--help|help) usage ;;
  *)
    echo "Unknown command: ${cmd}" >&2
    usage
    exit 1
    ;;
esac
