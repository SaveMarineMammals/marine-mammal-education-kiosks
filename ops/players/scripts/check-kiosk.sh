#!/usr/bin/env bash
# Check a kiosk Pi over SSH after first boot. Exits 0 only if every check passes.
# Windows version: check-kiosk.ps1. Keep the checks and options in step.
# Runbook: ops/runbooks/install-player-linux.md
set -euo pipefail
export LC_ALL=C

usage() {
  cat <<'EOF'
  bash ops/players/scripts/check-kiosk.sh --target <ip> --expected-hostname kiosk-lobby-01 [options]

  --user <name>           SSH user (default: mmek)
  --identity-file <path>  Private key matching the KIOSK_SSH_PUBKEY repository secret
  --cms-host <name>       CMS hostname to look up
  --wait-minutes <n>      How long to wait for first boot (default: 10)
  --help                  Show this help
EOF
}

TARGET='' EXPECTED_HOSTNAME='' SSH_USER=mmek IDENTITY_FILE='' WAIT_MINUTES=10
CMS_HOST='server.kiosks.local.belize.savemarinemammals.com'

bad_usage() { echo "$1 See --help." >&2; exit 2; }

while (($#)); do
  case "$1" in
    --help | -h) usage; exit 0 ;;
    --target | --expected-hostname | --user | --identity-file | --cms-host | --wait-minutes)
      [[ $# -ge 2 && -n "$2" ]] || bad_usage "$1 needs a value."
      case "$1" in
        --target) TARGET=$2 ;;
        --expected-hostname) EXPECTED_HOSTNAME=$2 ;;
        --user) SSH_USER=$2 ;;
        --identity-file) IDENTITY_FILE=$2 ;;
        --cms-host) CMS_HOST=$2 ;;
        --wait-minutes) WAIT_MINUTES=$2 ;;
      esac
      shift 2
      ;;
    *) bad_usage "Unknown option '$1'." ;;
  esac
done

[[ "${TARGET}" =~ ^[A-Za-z0-9][A-Za-z0-9.:-]*$ ]] || bad_usage '--target must be an IP address or hostname.'
[[ "${EXPECTED_HOSTNAME}" =~ ^kiosk-[a-z0-9-]+-[0-9]{2,3}$ ]] ||
  bad_usage '--expected-hostname must look like kiosk-lobby-01.'
[[ "${SSH_USER}" =~ ^[a-z_][a-z0-9_-]*$ ]] || bad_usage '--user is not valid.'
[[ "${CMS_HOST}" =~ ^[A-Za-z0-9.-]+$ ]] || bad_usage '--cms-host is not valid.'
[[ "${WAIT_MINUTES}" =~ ^[0-9]{1,4}$ ]] || bad_usage '--wait-minutes must be a number.'

ssh_port_open() {
  # shellcheck disable=SC2016  # expanded by the inner shell
  timeout 3 bash -c 'exec 3<>"/dev/tcp/$1/22"' _ "${TARGET}" 2>/dev/null
}

is_tailscale_address() { # 100.64.0.0/10
  [[ "$1" =~ ^100\.([0-9]{1,3})\.[0-9]{1,3}\.[0-9]{1,3}$ ]] &&
    ((10#${BASH_REMATCH[1]} >= 64 && 10#${BASH_REMATCH[1]} <= 127))
}

# shellcheck disable=SC2016  # expanded on the Pi
remote='echo hostname=$(hostname)
echo marker=$(test -f /var/lib/mmek/first-boot-complete && echo yes || echo no)
echo arexibo=$(systemctl is-active arexibo.service)
echo display=$(systemctl is-active mmek-kiosk-display.service)
echo tailscale=$(tailscale ip -4 2>/dev/null)
set -- $(getent hosts '"${CMS_HOST}"'); echo cms=$1
echo cmskey=$(journalctl -u arexibo.service -b --no-pager 2>/dev/null | grep -F -e match -e authorized | tail -n 1 | grep -F -q match && echo rejected || echo ok)
recipe=$(tr -d "\r\n" </etc/mmek/image-recipe-version 2>/dev/null || true)
echo recipe=$recipe
base=${recipe%%-*}
quiet=skip
case $base in
  1.0.1[4-9]|1.0.[2-9][0-9]|1.[1-9]*|[2-9]*)
    quiet=no
    if grep -Eq "systemd\\.show_status=(0|false|no|off)" /proc/cmdline 2>/dev/null; then quiet=yes
    elif grep -q "^ShowStatus=no" /etc/systemd/system.conf.d/10-mmek-quiet-console.conf 2>/dev/null; then quiet=yes
    fi
    ;;
esac
echo quiet=$quiet'

ssh_args=(-o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new)
if [[ -n "${IDENTITY_FILE}" ]]; then ssh_args+=(-i "${IDENTITY_FILE}"); fi

declare -A values=()
results=()
failed=0

# record <label> <value> <command...>: passes when the command succeeds
record() {
  local label=$1 value=$2
  shift 2
  if "$@"; then
    results+=("PASS  ${label}: ${value}")
  else
    results+=("FAIL  ${label}: ${value:-(empty)}")
    failed=$((failed + 1))
  fi
}

deadline=$((SECONDS + WAIT_MINUTES * 60))
echo "Checking ${SSH_USER}@${TARGET} (waiting up to ${WAIT_MINUTES} minutes for first boot)"
while true; do
  if ssh_port_open; then
    status=0
    # shellcheck disable=SC2029  # values are validated above; the rest expands on the Pi
    output=$(ssh "${ssh_args[@]}" "${SSH_USER}@${TARGET}" "${remote}") || status=$?
    if ((status == 255)); then
      echo 'SSH reached the Pi but could not sign in (see the error above).'
      echo '  Permission denied: use the key matching KIOSK_SSH_PUBKEY, with --identity-file if needed.'
      echo "  Host key changed after a reflash: run  ssh-keygen -R ${TARGET}  and try again."
      exit 1
    fi
    values=()
    while IFS= read -r line; do
      if [[ "${line}" =~ ^([a-z]+)=(.*)$ ]]; then values[${BASH_REMATCH[1]}]=${BASH_REMATCH[2]}; fi
    done <<<"${output}"
    results=()
    failed=0
    record 'Hostname' "${values[hostname]:-}" test "${values[hostname]:-}" = "${EXPECTED_HOSTNAME}"
    record 'First boot finished' "${values[marker]:-}" test "${values[marker]:-}" = yes
    record 'Player (arexibo.service)' "${values[arexibo]:-}" test "${values[arexibo]:-}" = active
    record 'Display (mmek-kiosk-display.service)' "${values[display]:-}" test "${values[display]:-}" = active
    record 'Tailscale address' "${values[tailscale]:-}" is_tailscale_address "${values[tailscale]:-}"
    record 'CMS name resolves over Tailscale' "${values[cms]:-}" is_tailscale_address "${values[cms]:-}"
    record 'CMS server key accepted' "${values[cmskey]:-}" test "${values[cmskey]:-}" = ok
    if [[ "${values[quiet]:-skip}" != skip ]]; then
      record 'Console status silenced' "${values[quiet]:-}" test "${values[quiet]:-}" = yes
    fi
    if ((failed == 0)); then break; fi
  fi
  if ((SECONDS >= deadline)); then break; fi
  sleep 10
done

if ((${#results[@]} == 0)); then
  echo "FAIL  ${TARGET} did not answer on SSH port 22. Check power, Wi-Fi and the IP address."
  exit 1
fi
printf '%s\n' "${results[@]}"
if ((failed)); then
  echo "${failed} check(s) failed."
  exit 1
fi
echo 'All checks passed. Confirm playback on the screen and in CMS.'
