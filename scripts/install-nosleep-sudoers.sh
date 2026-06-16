#!/usr/bin/env bash
set -euo pipefail

USER_NAME="$(id -un)"
SUDOERS_FILE="/etc/sudoers.d/toggle-nosleep"
TMP_FILE="$(mktemp)"

cleanup() {
  rm -f "${TMP_FILE}"
}
trap cleanup EXIT

cat > "${TMP_FILE}" <<EOF
# Allow ${USER_NAME} to toggle and restore NoSleep pmset settings without a password.
# This is intentionally limited to pmset domain writes used by NoSleep snapshot/restore.
Cmnd_Alias TOGGLE_NOSLEEP_PMSET = \\
  /usr/bin/pmset -a *, \\
  /usr/bin/pmset -b *, \\
  /usr/bin/pmset -c *, \\
  /usr/bin/pmset -u *

${USER_NAME} ALL=(root) NOPASSWD: TOGGLE_NOSLEEP_PMSET
EOF

if ! visudo -cf "${TMP_FILE}" >/dev/null; then
  echo "sudoers validation failed:" >&2
  visudo -cf "${TMP_FILE}" >&2 || true
  exit 1
fi

sudo install -m 0440 -o root -g wheel "${TMP_FILE}" "${SUDOERS_FILE}"
echo "Installed ${SUDOERS_FILE}"
echo "F6 / nosleep should no longer ask for your password."