#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=nosleep-lid-common.sh
source "${SCRIPT_DIR}/nosleep-lid-common.sh"

mkdir -p "${STATE_DIR}"
load_config
if bool_true "${DIM_ON_CLOSE}"; then
  ensure_brightness_cli || log "brightness CLI unavailable; lid-close dimming may fail"
fi

closed_since=0

runtime_require_ac_when_closed() {
  load_config
  if [[ -f "${STATE_FILE}" ]]; then
    # shellcheck source=/dev/null
    source "${STATE_FILE}"
  fi
  bool_true "${REQUIRE_AC_WHEN_CLOSED}"
}

failsafe_ac_removed() {
  record_event "ac_removed_failsafe" "lid=closed power=battery"
  notify "NoSleep failsafe" "AC removed while lid was closed; restoring sleep settings"
  restore_saved_fan_preset || true
  restore_brightness || true
  if [[ -x "${SCRIPT_DIR}/nosleep" ]]; then
    exec "${SCRIPT_DIR}/nosleep" off --failsafe
  fi
  exit 0
}

on_lid_closed() {
  if runtime_require_ac_when_closed && ! ac_power_connected; then
    failsafe_ac_removed
  fi
  save_fan_preset_for_lid_close
  save_brightness || true
  set_brightness_zero || true
  apply_fan_max 1 || true
  record_event "lid_closed" "fans=max brightness=0"
  notify "NoSleep lid closed" "Fans maxed and brightness dimmed"
}

on_lid_open() {
  restore_saved_fan_preset || true
  restore_brightness || true
  closed_since=0
  record_event "lid_opened" "restored fan preset and brightness"
  notify "NoSleep lid opened" "Fan preset and brightness restored"
}

last=""
next_reassert=0
while true; do
  load_config
  if lid_closed; then
    current="closed"
    if runtime_require_ac_when_closed && ! ac_power_connected; then
      failsafe_ac_removed
    fi
    if [[ "${last}" != "closed" ]]; then
      closed_since="$(date +%s)"
      on_lid_closed
      next_reassert=$(( $(date +%s) + REASSERT_INTERVAL ))
    elif (( $(date +%s) >= next_reassert )); then
      apply_fan_max 1 || true
      set_brightness_zero || true
      next_reassert=$(( $(date +%s) + REASSERT_INTERVAL ))
      log "lid still closed -> reassert fans 100%, brightness 0%"
    fi
    if (( MAX_CLOSED_MINUTES > 0 && closed_since > 0 )); then
      if (( $(date +%s) - closed_since >= MAX_CLOSED_MINUTES * 60 )); then
        record_event "max_closed_minutes_failsafe" "minutes=${MAX_CLOSED_MINUTES}"
        notify "NoSleep failsafe" "Maximum closed-lid time reached; restoring sleep settings"
        exec "${SCRIPT_DIR}/nosleep" off --failsafe
      fi
    fi
  else
    current="open"
    if [[ "${last}" != "open" ]]; then
      on_lid_open
    fi
  fi
  last="${current}"
  sleep "${POLL_INTERVAL}"
done
