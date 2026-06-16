#!/usr/bin/env bash
# Shared helpers for NoSleep CLI, lid watcher, fan, brightness, and pmset state.

MACS_FAN_APP="Macs Fan Control"
PRESET_AUTO="Predefined:0"
PRESET_MAX="Predefined:1"
# Explicit 100% constant RPM for both fans (Macs Fan Control clamps to hardware max).
PRESET_MAX_RPM="Unsaved:VU5TQVZFRHwxLDY1MDB8MSw2NTAw"

STATE_DIR="${HOME}/.config/nosleep"
CONFIG_FILE="${STATE_DIR}/config"
LOG_FILE="${STATE_DIR}/nosleep.log"
PMSET_BEFORE_FILE="${STATE_DIR}/pmset-before.txt"
STATE_FILE="${STATE_DIR}/state"
LAST_EVENT_FILE="${STATE_DIR}/last-event"
TIMER_PID_FILE="${STATE_DIR}/timer.pid"
SAVED_PRESET_FILE="${STATE_DIR}/saved-fan-preset"
LAST_USER_PRESET_FILE="${STATE_DIR}/last-user-fan-preset"
SAVED_BRIGHTNESS_FILE="${STATE_DIR}/saved-brightness"
BRIGHTNESS_BIN="${HOME}/bin/brightness"
SUDOERS_FILE="/etc/sudoers.d/toggle-nosleep"
LAUNCH_LABEL="com.mac-nosleep.lid-fan"
LAUNCH_AGENT_PATH="${HOME}/Library/LaunchAgents/${LAUNCH_LABEL}.plist"

REQUIRE_AC_WHEN_CLOSED=true
DIM_ON_CLOSE=true
ENABLE_FAN_CONTROL=true
POLL_INTERVAL=2
REASSERT_INTERVAL=15
MAX_CLOSED_MINUTES=240
ENABLE_NOTIFICATIONS=true

ensure_state_dir() {
  mkdir -p "${STATE_DIR}"
}

write_default_config() {
  ensure_state_dir
  if [[ -f "${CONFIG_FILE}" ]]; then
    return 0
  fi
  cat > "${CONFIG_FILE}" <<'CONFIG'
REQUIRE_AC_WHEN_CLOSED=true
DIM_ON_CLOSE=true
ENABLE_FAN_CONTROL=true
POLL_INTERVAL=2
REASSERT_INTERVAL=15
MAX_CLOSED_MINUTES=240
ENABLE_NOTIFICATIONS=true
CONFIG
}

load_config() {
  write_default_config
  # shellcheck source=/dev/null
  source "${CONFIG_FILE}"
}

bool_true() {
  case "${1:-}" in
    1|true|TRUE|yes|YES|on|ON) return 0 ;;
    *) return 1 ;;
  esac
}

log() {
  ensure_state_dir
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "${LOG_FILE}"
}

record_event() {
  ensure_state_dir
  printf '%s\n' "$1" > "${LAST_EVENT_FILE}"
  log "event=$1 ${2:-}"
}

notify() {
  load_config
  if ! bool_true "${ENABLE_NOTIFICATIONS}" || [[ "${QUIET:-}" == "1" ]]; then
    return 0
  fi
  local title="$1"
  local message="${2:-}"
  osascript <<APPLESCRIPT >/dev/null 2>&1 || true
display notification "${message}" with title "${title}" sound name "Glass"
APPLESCRIPT
}

nosleep_enabled() {
  [[ "$(pmset -g 2>/dev/null | awk '/SleepDisabled/ {print $2; exit}')" == "1" ]]
}

run_pmset() {
  sudo /usr/bin/pmset "$@"
}

require_sudoers() {
  if [[ -f "${SUDOERS_FILE}" ]]; then
    return 0
  fi
  echo "Passwordless sudo for pmset is not installed." >&2
  echo "Run once: bash ${HOME}/bin/install-nosleep-sudoers.sh" >&2
  return 1
}

save_pmset_snapshot() {
  ensure_state_dir
  if [[ -f "${PMSET_BEFORE_FILE}" ]]; then
    log "pmset snapshot already exists at ${PMSET_BEFORE_FILE}; keeping original"
    return 0
  fi
  pmset -g custom > "${PMSET_BEFORE_FILE}"
  printf '# nosleep SleepDisabled %s\n' "$(pmset -g 2>/dev/null | awk '/SleepDisabled/ {print $2; exit}')" >> "${PMSET_BEFORE_FILE}"
  log "saved pmset snapshot to ${PMSET_BEFORE_FILE}"
}

restore_pmset_snapshot() {
  if [[ ! -f "${PMSET_BEFORE_FILE}" ]]; then
    log "pmset snapshot missing; only clearing disablesleep"
    run_pmset -a disablesleep 0
    return 0
  fi

  local restore_file
  restore_file="$(mktemp)"
  awk '
    /^Battery Power:/ {domain="-b"; next}
    /^AC Power:/ {domain="-c"; next}
    /^UPS Power:/ {domain="-u"; next}
    /^[[:space:]]+[A-Za-z0-9_]+[[:space:]]+[-A-Za-z0-9.]+[[:space:]]*$/ {
      if (domain != "") {
        key=$1
        value=$2
        print domain, key, value
      }
    }
  ' "${PMSET_BEFORE_FILE}" > "${restore_file}"

  while read -r domain key value; do
    [[ -n "${domain:-}" && -n "${key:-}" && -n "${value:-}" ]] || continue
    run_pmset "${domain}" "${key}" "${value}" || log "failed restoring pmset ${domain} ${key} ${value}"
  done < "${restore_file}"

  local saved_sleep_disabled
  saved_sleep_disabled="$(awk '/^# nosleep SleepDisabled / {print $4; exit}' "${PMSET_BEFORE_FILE}")"
  [[ -n "${saved_sleep_disabled}" ]] || saved_sleep_disabled="0"
  run_pmset -a disablesleep "${saved_sleep_disabled}" || log "failed restoring disablesleep ${saved_sleep_disabled}"

  rm -f "${restore_file}" "${PMSET_BEFORE_FILE}"
  log "restored pmset snapshot"
}

set_pmset_nosleep() {
  run_pmset -a disablesleep 1
  run_pmset -a displaysleep 0
  run_pmset -b sleep 0
  run_pmset -c sleep 0
  log "applied no-sleep pmset settings"
}

write_state() {
  ensure_state_dir
  local mode="$1"
  local expires_at="${2:-}"
  cat > "${STATE_FILE}" <<STATE
NOSLEEP_ON=1
MODE=${mode}
EXPIRES_AT=${expires_at}
REQUIRE_AC_WHEN_CLOSED=${REQUIRE_AC_WHEN_CLOSED}
STATE
}

clear_state() {
  rm -f "${STATE_FILE}" "${TIMER_PID_FILE}"
}

watcher_running() {
  launchctl print "gui/$(id -u)/${LAUNCH_LABEL}" >/dev/null 2>&1
}

power_source() {
  pmset -g batt 2>/dev/null | awk -F"'" '/Now drawing from/ {print $2; exit}'
}

ac_power_connected() {
  [[ "$(power_source)" == "AC Power" ]]
}

battery_percent() {
  pmset -g batt 2>/dev/null | awk 'match($0, /[0-9]+%/) {print substr($0, RSTART, RLENGTH - 1); exit}'
}

lid_closed() {
  local state
  state="$(ioreg -r -k AppleClamshellState -d 1 2>/dev/null \
    | awk -F'= ' '/AppleClamshellState/ {gsub(/ /, "", $2); print $2; exit}')"
  [[ "${state}" == "Yes" ]]
}

lid_state() {
  if lid_closed; then
    echo "closed"
  else
    echo "open"
  fi
}

is_max_fan_preset() {
  local preset="$1"
  [[ "${preset}" == "${PRESET_MAX}" ]] || [[ "${preset}" == "${PRESET_MAX_RPM}" ]]
}

ensure_brightness_cli() {
  mkdir -p "${HOME}/bin"

  if [[ -x "${BRIGHTNESS_BIN}" ]]; then
    if "${BRIGHTNESS_BIN}" -l >/dev/null 2>&1; then
      return 0
    fi
  fi

  local tmpdir
  tmpdir="$(mktemp -d)"
  if ! git clone --depth 1 https://github.com/nriley/brightness.git "${tmpdir}/brightness" >/dev/null 2>&1; then
    log "brightness CLI: git clone failed"
    rm -rf "${tmpdir}"
    return 1
  fi
  if ! make -C "${tmpdir}/brightness" >/dev/null 2>&1; then
    log "brightness CLI: build failed"
    rm -rf "${tmpdir}"
    return 1
  fi
  cp "${tmpdir}/brightness/brightness" "${BRIGHTNESS_BIN}"
  chmod +x "${BRIGHTNESS_BIN}"
  rm -rf "${tmpdir}"
  log "brightness CLI installed at ${BRIGHTNESS_BIN}"
}

read_brightness() {
  if [[ ! -x "${BRIGHTNESS_BIN}" ]]; then
    return 1
  fi
  "${BRIGHTNESS_BIN}" -l 2>/dev/null \
    | awk '/brightness/ {print $NF; exit}'
}

brightness_status() {
  local current
  current="$(read_brightness 2>/dev/null || true)"
  if [[ -z "${current}" ]]; then
    echo "unknown"
  else
    awk -v b="${current}" 'BEGIN { printf "%.0f%%", b * 100 }'
  fi
}

set_brightness_level() {
  local level="$1"
  if [[ ! -x "${BRIGHTNESS_BIN}" ]]; then
    return 1
  fi
  "${BRIGHTNESS_BIN}" "${level}" >/dev/null 2>&1
}

save_brightness() {
  load_config
  bool_true "${DIM_ON_CLOSE}" || return 0
  ensure_brightness_cli || return 1
  local current
  current="$(read_brightness || true)"
  if [[ -n "${current}" ]]; then
    printf '%s\n' "${current}" > "${SAVED_BRIGHTNESS_FILE}"
    log "saved brightness ${current}"
  fi
}

set_brightness_zero() {
  load_config
  bool_true "${DIM_ON_CLOSE}" || return 0
  ensure_brightness_cli || return 1
  if set_brightness_level 0; then
    log "brightness set to 0%"
    return 0
  fi
  log "failed to set brightness to 0%"
  return 1
}

restore_brightness() {
  load_config
  bool_true "${DIM_ON_CLOSE}" || return 0
  if [[ ! -f "${SAVED_BRIGHTNESS_FILE}" ]]; then
    return 0
  fi
  ensure_brightness_cli || return 1
  local saved
  saved="$(cat "${SAVED_BRIGHTNESS_FILE}")"
  if set_brightness_level "${saved}"; then
    log "brightness restored to ${saved}"
    rm -f "${SAVED_BRIGHTNESS_FILE}"
    return 0
  fi
  log "failed to restore brightness ${saved}"
  return 1
}

quit_macs_fan_control() {
  if [[ ! -d "/Applications/${MACS_FAN_APP}.app" ]]; then
    return 1
  fi

  if ! pgrep -xq "${MACS_FAN_APP}"; then
    return 0
  fi

  killall "${MACS_FAN_APP}" 2>/dev/null || true
  local tries=0
  while pgrep -xq "${MACS_FAN_APP}" && (( tries < 20 )); do
    sleep 0.25
    ((tries++))
  done
  sleep 0.5
}

launch_macs_fan_control() {
  if [[ ! -d "/Applications/${MACS_FAN_APP}.app" ]]; then
    return 1
  fi
  open -g -a "${MACS_FAN_APP}"
  sleep 2
}

apply_fan_preset() {
  load_config
  bool_true "${ENABLE_FAN_CONTROL}" || return 0
  local preset="$1"
  local force="${2:-0}"

  if [[ ! -d "/Applications/${MACS_FAN_APP}.app" ]]; then
    log "Macs Fan Control not installed; cannot apply preset ${preset}"
    return 1
  fi

  local current=""
  current="$(defaults read com.crystalidea.macsfancontrol ActivePreset 2>/dev/null || true)"

  quit_macs_fan_control

  if [[ "${force}" == "1" ]] && is_max_fan_preset "${preset}" && is_max_fan_preset "${current}"; then
    defaults write com.crystalidea.macsfancontrol ActivePreset -string "${PRESET_AUTO}"
    launch_macs_fan_control
    quit_macs_fan_control
    sleep 0.5
  fi

  defaults write com.crystalidea.macsfancontrol ActivePreset -string "${preset}"
  launch_macs_fan_control

  current="$(defaults read com.crystalidea.macsfancontrol ActivePreset 2>/dev/null || true)"
  if [[ "${current}" != "${preset}" ]]; then
    log "warning: ActivePreset is ${current}, expected ${preset}"
    return 1
  fi
  return 0
}

apply_fan_max() {
  local force="${1:-0}"
  apply_fan_preset "${PRESET_MAX_RPM}" "${force}"
}

remember_user_fan_preset() {
  local preset="$1"
  if [[ -z "${preset}" ]] || is_max_fan_preset "${preset}"; then
    return 0
  fi
  printf '%s\n' "${preset}" > "${LAST_USER_PRESET_FILE}"
}

save_fan_preset_for_lid_close() {
  local current=""
  current="$(defaults read com.crystalidea.macsfancontrol ActivePreset 2>/dev/null || true)"

  if [[ -n "${current}" ]] && ! is_max_fan_preset "${current}"; then
    printf '%s\n' "${current}" > "${SAVED_PRESET_FILE}"
    remember_user_fan_preset "${current}"
    return 0
  fi

  if [[ -f "${LAST_USER_PRESET_FILE}" ]]; then
    cat "${LAST_USER_PRESET_FILE}" > "${SAVED_PRESET_FILE}"
    return 0
  fi

  printf '%s\n' "${PRESET_AUTO}" > "${SAVED_PRESET_FILE}"
}

restore_saved_fan_preset() {
  local saved="${PRESET_AUTO}"
  if [[ -f "${SAVED_PRESET_FILE}" ]]; then
    saved="$(cat "${SAVED_PRESET_FILE}")"
  elif [[ -f "${LAST_USER_PRESET_FILE}" ]]; then
    saved="$(cat "${LAST_USER_PRESET_FILE}")"
  fi

  if is_max_fan_preset "${saved}"; then
    saved="${PRESET_AUTO}"
  fi

  apply_fan_preset "${saved}" "0"
  remember_user_fan_preset "${saved}"
  rm -f "${SAVED_PRESET_FILE}"
}

fan_backend() {
  load_config
  if ! bool_true "${ENABLE_FAN_CONTROL}"; then
    echo "disabled"
  elif [[ -d "/Applications/${MACS_FAN_APP}.app" ]]; then
    echo "Macs Fan Control"
  else
    echo "unavailable"
  fi
}

fan_state() {
  load_config
  if ! bool_true "${ENABLE_FAN_CONTROL}"; then
    echo "disabled"
    return 0
  fi
  if [[ ! -d "/Applications/${MACS_FAN_APP}.app" ]]; then
    echo "unavailable"
    return 0
  fi
  local current
  current="$(defaults read com.crystalidea.macsfancontrol ActivePreset 2>/dev/null || true)"
  if is_max_fan_preset "${current}"; then
    echo "max"
  elif [[ -z "${current}" || "${current}" == "${PRESET_AUTO}" ]]; then
    echo "auto"
  else
    echo "custom"
  fi
}
