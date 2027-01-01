#!/bin/bash
# Interactive first-boot setup for MMEK kiosks.
# Owns the console UX, Wi-Fi, progress display, and the run semaphore.
# The background first-boot-kiosk service waits for a network route and joins
# Tailscale; it does not configure Wi-Fi or write to the screen.
set -euo pipefail

RUN_DIR="${MMEK_RUN_DIR:-/run/mmek}"
SEM_FILE="${RUN_DIR}/setup-in-progress"
INSTANCE_DIR="${RUN_DIR}/setup-instances"
UI_DONE="${RUN_DIR}/setup-ui-complete"
MARKER="${MMEK_MARKER:-/var/lib/mmek/first-boot-complete}"
ENV_FILE="${MMEK_ENV_FILE:-/etc/mmek/arexibo.env}"
FIRST_BOOT_LOG="${MMEK_FIRST_BOOT_LOG:-/var/log/mmek/first-boot-kiosk.log}"
SETUP_LOG="${MMEK_SETUP_LOG:-/var/log/mmek/wifi-setup.log}"
ARTIFACT_SCAN="${MMEK_CONSOLE_ARTIFACTS:-/usr/local/sbin/mmek-console-artifacts}"
QUIET_CONSOLE="${MMEK_QUIET_CONSOLE:-/usr/local/sbin/mmek-quiet-console}"
KIOSK_CONF="${MMEK_KIOSK_CONF:-/boot/firmware/kiosk.conf}"
ISSUE_FILE="${MMEK_ISSUE_FILE:-/etc/issue}"
WLAN_MAC_FILE="${MMEK_WLAN_MAC_FILE:-/sys/class/net/wlan0/address}"
DEFAULT_COUNTRY="BZ"
ACCEPTED=0
REGISTERED=0
USE_WHIPTAIL=0
TERM_ROWS=24
TERM_COLS=80
KEY_HINT="Enter = OK. Tab or arrows move. Esc goes back."
PASSWORD_KEY_HINT="Enter = OK. F2 shows or hides the password. Esc goes back."
PASSWORD_STTY_SAVE=""
SELECTED_SSID=""
SELECTED_SECURITY=""
SELECTED_HIDDEN=0
SELECTED_EXIT=0
WATCH_PID=""
ARTIFACTS_SEEN=0

usage() {
  echo "Usage: mmek-wifi-setup [--accepted]" >&2
}

have_whiptail() {
  command -v whiptail >/dev/null 2>&1 && [[ -c /dev/tty ]]
}

setup_pause() {
  local seconds="$1"
  if [[ "${MMEK_SETUP_FAST:-0}" == 1 ]]; then
    return 0
  fi
  sleep "${seconds}"
}

# Read one line from the HDMI console when stdin is not a terminal.
# Tests set MMEK_SETUP_TEST=1 so piped answers stay on stdin.
read_console() {
  local silent=0
  if [[ "${1:-}" == "-s" ]]; then
    silent=1
    shift
  fi
  local -n _mmek_read_dest="$1"
  local _mmek_read_val=""
  if (( silent )); then
    if [[ -t 0 ]]; then
      IFS= read -r -s _mmek_read_val || true
    elif [[ -c /dev/tty && "${MMEK_SETUP_TEST:-0}" != 1 ]]; then
      IFS= read -r -s _mmek_read_val </dev/tty || true
    else
      IFS= read -r -s _mmek_read_val || true
    fi
  else
    if [[ -t 0 ]]; then
      IFS= read -r _mmek_read_val || true
    elif [[ -c /dev/tty && "${MMEK_SETUP_TEST:-0}" != 1 ]]; then
      IFS= read -r _mmek_read_val </dev/tty || true
    else
      IFS= read -r _mmek_read_val || true
    fi
  fi
  _mmek_read_dest="${_mmek_read_val}"
}

trim_ws() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "${value}"
}

clear_console() {
  # Never write clear sequences to stdout: ui_input/ui_password capture answers
  # with command substitution.
  if [[ "${MMEK_SETUP_TEST:-0}" == 1 ]]; then
    return 0
  fi
  if [[ -c /dev/tty ]]; then
    clear >/dev/tty 2>/dev/null || printf '\033c' >/dev/tty || true
  fi
}

prepare_console() {
  # Do not exec-redirect stdout/stderr. Callers capture ui_input/ui_password
  # with command substitution; sending those fds to /dev/tty drops the answer.
  if [[ -c /dev/tty && "${MMEK_SETUP_TEST:-0}" != 1 ]]; then
    stty sane </dev/tty >/dev/null 2>&1 || true
  fi
  if [[ -z "${TERM:-}" || "${TERM}" == "dumb" || "${TERM}" == "unknown" ]]; then
    export TERM=linux
  fi
  refresh_term_size
  # Clearing drops newt's blue background and flashes the black console.
  if [[ "${USE_WHIPTAIL}" -eq 1 ]]; then
    return 0
  fi
  clear_console
}

paint_setup_background() {
  if [[ "${MMEK_SETUP_TEST:-0}" == 1 ]]; then
    return 0
  fi
  if [[ -c /dev/tty ]]; then
    printf '\033[44;37m\033[2J\033[H' >/dev/tty || true
  fi
}

restore_console_colors() {
  if [[ "${MMEK_SETUP_TEST:-0}" == 1 ]]; then
    return 0
  fi
  if [[ -c /dev/tty ]]; then
    printf '\033[0m' >/dev/tty || true
  fi
}

setup_log() {
  if [[ "${MMEK_SETUP_TEST:-0}" == 1 ]]; then
    return 0
  fi
  install -d -m 0750 "$(dirname "${SETUP_LOG}")" 2>/dev/null || true
  printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >> "${SETUP_LOG}" 2>/dev/null || true
}

run_logged() {
  # Keep nmcli/raspi-config chatter off the HDMI setup screen.
  if [[ "${MMEK_SETUP_TEST:-0}" == 1 ]]; then
    "$@"
    return
  fi
  install -d -m 0750 "$(dirname "${SETUP_LOG}")" 2>/dev/null || true
  "$@" >> "${SETUP_LOG}" 2>&1
}

quiet_setup_console() {
  if [[ "${MMEK_SETUP_TEST:-0}" == 1 ]]; then
    return 0
  fi
  if [[ "$(id -u)" -eq 0 && -x "${QUIET_CONSOLE}" ]]; then
    "${QUIET_CONSOLE}" >/dev/null 2>&1 || true
  fi
}

scan_console_artifacts() {
  if [[ "${MMEK_SETUP_TEST:-0}" == 1 ]]; then
    return 0
  fi
  if [[ ! -x "${ARTIFACT_SCAN}" ]]; then
    return 0
  fi
  if "${ARTIFACT_SCAN}" scan --log >/dev/null 2>&1; then
    return 0
  fi
  ARTIFACTS_SEEN=1
  return 1
}

repair_console_artifacts() {
  # Interactive dialogs own the tty. Repaint only after they return.
  if [[ "${MMEK_SETUP_TEST:-0}" == 1 ]]; then
    return 0
  fi
  scan_console_artifacts || true
  if [[ "${ARTIFACTS_SEEN}" -eq 1 && "${USE_WHIPTAIL}" -eq 1 ]]; then
    paint_setup_background
    ARTIFACTS_SEEN=0
  fi
}

start_artifact_watch() {
  if [[ "${MMEK_SETUP_TEST:-0}" == 1 ]]; then
    return 0
  fi
  if [[ ! -x "${ARTIFACT_SCAN}" ]]; then
    return 0
  fi
  "${ARTIFACT_SCAN}" watch --pid "$$" >/dev/null 2>&1 &
  WATCH_PID=$!
}

stop_artifact_watch() {
  if [[ -n "${WATCH_PID}" ]]; then
    kill "${WATCH_PID}" >/dev/null 2>&1 || true
    wait "${WATCH_PID}" 2>/dev/null || true
    WATCH_PID=""
  fi
}

enable_setup_ui() {
  prepare_console
  enlarge_console_font
  USE_WHIPTAIL=0
  if have_whiptail; then
    USE_WHIPTAIL=1
  fi
  if [[ "${MMEK_SETUP_FORCE_WHIPTAIL:-}" == 0 ]]; then
    USE_WHIPTAIL=0
  elif [[ "${MMEK_SETUP_FORCE_WHIPTAIL:-}" == 1 ]]; then
    USE_WHIPTAIL=1
  fi
  if [[ "${USE_WHIPTAIL}" -eq 1 ]]; then
    paint_setup_background
  fi
}

term_size_looks_stale() {
  # 32x16 Terminus on locked 1080p is about 33x120. A leftover small-font grid
  # is much larger and would size dialogs past the visible screen.
  (( TERM_ROWS > 40 || TERM_COLS > 160 ))
}

refresh_term_size() {
  local size=""
  if [[ -n "${MMEK_TERM_ROWS:-}" && -n "${MMEK_TERM_COLS:-}" ]]; then
    TERM_ROWS="${MMEK_TERM_ROWS}"
    TERM_COLS="${MMEK_TERM_COLS}"
  elif [[ "${MMEK_SETUP_TEST:-0}" != 1 ]]; then
    if [[ -c /dev/tty ]]; then
      size="$(stty size </dev/tty 2>/dev/null || true)"
    fi
    if [[ -z "${size}" ]]; then
      size="$(stty size 2>/dev/null || true)"
    fi
    if [[ "${size}" =~ ^([0-9]+)[[:space:]]+([0-9]+)$ ]]; then
      TERM_ROWS="${BASH_REMATCH[1]}"
      TERM_COLS="${BASH_REMATCH[2]}"
    fi
  fi
  if (( TERM_ROWS < 12 )); then
    TERM_ROWS=12
  fi
  if (( TERM_COLS < 40 )); then
    TERM_COLS=40
  fi
}

screen_dialog_max() {
  local max=$((TERM_ROWS - 2))
  if (( max < 10 )); then
    max=10
  fi
  printf '%s' "${max}"
}

dlg_height() {
  local want="$1"
  local max
  max="$(screen_dialog_max)"
  if (( want > max )); then
    want="${max}"
  fi
  if (( want < 8 )); then
    want=8
  fi
  if (( want > max )); then
    want="${max}"
  fi
  printf '%s' "${want}"
}

dlg_width() {
  local want="$1"
  local max=$((TERM_COLS - 2))
  if (( max < 40 )); then
    max=40
  fi
  if (( want > max )); then
    want="${max}"
  fi
  if (( want < 40 )); then
    want=40
  fi
  if (( want > TERM_COLS - 2 && TERM_COLS > 2 )); then
    want=$((TERM_COLS - 2))
  fi
  printf '%s' "${want}"
}

prompt_line_count() {
  local text="$1"
  local lines=0
  if [[ -z "${text}" ]]; then
    printf '0'
    return 0
  fi
  lines="$(printf '%s\n' "${text}" | wc -l | tr -d ' ')"
  printf '%s' "${lines}"
}

menu_chrome() {
  local prompt="$1"
  local lines
  lines="$(prompt_line_count "${prompt}")"
  # Title sits on the border. Newt still needs prompt lines plus borders,
  # padding, and the button row, or it hides the prompt and first items.
  printf '%s' "$((lines + 7))"
}

menu_rows() {
  local item_count="${1:-0}"
  local prompt="${2:-}"
  local chrome max_dialog max_list rows
  if [[ -z "${prompt}" ]]; then
    prompt="Select the facility Wi-Fi network

${KEY_HINT}"
  fi
  chrome="$(menu_chrome "${prompt}")"
  max_dialog="$(screen_dialog_max)"
  max_list=$((max_dialog - chrome))
  if (( max_list < 3 )); then
    max_list=3
  fi
  rows="${item_count}"
  if (( rows < 1 )); then
    rows=1
  fi
  if (( rows > max_list )); then
    rows="${max_list}"
  fi
  printf '%s' "${rows}"
}

menu_dialog_height() {
  local item_count="${1:-0}"
  local prompt="${2:-}"
  local chrome list height max_dialog
  if [[ -z "${prompt}" ]]; then
    prompt="Select the facility Wi-Fi network

${KEY_HINT}"
  fi
  chrome="$(menu_chrome "${prompt}")"
  list="$(menu_rows "${item_count}" "${prompt}")"
  height=$((list + chrome))
  max_dialog="$(screen_dialog_max)"
  if (( height > max_dialog )); then
    height="${max_dialog}"
  fi
  if (( height < 10 )); then
    height=10
  fi
  if (( height > max_dialog )); then
    height="${max_dialog}"
  fi
  printf '%s' "${height}"
}

enlarge_console_font() {
  local font=""
  local candidate
  command -v setfont >/dev/null 2>&1 || return 0
  for candidate in \
    /usr/share/consolefonts/Lat15-Terminus32x16.psf.gz \
    /usr/share/consolefonts/Uni2-Terminus32x16.psf.gz \
    /usr/share/consolefonts/Lat2-Terminus32x16.psf.gz \
    /usr/share/kbd/consolefonts/Lat15-Terminus32x16.psf.gz \
    /usr/share/kbd/consolefonts/Uni2-Terminus32x16.psf.gz; do
    if [[ -f "${candidate}" ]]; then
      font="${candidate}"
      break
    fi
  done
  if [[ -z "${font}" ]]; then
    font="$(find /usr/share/consolefonts /usr/share/kbd/consolefonts -name '*32x16*.psf*' 2>/dev/null | head -n 1 || true)"
  fi
  if [[ -n "${font}" ]]; then
    setfont "${font}" >/dev/null 2>&1 || true
  fi
  refresh_term_size
  if [[ -n "${font}" ]] && term_size_looks_stale; then
    refresh_term_size
  fi
  if [[ -n "${font}" ]] && term_size_looks_stale; then
    # Conservative large-font grid so the Wi-Fi menu still fits 1080p.
    TERM_ROWS=24
    TERM_COLS=80
  fi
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
    read_console reply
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

whiptail_failed() {
  local rc="$1"
  if [[ "${rc}" -eq 0 || "${rc}" -eq 1 || "${rc}" -eq 255 ]]; then
    return 1
  fi
  USE_WHIPTAIL=0
  return 0
}

ui_msg() {
  local text="$1"
  local rc=0
  prepare_console
  if [[ "${USE_WHIPTAIL}" -eq 1 ]]; then
    set +e
    whiptail --title "MMEK kiosk setup" --ok-button "OK" \
      --msgbox "${text}

${KEY_HINT}" "$(dlg_height 20)" "$(dlg_width 78)"
    rc=$?
    set -e
    if ! whiptail_failed "${rc}"; then
      repair_console_artifacts
      return 0
    fi
  fi
  printf '\n%s\n' "${text}"
  printf 'Press Enter to continue. '
  local _unused=""
  read_console _unused
  repair_console_artifacts
}

ui_input() {
  local prompt="$1"
  local default="${2:-}"
  local value=""
  local rc=0
  prepare_console
  if [[ "${USE_WHIPTAIL}" -eq 1 ]]; then
    set +e
    value="$(whiptail --title "MMEK kiosk setup" --ok-button "OK" --cancel-button "Cancel" \
      --inputbox "${prompt}

${KEY_HINT}" "$(dlg_height 12)" "$(dlg_width 78)" "${default}" 3>&1 1>&2 2>&3)"
    rc=$?
    set -e
    if [[ "${rc}" -eq 0 ]]; then
      repair_console_artifacts
      printf '%s' "${value}"
      return 0
    fi
    if [[ "${rc}" -eq 1 || "${rc}" -eq 255 ]]; then
      repair_console_artifacts
      return 1
    fi
    USE_WHIPTAIL=0
  fi
  # Prompts must not go to stdout: callers capture the answer with $().
  printf '%s [%s]: ' "${prompt}" "${default}" >&2
  read_console value
  if [[ -z "${value}" ]]; then
    value="${default}"
  fi
  repair_console_artifacts
  printf '%s' "${value}"
}

ui_password() {
  local prompt="$1"
  local value=""
  local rc=0
  prepare_console
  if [[ "${USE_WHIPTAIL}" -eq 1 ]]; then
    set +e
    value="$(whiptail --title "MMEK kiosk setup" --ok-button "OK" --cancel-button "Cancel" \
      --passwordbox "${prompt}

${PASSWORD_KEY_HINT}" "$(dlg_height 12)" "$(dlg_width 78)" 3>&1 1>&2 2>&3)"
    rc=$?
    set -e
    if [[ "${rc}" -eq 0 ]]; then
      repair_console_artifacts
      printf '%s' "${value}"
      return 0
    fi
    if [[ "${rc}" -eq 1 || "${rc}" -eq 255 ]]; then
      repair_console_artifacts
      return 1
    fi
    USE_WHIPTAIL=0
  fi
  printf '%s' "${prompt}" >&2
  read_console -s value
  printf '\n' >&2
  repair_console_artifacts
  printf '%s' "${value}"
}

ui_infobox() {
  local text="$1"
  local rc=0
  local lines height
  prepare_console
  lines="$(prompt_line_count "${text}")"
  height="$(dlg_height $((lines + 4)))"
  if [[ "${USE_WHIPTAIL}" -eq 1 ]]; then
    set +e
    whiptail --title "MMEK kiosk setup" --infobox "${text}" \
      "${height}" "$(dlg_width 78)"
    rc=$?
    set -e
    if ! whiptail_failed "${rc}"; then
      # Infobox returns immediately. Log artifacts, but do not repaint over it.
      scan_console_artifacts || true
      return 0
    fi
  fi
  printf '\n%s\n' "${text}" >&2
}

ui_scanning() {
  ui_infobox "Scanning for Wi-Fi networks..."
}

password_tty_ready() {
  [[ -c /dev/tty || -t 0 || "${MMEK_PASSWORD_KEYS:-0}" == 1 ]]
}

password_ui() {
  if [[ "${MMEK_SETUP_TEST:-0}" != 1 && -c /dev/tty ]]; then
    printf '%s' "$1" >/dev/tty
  else
    printf '%s' "$1" >&2
  fi
}

password_box_row() {
  # Double-quoted "\n" is the two characters \ and n. Emit a real newline
  # after each boxed line so the HDMI console draws the password dialog.
  local text="$1"
  local inner=62
  local pad
  if (( ${#text} > inner )); then
    text="${text:0:inner}"
  fi
  pad=$((inner - ${#text}))
  password_ui "  | ${text}$(printf '%*s' "${pad}" '') |"$'\n'
}

restore_password_tty() {
  if [[ -z "${PASSWORD_STTY_SAVE}" ]]; then
    return 0
  fi
  if [[ -c /dev/tty && "${MMEK_SETUP_TEST:-0}" != 1 ]]; then
    stty "${PASSWORD_STTY_SAVE}" </dev/tty >/dev/null 2>&1 || stty sane </dev/tty >/dev/null 2>&1 || true
  elif [[ -t 0 ]]; then
    stty "${PASSWORD_STTY_SAVE}" >/dev/null 2>&1 || stty sane >/dev/null 2>&1 || true
  fi
  PASSWORD_STTY_SAVE=""
}

save_password_tty() {
  PASSWORD_STTY_SAVE=""
  if [[ "${MMEK_SETUP_TEST:-0}" == 1 && "${MMEK_PASSWORD_KEYS:-0}" == 1 && ! -t 0 ]]; then
    return 0
  fi
  if [[ -c /dev/tty && "${MMEK_SETUP_TEST:-0}" != 1 ]]; then
    PASSWORD_STTY_SAVE="$(stty -g </dev/tty 2>/dev/null || true)"
    stty -echo -icanon min 1 time 0 </dev/tty >/dev/null 2>&1 || true
  elif [[ -t 0 ]]; then
    PASSWORD_STTY_SAVE="$(stty -g 2>/dev/null || true)"
    stty -echo -icanon min 1 time 0 >/dev/null 2>&1 || true
  fi
}

read_password_byte() {
  local dest_name="$1"
  local timeout="${2:-}"
  local _mmek_pw_byte=""
  local rc=0
  if [[ -n "${timeout}" ]]; then
    if [[ -t 0 || "${MMEK_SETUP_TEST:-0}" == 1 ]]; then
      IFS= read -r -n1 -t "${timeout}" _mmek_pw_byte || rc=$?
    elif [[ -c /dev/tty ]]; then
      IFS= read -r -n1 -t "${timeout}" _mmek_pw_byte </dev/tty || rc=$?
    else
      IFS= read -r -n1 -t "${timeout}" _mmek_pw_byte || rc=$?
    fi
  else
    if [[ -t 0 || "${MMEK_SETUP_TEST:-0}" == 1 ]]; then
      IFS= read -r -n1 _mmek_pw_byte || rc=$?
    elif [[ -c /dev/tty ]]; then
      IFS= read -r -n1 _mmek_pw_byte </dev/tty || rc=$?
    else
      IFS= read -r -n1 _mmek_pw_byte || rc=$?
    fi
  fi
  printf -v "${dest_name}" '%s' "${_mmek_pw_byte}"
  return "${rc}"
}

password_display_text() {
  local password="$1"
  local visible="$2"
  local i shown=""
  if [[ "${visible}" -eq 1 ]]; then
    printf '%s' "${password}"
    return 0
  fi
  for ((i = 0; i < ${#password}; i++)); do
    shown+="*"
  done
  printf '%s' "${shown}"
}

redraw_password_line() {
  local password="$1"
  local visible="$2"
  password_ui $'\r'"Password: $(password_display_text "${password}" "${visible}")"$'\033[K'
}

read_escape_password_key() {
  local dest_name="$1"
  local rest=""
  local _mmek_esc_byte=""
  printf -v "${dest_name}" '%s' "esc"
  if ! read_password_byte _mmek_esc_byte 0.15; then
    return 0
  fi
  rest="${_mmek_esc_byte}"
  if [[ "${_mmek_esc_byte}" == "[" ]]; then
    if ! read_password_byte _mmek_esc_byte 0.15; then
      return 0
    fi
    rest+="${_mmek_esc_byte}"
    if [[ "${_mmek_esc_byte}" == "[" ]]; then
      if ! read_password_byte _mmek_esc_byte 0.15; then
        return 0
      fi
      rest+="${_mmek_esc_byte}"
    elif [[ "${_mmek_esc_byte}" =~ [0-9] ]]; then
      while read_password_byte _mmek_esc_byte 0.15; do
        rest+="${_mmek_esc_byte}"
        [[ "${_mmek_esc_byte}" == "~" ]] && break
      done
    fi
  elif [[ "${_mmek_esc_byte}" == "O" ]]; then
    if read_password_byte _mmek_esc_byte 0.15; then
      rest+="${_mmek_esc_byte}"
    fi
  fi
  case "${rest}" in
    "[[B"|OQ|"12~") printf -v "${dest_name}" '%s' "f2" ;;
  esac
}

ui_password_keys() {
  local prompt="$1"
  local password=""
  local visible=0
  local ch=""
  local key=""
  local rc=0

  prepare_console
  if [[ "${USE_WHIPTAIL}" -eq 1 ]]; then
    paint_setup_background
    password_ui $'\n'"  +----------------------------------------------------------------+"$'\n'
    password_ui "  | MMEK kiosk setup                                               |"$'\n'
    password_ui "  |                                                                |"$'\n'
    password_box_row "${prompt}"
    password_box_row "${PASSWORD_KEY_HINT}"
    password_ui "  +----------------------------------------------------------------+"$'\n'$'\n'
  else
    password_ui $'\n'"${prompt}"$'\n'"${PASSWORD_KEY_HINT}"$'\n\n'
  fi
  save_password_tty
  redraw_password_line "${password}" "${visible}"

  while true; do
    rc=0
    read_password_byte ch || rc=$?
    if [[ "${rc}" -ne 0 && -z "${ch}" ]]; then
      restore_password_tty
      password_ui $'\n'
      repair_console_artifacts
      return 1
    fi
    if [[ -z "${ch}" || "${ch}" == $'\n' || "${ch}" == $'\r' ]]; then
      restore_password_tty
      password_ui $'\n'
      repair_console_artifacts
      printf '%s' "${password}"
      return 0
    fi
    if [[ "${ch}" == $'\177' || "${ch}" == $'\b' ]]; then
      if [[ -n "${password}" ]]; then
        password="${password%?}"
      fi
      redraw_password_line "${password}" "${visible}"
      continue
    fi
    if [[ "${ch}" == $'\033' ]]; then
      key=""
      read_escape_password_key key
      if [[ "${key}" == "f2" ]]; then
        if [[ "${visible}" -eq 1 ]]; then
          visible=0
        else
          visible=1
        fi
        redraw_password_line "${password}" "${visible}"
        continue
      fi
      if [[ "${key}" == "esc" ]]; then
        restore_password_tty
        password_ui $'\n'
        repair_console_artifacts
        return 1
      fi
      continue
    fi
    if [[ "${ch}" == $'\t' ]]; then
      continue
    fi
    password+="${ch}"
    redraw_password_line "${password}" "${visible}"
  done
}

ui_yesno() {
  local prompt="$1"
  local default="${2:-Y}"
  local rc=0
  prepare_console
  if [[ "${USE_WHIPTAIL}" -eq 1 ]]; then
    set +e
    if [[ "${default}" == "N" ]]; then
      whiptail --title "MMEK kiosk setup" --yes-button "Yes" --no-button "No" \
        --defaultno --yesno "${prompt}

${KEY_HINT}" "$(dlg_height 16)" "$(dlg_width 78)"
    else
      whiptail --title "MMEK kiosk setup" --yes-button "Yes" --no-button "No" \
        --yesno "${prompt}

${KEY_HINT}" "$(dlg_height 16)" "$(dlg_width 78)"
    fi
    rc=$?
    set -e
    if [[ "${rc}" -eq 0 ]]; then
      repair_console_artifacts
      return 0
    fi
    if [[ "${rc}" -eq 1 || "${rc}" -eq 255 ]]; then
      repair_console_artifacts
      return 1
    fi
    USE_WHIPTAIL=0
  fi
  local answer_rc=0
  prompt_yes_no "${prompt}" "${default}" || answer_rc=$?
  repair_console_artifacts
  return "${answer_rc}"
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
  stop_artifact_watch
  restore_password_tty
  restore_console_colors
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
  ui_infobox "Enter the mmek password when asked."
  restore_console_colors
  exec sudo -- "$0" --accepted
}

cms_host() {
  local url=""
  if [[ -f "${ENV_FILE}" ]]; then
    url="$(awk -F= '/^CMS_URL=/{print substr($0,9); exit}' "${ENV_FILE}")"
  elif [[ -f "${KIOSK_CONF}" ]]; then
    url="$(awk -F= '/^CMS_URL=/{print substr($0,9); exit}' "${KIOSK_CONF}")"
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

wait_for_wlan() {
  local _
  for _ in $(seq 1 15); do
    if nmcli -g GENERAL.DEVICE device show wlan0 >/dev/null 2>&1; then
      return 0
    fi
    setup_pause 1
  done
  return 1
}

apply_country() {
  local country="$1"
  if command -v raspi-config >/dev/null 2>&1; then
    run_logged raspi-config nonint do_wifi_country "${country}"
  fi
  run_logged rfkill unblock wifi || true
  run_logged nmcli radio wifi on
  wait_for_wlan || true
}

list_networks() {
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

scan_networks() {
  nmcli device wifi rescan >/dev/null 2>&1 || true
  setup_pause 2
  list_networks || true
}

wait_for_scan() {
  local scan=""
  local _
  wait_for_wlan || true
  for _ in $(seq 1 8); do
    scan="$(scan_networks || true)"
    if [[ -n "${scan}" ]]; then
      printf '%s' "${scan}"
      return 0
    fi
  done
  printf '%s' "${scan}"
}

forget_wifi_ssid() {
  local ssid="$1"
  local name type current
  nmcli device disconnect wlan0 >/dev/null 2>&1 || true
  while IFS=: read -r name type; do
    [[ "${type}" == "802-11-wireless" || "${type}" == "wifi" ]] || continue
    current="$(nmcli -g 802-11-wireless.ssid connection show "${name}" 2>/dev/null || true)"
    if [[ "${current}" == "${ssid}" || "${name}" == "${ssid}" ]]; then
      nmcli connection delete "${name}" >/dev/null 2>&1 || true
    fi
  done < <(nmcli -t -f NAME,TYPE connection show 2>/dev/null || true)
}

choose_network() {
  local scan line ssid signal security idx choice hidden first_pass="${1:-0}"
  local rc=0
  SELECTED_EXIT=0
  while true; do
    if [[ "${first_pass}" -eq 1 ]]; then
      scan="$(wait_for_scan || true)"
      first_pass=0
    else
      scan="$(scan_networks || true)"
    fi
    prepare_console
    if [[ "${USE_WHIPTAIL}" -eq 1 ]]; then
      local args=()
      local item_count=3
      local menu_prompt=""
      local menu_height=""
      local menu_list=""
      args+=("H" "Enter a hidden network")
      idx=1
      while IFS=$'\t' read -r ssid signal security; do
        [[ -n "${ssid}" ]] || continue
        args+=("${idx}" "${ssid}  signal ${signal}  ${security:-open}")
        idx=$((idx + 1))
        item_count=$((item_count + 1))
      done <<< "${scan}"
      args+=("R" "Rescan")
      args+=("X" "Exit setup")
      menu_prompt="Select the facility Wi-Fi network

${KEY_HINT}"
      menu_list="$(menu_rows "${item_count}" "${menu_prompt}")"
      if (( item_count > menu_list )); then
        menu_prompt="${menu_prompt}
Up/Down shows more networks."
        menu_list="$(menu_rows "${item_count}" "${menu_prompt}")"
      fi
      menu_height="$(menu_dialog_height "${item_count}" "${menu_prompt}")"
      set +e
      choice="$(whiptail --title "MMEK kiosk setup" --ok-button "Select" --cancel-button "Back" \
        --menu "${menu_prompt}" "${menu_height}" "$(dlg_width 78)" "${menu_list}" "${args[@]}" 3>&1 1>&2 2>&3)"
      rc=$?
      set -e
      repair_console_artifacts
      if [[ "${rc}" -eq 1 || "${rc}" -eq 255 ]]; then
        return 1
      fi
      if [[ "${rc}" -ne 0 ]]; then
        USE_WHIPTAIL=0
        continue
      fi
    else
      echo
      echo "Available Wi-Fi networks:"
      echo "  H) Enter a hidden network"
      idx=1
      while IFS=$'\t' read -r ssid signal security; do
        [[ -n "${ssid}" ]] || continue
        printf '  %s) %s  signal %s  %s\n' "${idx}" "${ssid}" "${signal}" "${security:-open}"
        idx=$((idx + 1))
      done <<< "${scan}"
      echo "  R) Rescan"
      echo "  X) Exit setup"
      echo "  B) Back"
      printf 'Selection: '
      read_console choice
    fi
    case "${choice}" in
      R|r)
        ui_scanning
        continue
        ;;
      B|b) return 1 ;;
      X|x)
        SELECTED_EXIT=1
        return 1
        ;;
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
        ui_msg "Choose a listed number, a hidden network, Rescan, Back, or Exit."
        ;;
    esac
  done
}

wifi_needs_password() {
  local security="$1"
  [[ -n "${security}" && "${security}" != "--" ]]
}

ask_wifi_password() {
  local ssid="$1"
  local prompt="Password for ${ssid}:"
  if [[ "${MMEK_SETUP_TEST:-0}" == 1 && "${MMEK_PASSWORD_KEYS:-0}" != 1 ]]; then
    ui_password "${prompt}"
    return
  fi
  if password_tty_ready; then
    ui_password_keys "${prompt}"
    return
  fi
  ui_password "${prompt}"
}

connect_wifi() {
  local country ssid password security hidden confirm password_display
  while true; do
    country="$(ui_input "WLAN country code. Enter ? for examples." "${DEFAULT_COUNTRY}")" || {
      ui_msg "Setup cancelled. Run sudo mmek-wifi-setup later if needed."
      exit 1
    }
    country="$(trim_ws "${country}")"
    if [[ "${country}" == "?" ]]; then
      ui_msg "Use a two-letter ISO country code. Examples: BZ US GB MX GT HN SV CR PA"
      continue
    fi
    country="$(printf '%s' "${country}" | tr '[:lower:]' '[:upper:]')"
    if [[ ! "${country}" =~ ^[A-Z]{2}$ ]]; then
      ui_msg "Country must be two letters, for example BZ."
      continue
    fi
    ui_scanning
    apply_country "${country}"
    while true; do
      SELECTED_SSID=""
      SELECTED_SECURITY=""
      SELECTED_HIDDEN=0
      SELECTED_EXIT=0
      if ! choose_network 1; then
        if [[ "${SELECTED_EXIT}" -eq 1 ]]; then
          ui_msg "Setup stopped. Run sudo mmek-wifi-setup later if needed."
          exit 0
        fi
        break
      fi
      ssid="${SELECTED_SSID}"
      security="${SELECTED_SECURITY}"
      hidden="${SELECTED_HIDDEN}"
      while true; do
        password=""
        if wifi_needs_password "${security}"; then
          password="$(ask_wifi_password "${ssid}")" || break
        fi
        if [[ -n "${password}" ]]; then
          password_display="********"
        else
          password_display="(none)"
        fi
        confirm="Country: ${country}
SSID: ${ssid}
Security: ${security:-open}
Password: ${password_display}

Connect with these settings?"
        if ! ui_yesno "${confirm}" Y; then
          password=""
          # One step back: secured networks return to the password, and
          # open networks return to the Wi-Fi list.
          if wifi_needs_password "${security}"; then
            continue
          fi
          break
        fi
        forget_wifi_ssid "${ssid}"
        local cmd=(nmcli device wifi connect "${ssid}")
        if [[ -n "${password}" ]]; then
          cmd+=(password "${password}")
        fi
        if [[ "${hidden}" -eq 1 ]]; then
          cmd+=(hidden yes)
        fi
        ui_infobox "Connecting to ${ssid}..."
        if ! run_logged "${cmd[@]}"; then
          password=""
          ui_msg "Could not join ${ssid}. The password was cleared. Check the password and signal, then try again."
          continue
        fi
        ui_infobox "Waiting for a network address..."
        local ready=0
        for _ in $(seq 1 30); do
          if wifi_connected; then
            ready=1
            break
          fi
          setup_pause 2
        done
        password=""
        if [[ "${ready}" -ne 1 ]]; then
          forget_wifi_ssid "${ssid}"
          ui_msg "Joined ${ssid}, but no default route appeared yet. The password was cleared. Check DHCP and try again."
          continue
        fi
        WLAN_IP="$(ip -4 -br addr show wlan0 | awk '{print $3}')"
        WLAN_MAC="$(cat "${WLAN_MAC_FILE}" 2>/dev/null || true)"
        ui_msg "Wi-Fi connected.
Address: ${WLAN_IP:-unknown}
wlan0 MAC: ${WLAN_MAC:-unknown}

Reserve this MAC in DHCP after setup."
        return 0
      done
    done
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

progress_status_board() {
  local host="$1"
  local first_boot_ok="$2"
  local ts_ok="$3"
  local cms_ok="$4"
  local ts_ip="$5"
  printf 'MMEK kiosk setup: %s\n\n' "${host}"
  status_line "Wi-Fi" "$(if wifi_connected; then echo yes; else echo no; fi)" "$(ip -4 -br addr show wlan0 2>/dev/null | awk '{print $3}')"
  status_line "First boot" "${first_boot_ok}" "$(first_boot_state)"
  status_line "Tailscale" "${ts_ok}" "${ts_ip}"
  status_line "CMS name" "${cms_ok}" "$(cms_host)"
  printf '\nThe background first-boot service logs to %s.\n' "${FIRST_BOOT_LOG}"
}

show_progress() {
  local host ts_ip first_boot_ok ts_ok cms_ok board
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
    board="$(progress_status_board "${host}" "${first_boot_ok}" "${ts_ok}" "${cms_ok}" "${ts_ip}")"
    if [[ "${USE_WHIPTAIL}" -eq 1 ]]; then
      ui_infobox "Waiting for Tailscale and the CMS name...

${board}"
    else
      clear || true
      printf '%s\n' "${board}"
    fi
    if [[ "${first_boot_ok}" == "yes" && "${ts_ok}" == "yes" && "${cms_ok}" == "yes" ]]; then
      if [[ "${USE_WHIPTAIL}" -eq 1 ]]; then
        ui_infobox "Network setup looks good."
      else
        echo
        echo "Network setup looks good."
      fi
      setup_pause 2
      return 0
    fi
    if [[ "$(first_boot_state)" == "failed" ]]; then
      if [[ "${USE_WHIPTAIL}" -eq 1 ]]; then
        if ui_yesno "First boot stopped. Details are in ${FIRST_BOOT_LOG}. Retry first boot?" Y; then
          ensure_first_boot
        else
          ui_msg "Setup stopped. Run sudo mmek-wifi-setup later if needed."
          exit 0
        fi
      else
        echo
        echo "First boot stopped. Details are in ${FIRST_BOOT_LOG}."
        echo
        printf 'Press Enter to retry first boot, or Ctrl+C to leave setup. '
        local _retry=""
        read_console _retry
        ensure_first_boot
      fi
    fi
    setup_pause 2
  done
}

arexibo_registered() {
  journalctl -u arexibo.service -b --no-pager -o cat 2>/dev/null | grep -Eiq 'register|authoris|waiting|ready|xmds'
}

release_screen_and_watch_player() {
  local host display_group
  host="$(hostname -s 2>/dev/null || hostname)"
  display_group=""
  if [[ -f "${KIOSK_CONF}" ]]; then
    display_group="$(awk -F= '/^DISPLAY_GROUP=/{print $2; exit}' "${KIOSK_CONF}")"
  fi
  ui_msg "Check this display in Xibo CMS.

Hostname: ${host}
If ${host} was already authorised, it should reconnect on its own.
Otherwise:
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
    local player_board
    player_board="MMEK kiosk setup: ${host}

$(status_line "Display service" "${display_ok}" "")
$(status_line "Player service" "${player_ok}" "")
$(status_line "Xibo registration" "${registered}" "")

If the panel switches to the player, press Ctrl+Alt+F1 to return here.
If ${host} is not already authorised, authorise it in Xibo CMS Displays."
    if [[ "${USE_WHIPTAIL}" -eq 1 ]]; then
      ui_infobox "Starting the player on this screen...

${player_board}"
    else
      clear || true
      printf '%s\n' "${player_board}"
    fi
    if [[ "${display_ok}" == "yes" && "${player_ok}" == "yes" && "${registered}" == "yes" ]]; then
      break
    fi
    setup_pause 2
  done
  ui_msg "Setup on this kiosk is finished.

If ${host} is not authorised yet, authorise it in Xibo CMS Displays.
After authorisation, scheduled content should appear on the panel.
You can remove the USB keyboard."
  cat > "${ISSUE_FILE}" <<'EOF'
\S
Kernel \r on an \m (\l)

EOF
  chmod 0644 "${ISSUE_FILE}"
}

# --- main -------------------------------------------------------------------

main() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --accepted) ACCEPTED=1 ;;
      -h|--help) usage; exit 0 ;;
      *) usage; exit 2 ;;
    esac
    shift
  done

  if [[ ! -t 0 ]] && ! { [[ -c /dev/tty ]] && true </dev/tty; } 2>/dev/null; then
    # Mocked tests run on GitHub Actions without a controlling terminal.
    # Production still requires stdin or an openable /dev/tty.
    if [[ "${MMEK_SETUP_TEST:-0}" != 1 ]]; then
      echo "mmek-wifi-setup needs an interactive console." >&2
      exit 1
    fi
  fi

  enable_setup_ui

  if [[ "${ACCEPTED}" -eq 0 ]]; then
    if ! ui_yesno "Would you like to begin the automatic setup?" Y; then
      ui_msg "Setup skipped. Run sudo mmek-wifi-setup later if needed."
      restore_console_colors
      exit 0
    fi
  fi

  need_root
  trap cleanup EXIT

  quiet_setup_console
  start_artifact_watch
  setup_log "setup UI started"
  enable_setup_ui

  install -d -m 0755 "${RUN_DIR}"
  if setup_is_running; then
    if ! ui_yesno "Automatic setup is already running in another session. Start anyways?" N; then
      ui_msg "Leaving the other setup session running."
      REGISTERED=0
      stop_artifact_watch
      trap - EXIT
      restore_console_colors
      exit 0
    fi
  fi
  register_instance

  if ! wifi_connected; then
    connect_wifi
  else
    ui_msg "Wi-Fi is already connected.
Address: $(ip -4 -br addr show wlan0 | awk '{print $3}')
wlan0 MAC: $(cat "${WLAN_MAC_FILE}" 2>/dev/null || true)"
  fi

  ensure_first_boot
  show_progress
  release_screen_and_watch_player
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
