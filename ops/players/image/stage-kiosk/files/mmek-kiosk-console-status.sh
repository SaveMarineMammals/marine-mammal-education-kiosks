#!/bin/bash
# Update the tty1 login banner for kiosk first-boot state.
# Usage: mmek-kiosk-console-status wifi|tailscale|failed|complete
set -euo pipefail

STATE="${1:-}"
ISSUE="/etc/issue"
STATE_FILE="/run/mmek/console-state"

write_issue() {
  local body="$1"
  printf '%s\n' "${body}" > "${ISSUE}"
  chmod 0644 "${ISSUE}"
}

reprint_login_prompt() {
  # Refresh /etc/issue on the console without dropping an active tty1 session.
  if command -v who >/dev/null 2>&1 && who | awk '{print $2}' | grep -qx tty1; then
    return 0
  fi
  systemctl try-restart getty@tty1.service >/dev/null 2>&1 || true
}

install -d -m 0755 /run/mmek
printf '%s\n' "${STATE}" > "${STATE_FILE}"

case "${STATE}" in
  wifi)
    write_issue "$(cat <<'EOF'
MMEK kiosk is not online yet.
Sign in as mmek and connect facility Wi-Fi.
See the commands printed after login.
HDMI debug: sudo mmek-hdmi-status
EOF
)"
    ;;
  tailscale)
    write_issue "$(cat <<'EOF'
MMEK kiosk has a network route and is joining Tailscale.
If this message stays on screen, sign in as mmek and run:
  sudo journalctl -u first-boot-kiosk -b --no-pager
EOF
)"
    ;;
  failed)
    write_issue "$(cat <<'EOF'
MMEK kiosk first boot stopped before setup finished.
Sign in as mmek, connect facility Wi-Fi if needed, then:
  sudo systemctl start first-boot-kiosk
EOF
)"
    ;;
  complete)
    write_issue "$(cat <<'EOF'
\S
Kernel \r on an \m (\l)

EOF
)"
    ;;
  *)
    echo "usage: mmek-kiosk-console-status wifi|tailscale|failed|complete" >&2
    exit 2
    ;;
esac

reprint_login_prompt
