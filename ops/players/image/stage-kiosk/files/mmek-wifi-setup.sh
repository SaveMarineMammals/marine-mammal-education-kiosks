#!/bin/bash
# Interactive first-boot setup for MMEK kiosks.
# Owns the console UX, Wi-Fi, progress display, and the run semaphore.
# The background first-boot-kiosk service waits for a network route and joins
# Tailscale; it does not configure Wi-Fi or write to the screen.
set -euo pipefail

RUN_DIR="/run/mmek"
SEM_FILE="${RUN_DIR}/setup-in-progress"
INSTANCE_DIR="${RUN_DIR}/setup-instances"
UI_DONE="${RUN_DIR}/setup-ui-complete"
MARKER="/var/lib/mmek/first-boot-complete"
ENV_FILE="/etc/mmek/arexibo.env"
FIRST_BOOT_LOG="/var/log/mmek/first-boot-kiosk.log"
DEFAULT_COUNTRY="BZ"
ACCEPTED=0
REGISTERED=0

usage() {
  echo "Usage: mmek-wifi-setup [--accepted]" >&2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --accepted) ACCEPTED=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage; exit 2 ;;
  esac
  shift
done

have_whiptail() {
  command -v whiptail >/dev/null 2>&1
}

prompt_yes_no() {
  local prompt="$1"
  local default="${2:-Y}"
  local reply=""
  local hint="Y/n"
  if [[ "${default}" == "N" ]]; then
    hint="y/N"
  fi
  while true; do
    printf '%s [%s] ' "${prompt}" "${hint}"
    IFS= read -r reply || true
    reply="${reply#"${reply%%[![:space:]]*}"}"
    reply="${reply%"${reply##*[![:space:]]}"}"
    if [[ -z "${reply}" ]]; then
      reply="${default}"
    fi
    case "${reply}" in
      Y|y|yes|YES) return 0 ;;
      N|n|no|NO) return 1 ;;
      *) echo "Please answer Y or N." ;;
    esac
  done
}

ui_msg() {
  local text="$1"
  if have_whiptail; then
    whiptail --title "MMEK kiosk setup" --msgbox "${text}" 20 78
  else
    printf '\n%s\n' "${text}"
    printf 'Press Enter to continue. '
    IFS= read -r _ || true
  fi
}

ui_input() {
  local prompt="$1"
  local default="${2:-}"
  local value=""
  if have_whiptail; then
    value="$(whiptail --title "MMEK kiosk setup" --inputbox "${prompt}" 12 78 "${default}" 3>&1 1>&2 2>&3)" || return 1
  else
    printf '%s [%s]: ' "${prompt}" "${default}"
    IFS= read -r value || true
    if [[ -z "${value}" ]]; then
      value="${default}"
    fi
  fi
  printf '%s' "${value}"
}

ui_password() {
  local prompt="$1"
  local value=""
  if have_whiptail; then
    value="$(whiptail --title "MMEK kiosk setup" --passwordbox "${prompt}" 12 78 3>&1 1>&2 2>&3)" || return 1
  else
    printf '%s' "${prompt}"
    IFS= read -r -s value || true
    printf '\n'
  fi
  printf '%s' "${value}"
}

ui_yesno() {
  local prompt="$1"
  if have_whiptail; then
    whiptail --title "MMEK kiosk setup" --yesno "${prompt}" 16 78
    return $?
  fi
  prompt_yes_no "${prompt}" Y
}

prune_dead_instances() {
  local file pid
  install -d -m 0755 "${INSTANCE_DIR}"
  shopt -s nullglob
  for file in "${INSTANCE_DIR}"/*; do
    pid="$(basename "${file}")"
    if [[ ! "${pid}" =~ ^[0-9]+$ ]] || ! kill -0 "${pid}" 2>/dev/null; then
      rm -f "${file}"
    fi
  done
  shopt -u nullglob
}

setup_is_running() {
  prune_dead_instances
  shopt -s nullglob
  local files=("${INSTANCE_DIR}"/*)
  shopt -u nullglob
  if [[ ${#files[@]} -gt 0 ]]; then
    return 0
  fi
  # A crashed session can leave a stale semaphore. Live instances own the lock.
  rm -f "${SEM_FILE}"
  return 1
}

register_instance() {
  install -d -m 0755 "${RUN_DIR}" "${INSTANCE_DIR}"
  printf '%s\n' "$$" > "${INSTANCE_DIR}/$$"
  date -u +%Y-%m-%dT%H:%M:%SZ > "${SEM_FILE}"
  chmod 0644 "${SEM_FILE}" "${INSTANCE_DIR}/$$"
  REGISTERED=1
}

unregister_instance() {
  if [[ "${REGISTERED}" -ne 1 ]]; then
    return 0
  fi
  rm -f "${INSTANCE_DIR}/$$"
  prune_dead_instances
  shopt -s nullglob
  local files=("${INSTANCE_DIR}"/*)
  shopt -u nullglob
  if [[ ${#files[@]} -eq 0 ]]; then
    rm -f "${SEM_FILE}"
  fi
  REGISTERED=0
}

cleanup() {
  unregister_instance
}

need_root() {
  if [[ "$(id -u)" -eq 0 ]]; then
    return 0
  fi
  if [[ "${ACCEPTED}" -eq 1 ]]; then
    echo "mmek-wifi-setup: --accepted requires root" >&2
    exit 1
  fi
  exec sudo -- "$0" --accepted
}

cms_host() {
  local url=""
  if [[ -f "${ENV_FILE}" ]]; then
    url="$(awk -F= '/^CMS_URL=/{print substr($0,9); exit}' "${ENV_FILE}")"
  elif [[ -f /boot/firmware/kiosk.conf ]]; then
    url="$(awk -F= '/^CMS_URL=/{print substr($0,9); exit}' /boot/firmware/kiosk.conf)"
  fi
  url="${url#https://}"
  url="${url#http://}"
  printf '%s' "${url%%/*}"
}

cms_resolves_tailscale() {
  local host ip
  host="$(cms_host)"
  [[ -n "${host}" ]] || return 1
  ip="$(getent hosts "${host}" | awk '{print $1; exit}')"
  [[ "${ip}" =~ ^100\. ]]
}

wifi_connected() {
  local state
  state="$(nmcli -g GENERAL.STATE device show wlan0 2>/dev/null || true)"
  [[ "${state}" == *connected* ]] && ip -4 route show default 2>/dev/null | grep -q .
}

apply_country() {
  local country="$1"
  if command -v raspi-config >/dev/null 2>&1; then
    raspi-config nonint do_wifi_country "${country}"
  fi
  rfkill unblock wifi || true
  nmcli radio wifi on
}

scan_networks() {
  nmcli device wifi rescan >/dev/null 2>&1 || true
  sleep 2
  nmcli -t -f SSID,SIGNAL,SECURITY device wifi list | awk -F: '
    $1 != "" {
      key=$1
      if (!(key in seen) || $2+0 > signal[key]) {
        seen[key]=1
        signal[key]=$2
        security[key]=$3
      }
    }
    END {
      for (ssid in seen) {
        printf "%s\t%s\t%s\n", ssid, signal[ssid], security[ssid]
      }
    }
  ' | sort -t $'\t' -k2,2nr
}

choose_network() {
  local scan line ssid signal security idx choice hidden
  while true; do
    scan="$(scan_networks || true)"
    if have_whiptail; then
      local args=()
      idx=1
      while IFS=$'\t' read -r ssid signal security; do
        [[ -n "${ssid}" ]] || continue
        args+=("${idx}" "${ssid}  signal ${signal}  ${security:-open}")
        idx=$((idx + 1))
      done <<< "${scan}"
      args+=("R" "Rescan")
      args+=("H" "Hidden network")
      choice="$(whiptail --title "MMEK kiosk setup" --menu "Select the facility Wi-Fi network" 22 78 12 "${args[@]}" 3>&1 1>&2 2>&3)" || return 1
    else
      echo
      echo "Available Wi-Fi networks:"
      idx=1
      while IFS=$'\t' read -r ssid signal security; do
        [[ -n "${ssid}" ]] || continue
        printf '  %s) %s  signal %s  %s\n' "${idx}" "${ssid}" "${signal}" "${security:-open}"
        idx=$((idx + 1))
      done <<< "${scan}"
      echo "  R) Rescan"
      echo "  H) Hidden network"
      printf 'Selection: '
      IFS= read -r choice || true
    fi
    case "${choice}" in
      R|r) continue ;;
      H|h)
        hidden="$(ui_input "Hidden SSID:")" || continue
        [[ -n "${hidden}" ]] || continue
        SELECTED_SSID="${hidden}"
        SELECTED_SECURITY="WPA"
        SELECTED_HIDDEN=1
        return 0
        ;;
      *)
        if [[ "${choice}" =~ ^[0-9]+$ ]]; then
          idx=1
          while IFS=$'\t' read -r ssid signal security; do
            [[ -n "${ssid}" ]] || continue
            if [[ "${idx}" -eq "${choice}" ]]; then
              SELECTED_SSID="${ssid}"
              SELECTED_SECURITY="${security}"
              SELECTED_HIDDEN=0
              return 0
            fi
            idx=$((idx + 1))
          done <<< "${scan}"
        fi
        ui_msg "Choose a listed number, Rescan, or Hidden network."
        ;;
    esac
  done
}

connect_wifi() {
  local country ssid password security hidden confirm
  while true; do
    country="$(ui_input "WLAN country code. Enter ? for examples." "${DEFAULT_COUNTRY}")" || exit 1
    if [[ "${country}" == "?" ]]; then
      ui_msg "Use a two-letter ISO country code. Examples: BZ US GB MX GT HN SV CR PA"
      continue
    fi
    country="$(printf '%s' "${country}" | tr '[:lower:]' '[:upper:]')"
    if [[ ! "${country}" =~ ^[A-Z]{2}$ ]]; then
      ui_msg "Country must be two letters, for example BZ."
      continue
    fi
    apply_country "${country}"
    SELECTED_SSID=""
    SELECTED_SECURITY=""
    SELECTED_HIDDEN=0
    choose_network || continue
    ssid="${SELECTED_SSID}"
    security="${SELECTED_SECURITY}"
    hidden="${SELECTED_HIDDEN}"
    password=""
    if [[ -n "${security}" && "${security}" != "--" ]]; then
      password="$(ui_password "Password for ${ssid}:")" || continue
    fi
    confirm="Country: ${country}
SSID: ${ssid}
Security: ${security:-open}
Password: $([[ -n "${password}" ]] && echo '********' || echo '(none)')

Connect with these settings?"
    if ! ui_yesno "${confirm}"; then
      continue
    fi
    local cmd=(nmcli device wifi connect "${ssid}")
    if [[ -n "${password}" ]]; then
      cmd+=(password "${password}")
    fi
    if [[ "${hidden}" -eq 1 ]]; then
      cmd+=(hidden yes)
    fi
    if ! "${cmd[@]}"; then
      ui_msg "Could not join ${ssid}. Check the password and signal, then try again."
      continue
    fi
    local ready=0
    for _ in $(seq 1 30); do
      if wifi_connected; then
        ready=1
        break
      fi
      sleep 2
    done
    if [[ "${ready}" -ne 1 ]]; then
      ui_msg "Joined ${ssid}, but no default route appeared yet. Check DHCP and try again."
      continue
    fi
    WLAN_IP="$(ip -4 -br addr show wlan0 | awk '{print $3}')"
    WLAN_MAC="$(cat /sys/class/net/wlan0/address 2>/dev/null || true)"
    ui_msg "Wi-Fi connected.
Address: ${WLAN_IP:-unknown}
wlan0 MAC: ${WLAN_MAC:-unknown}

Reserve this MAC in DHCP after setup."
    return 0
  done
}

first_boot_state() {
  systemctl show -p ActiveState --value first-boot-kiosk.service 2>/dev/null || echo unknown
}

ensure_first_boot() {
  local state
  if [[ -f "${MARKER}" ]]; then
    return 0
  fi
  state="$(first_boot_state)"
  if [[ "${state}" == "failed" || "${state}" == "inactive" ]]; then
    systemctl start --no-block first-boot-kiosk.service || true
  fi
}

status_line() {
  local label="$1"
  local ok="$2"
  local detail="$3"
  if [[ "${ok}" == "yes" ]]; then
    printf '  [done] %s%s\n' "${label}" "${detail:+: ${detail}}"
  else
    printf '  [wait] %s%s\n' "${label}" "${detail:+: ${detail}}"
  fi
}

show_progress() {
  local host ts_ip first_boot_ok ts_ok cms_ok
  host="$(hostname -s 2>/dev/null || hostname)"
  while true; do
    first_boot_ok=no
    ts_ok=no
    cms_ok=no
    ts_ip=""
    if [[ -f "${MARKER}" ]]; then
      first_boot_ok=yes
    fi
    ts_ip="$(tailscale ip -4 2>/dev/null || true)"
    if [[ -n "${ts_ip}" ]]; then
      ts_ok=yes
    fi
    if cms_resolves_tailscale; then
      cms_ok=yes
    fi
    clear || true
    cat <<EOF
MMEK kiosk setup: ${host}

$(status_line "Wi-Fi" "$(if wifi_connected; then echo yes; else echo no; fi)" "$(ip -4 -br addr show wlan0 2>/dev/null | awk '{print $3}')")
$(status_line "First boot" "${first_boot_ok}" "$(first_boot_state)")
$(status_line "Tailscale" "${ts_ok}" "${ts_ip}")
$(status_line "CMS name" "${cms_ok}" "$(cms_host)")

The background first-boot service logs to ${FIRST_BOOT_LOG}.
EOF
    if [[ "${first_boot_ok}" == "yes" && "${ts_ok}" == "yes" && "${cms_ok}" == "yes" ]]; then
      echo
      echo "Network setup looks good."
      sleep 2
      return 0
    fi
    if [[ "$(first_boot_state)" == "failed" ]]; then
      echo
      echo "First boot stopped. Details are in ${FIRST_BOOT_LOG}."
      echo
      printf 'Press Enter to retry first boot, or Ctrl+C to leave setup. '
      IFS= read -r _ || true
      ensure_first_boot
    fi
    sleep 2
  done
}

arexibo_registered() {
  journalctl -u arexibo.service -b --no-pager -o cat 2>/dev/null | grep -Eiq 'register|authoris|waiting|ready|xmds'
}

release_screen_and_watch_player() {
  local host display_group
  host="$(hostname -s 2>/dev/null || hostname)"
  display_group=""
  if [[ -f /boot/firmware/kiosk.conf ]]; then
    display_group="$(awk -F= '/^DISPLAY_GROUP=/{print $2; exit}' /boot/firmware/kiosk.conf)"
  fi
  ui_msg "Authorise this display in Xibo CMS.

Hostname: ${host}
1. Open the Xibo CMS and go to Displays.
2. Find ${host} and choose Authorise.
3. Add it to the display group ${display_group:-for this location}.
4. Set the display profile to 1920x1080 landscape.

Arexibo retries until the CMS authorises the display. No player restart is required.
Press OK to start the player on this screen."
  install -d -m 0755 "${RUN_DIR}"
  date -u +%Y-%m-%dT%H:%M:%SZ > "${UI_DONE}"
  chmod 0644 "${UI_DONE}"

  local display_ok=no player_ok=no registered=no
  for _ in $(seq 1 60); do
    display_ok=no
    player_ok=no
    registered=no
    systemctl is-active --quiet mmek-kiosk-display.service && display_ok=yes
    systemctl is-active --quiet arexibo.service && player_ok=yes
    if [[ "${player_ok}" == "yes" ]] && arexibo_registered; then
      registered=yes
    fi
    clear || true
    cat <<EOF
MMEK kiosk setup: ${host}

$(status_line "Display service" "${display_ok}" "")
$(status_line "Player service" "${player_ok}" "")
$(status_line "Xibo registration" "${registered}" "")

If the panel switches to the player, press Ctrl+Alt+F1 to return here.
Authorise ${host} in Xibo CMS Displays if you have not already.
EOF
    if [[ "${display_ok}" == "yes" && "${player_ok}" == "yes" && "${registered}" == "yes" ]]; then
      break
    fi
    sleep 2
  done
  ui_msg "Setup on this kiosk is finished.

If ${host} is not authorised yet, authorise it in Xibo CMS Displays.
After authorisation, scheduled content should appear on the panel.
You can remove the USB keyboard."
  cat > /etc/issue <<'EOF'
\S
Kernel \r on an \m (\l)

EOF
  chmod 0644 /etc/issue
}

# --- main -------------------------------------------------------------------

if [[ ! -t 0 ]]; then
  echo "mmek-wifi-setup needs an interactive console." >&2
  exit 1
fi

if [[ "${ACCEPTED}" -eq 0 ]]; then
  echo
  if ! prompt_yes_no "Would you like to begin the automatic setup?" Y; then
    echo "Setup skipped. Run sudo mmek-wifi-setup later if needed."
    exit 0
  fi
fi

need_root
trap cleanup EXIT

install -d -m 0755 "${RUN_DIR}"
if setup_is_running; then
  echo
  echo "Automatic setup is already running in another session."
  if ! prompt_yes_no "Start anyways?" N; then
    echo "Leaving the other setup session running."
    REGISTERED=0
    trap - EXIT
    exit 0
  fi
fi
register_instance

if ! wifi_connected; then
  connect_wifi
else
  ui_msg "Wi-Fi is already connected.
Address: $(ip -4 -br addr show wlan0 | awk '{print $3}')
wlan0 MAC: $(cat /sys/class/net/wlan0/address 2>/dev/null || true)"
fi

ensure_first_boot
show_progress
release_screen_and_watch_player
