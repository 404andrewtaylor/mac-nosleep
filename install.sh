#!/usr/bin/env bash
set -euo pipefail

# Install mac-nosleep scripts, optional Hammerspoon menu-bar toggle, and passwordless pmset sudoers.
#
# Usage:
#   ./install.sh                 # scripts + Hammerspoon (if installed)
#   ./install.sh --with-sudoers  # also install /etc/sudoers.d/toggle-nosleep (prompts once for password)
#   ./install.sh --skip-hammerspoon

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALL_BIN="${HOME}/bin"
WITH_SUDOERS=0
SKIP_HAMMERSPOON=0

usage() {
  cat <<USAGE
Usage: install.sh [options]

Options:
  --with-sudoers       Install passwordless sudo for pmset toggle (one password prompt)
  --skip-hammerspoon   Do not configure Hammerspoon F6 / menu bar icon
  -h, --help           Show this help

After install:
  nosleep on|off|toggle|status|doctor|run -- <cmd>
  Press F6 (with Hammerspoon) or run toggle-nosleep-hotkey.sh
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --with-sudoers) WITH_SUDOERS=1 ;;
    --skip-hammerspoon) SKIP_HAMMERSPOON=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
  shift
done

echo "==> Installing scripts to ${INSTALL_BIN}"
mkdir -p "${INSTALL_BIN}"
install -m 755 "${REPO_ROOT}/scripts/nosleep" "${INSTALL_BIN}/nosleep"
install -m 755 "${REPO_ROOT}/scripts/toggle-nosleep.sh" "${INSTALL_BIN}/toggle-nosleep.sh"
install -m 755 "${REPO_ROOT}/scripts/toggle-nosleep-hotkey.sh" "${INSTALL_BIN}/toggle-nosleep-hotkey.sh"
install -m 755 "${REPO_ROOT}/scripts/install-nosleep-sudoers.sh" "${INSTALL_BIN}/install-nosleep-sudoers.sh"
install -m 755 "${REPO_ROOT}/scripts/nosleep-lid-fan.sh" "${INSTALL_BIN}/nosleep-lid-fan.sh"
install -m 755 "${REPO_ROOT}/scripts/nosleep-lid-fan-watcher.sh" "${INSTALL_BIN}/nosleep-lid-fan-watcher.sh"
install -m 755 "${REPO_ROOT}/scripts/nosleep-lid-common.sh" "${INSTALL_BIN}/nosleep-lid-common.sh"

if [[ "${WITH_SUDOERS}" == "1" ]]; then
  echo "==> Installing passwordless pmset sudoers (one-time password prompt)"
  bash "${INSTALL_BIN}/install-nosleep-sudoers.sh"
else
  echo "==> Skipping sudoers (run with --with-sudoers or: bash ${INSTALL_BIN}/install-nosleep-sudoers.sh)"
fi

if [[ "${SKIP_HAMMERSPOON}" == "0" ]]; then
  if [[ -d "/Applications/Hammerspoon.app" ]]; then
    echo "==> Configuring Hammerspoon (F6 + menu bar status)"
    mkdir -p "${HOME}/.hammerspoon"
    install -m 644 "${REPO_ROOT}/templates/hammerspoon/nosleep.lua" "${HOME}/.hammerspoon/nosleep.lua"
    INIT_LUA="${HOME}/.hammerspoon/init.lua"
    MARKER="# mac-nosleep"
    if [[ ! -f "${INIT_LUA}" ]] || ! grep -qF "${MARKER}" "${INIT_LUA}"; then
      {
        echo "${MARKER}"
        echo 'require("nosleep")'
      } >> "${INIT_LUA}"
    fi
    if ! osascript -e 'tell application "System Events" to get the name of every login item' 2>/dev/null | grep -q "Hammerspoon"; then
      osascript -e 'tell application "System Events" to make login item at end with properties {path:"/Applications/Hammerspoon.app", hidden:true}' 2>/dev/null || true
    fi
    open -g -a Hammerspoon 2>/dev/null || true
    echo "    Reload Hammerspoon (menu bar icon -> Reload Config) and grant Accessibility if prompted."
  else
    echo "==> Hammerspoon not installed. Install with: brew install --cask hammerspoon"
    echo "    Then re-run: ./install.sh"
  fi
fi

echo
echo "==> Running nosleep doctor"
"${INSTALL_BIN}/nosleep" doctor || true
echo
echo "Done. Try: nosleep status"
echo "Enable no-sleep: nosleep on   (or F6 with Hammerspoon)"
