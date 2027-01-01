#!/bin/bash
# Mocked tests for the kiosk first-boot setup script.
# Run from the repo root:
#   bash ops/players/image/tests/test_mmek_wifi_setup.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
SCRIPT="${ROOT}/ops/players/image/stage-kiosk/files/mmek-wifi-setup.sh"
FAKES="${ROOT}/ops/players/image/tests/fakes"
PASS=0
FAIL=0

chmod +x "${FAKES}/"* "${SCRIPT}" 2>/dev/null || true

fail() {
  echo "FAIL: $*" >&2
  FAIL=$((FAIL + 1))
}

pass() {
  echo "PASS: $*"
  PASS=$((PASS + 1))
}

assert_eq() {
  local got="$1" want="$2" label="$3"
  if [[ "${got}" == "${want}" ]]; then
    pass "${label}"
  else
    fail "${label}: got '${got}' want '${want}'"
  fi
}

assert_contains() {
  local haystack="$1" needle="$2" label="$3"
  if [[ "${haystack}" == *"${needle}"* ]]; then
    pass "${label}"
  else
    fail "${label}: missing '${needle}'"
    printf '%s\n' "${haystack}" >&2
  fi
}

assert_file() {
  local path="$1" label="$2"
  if [[ -f "${path}" ]]; then
    pass "${label}"
  else
    fail "${label}: missing ${path}"
  fi
}

new_sandbox() {
  SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/mmek-setup-test.XXXXXX")"
  export MMEK_FAKE_STATE="${SANDBOX}/state"
  export MMEK_RUN_DIR="${SANDBOX}/run"
  export MMEK_MARKER="${SANDBOX}/first-boot-complete"
  export MMEK_ENV_FILE="${SANDBOX}/arexibo.env"
  export MMEK_FIRST_BOOT_LOG="${SANDBOX}/first-boot.log"
  export MMEK_KIOSK_CONF="${SANDBOX}/kiosk.conf"
  export MMEK_ISSUE_FILE="${SANDBOX}/issue"
  export MMEK_WLAN_MAC_FILE="${SANDBOX}/wlan0-mac"
  export MMEK_SETUP_TEST=1
  export MMEK_SETUP_FAST=1
  export MMEK_FAKE_WIFI_PASSWORD=secret
  unset MMEK_TERM_ROWS MMEK_TERM_COLS MMEK_PASSWORD_KEYS
  unset MMEK_FAKE_OPEN_SSID MMEK_FAKE_NO_ROUTE
  mkdir -p "${MMEK_FAKE_STATE}" "${MMEK_RUN_DIR}"
  printf 'CMS_URL=https://cms.test\n' > "${MMEK_ENV_FILE}"
  printf 'CMS_URL=https://cms.test\nDISPLAY_GROUP=lobby\n' > "${MMEK_KIOSK_CONF}"
  printf 'aa:bb:cc:dd:ee:ff\n' > "${MMEK_WLAN_MAC_FILE}"
  printf 'FacilityWiFi:80:WPA2\n' > "${MMEK_FAKE_STATE}/scan.txt"
  : > "${MMEK_FAKE_STATE}/whiptail.queue"
  PATH="${FAKES}:${PATH}"
  export PATH
}

cleanup_sandbox() {
  if [[ -n "${SANDBOX:-}" && -d "${SANDBOX}" ]]; then
    rm -rf "${SANDBOX}"
  fi
}

queue() {
  printf '%s\n' "$@" > "${MMEK_FAKE_STATE}/whiptail.queue"
}

run_setup() {
  local mode="$1"
  shift
  local out="${SANDBOX}/stdout"
  local err="${SANDBOX}/stderr"
  set +e
  if [[ "${mode}" == "whiptail" ]]; then
    MMEK_SETUP_FORCE_WHIPTAIL=1 timeout 15 bash "${SCRIPT}" --accepted "$@" >"${out}" 2>"${err}"
  else
    MMEK_SETUP_FORCE_WHIPTAIL=0 timeout 15 bash "${SCRIPT}" --accepted "$@" >"${out}" 2>"${err}"
  fi
  SETUP_RC=$?
  set -e
  SETUP_OUT="$(cat "${out}")"
  SETUP_ERR="$(cat "${err}")"
}

# --- unit: captured default country survives prepare_console -----------------

test_captured_default_country() {
  new_sandbox
  export MMEK_SETUP_FORCE_WHIPTAIL=1
  queue DEFAULT
  # shellcheck disable=SC1090
  source "${SCRIPT}"
  USE_WHIPTAIL=1
  prepare_console
  local country=""
  country="$(ui_input "WLAN country code. Enter ? for examples." "BZ")"
  assert_eq "${country}" "BZ" "captured ui_input default BZ is returned"
  cleanup_sandbox
}

test_captured_password() {
  new_sandbox
  queue secret
  # shellcheck disable=SC1090
  source "${SCRIPT}"
  USE_WHIPTAIL=1
  prepare_console
  local password=""
  password="$(ui_password "Password for FacilityWiFi:")"
  assert_eq "${password}" "secret" "captured ui_password value is returned"
  cleanup_sandbox
}

# --- happy paths -------------------------------------------------------------

happy_whiptail_queue() {
  queue DEFAULT 1 secret YES
}

test_happy_whiptail_default_country() {
  new_sandbox
  happy_whiptail_queue
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "whiptail happy path exits 0"
  if [[ "${SETUP_RC}" != "0" ]]; then
    echo "whiptail happy path stderr:" >&2
    printf '%s\n' "${SETUP_ERR}" >&2
  fi
  assert_file "${MMEK_FAKE_STATE}/wifi-connected" "whiptail happy path connects Wi-Fi"
  assert_contains "$(cat "${MMEK_FAKE_STATE}/raspi-config.log" 2>/dev/null || true)" "BZ" "default country BZ is applied"
  assert_file "${MMEK_RUN_DIR}/setup-ui-complete" "setup UI releases the console"
  local log
  log="$(cat "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)"
  assert_contains "${log}" "Scanning for Wi-Fi" "happy path shows scan in progress"
  assert_contains "${log}" "Connecting to FacilityWiFi" "happy path shows Wi-Fi connect in progress"
  assert_contains "${log}" "Waiting for a network address" "happy path waits for a network address"
  assert_contains "${log}" "Waiting for Tailscale and the CMS name" "happy path waits for Tailscale and CMS"
  assert_contains "${log}" "Network setup looks good." "progress completes"
  assert_contains "${log}" "Starting the player on this screen" "happy path waits for player start"
  assert_contains "${log}" "Password: ********" "confirm summary masks the password"
  if [[ "${log}" == *"Password: secret"* ]]; then
    fail "confirm summary must not show the password in the clear"
  else
    pass "confirm summary does not show the password in the clear"
  fi
  if [[ "${log}" == *"Show the Wi-Fi password"* ]]; then
    fail "happy path should not ask whether to show the password"
  else
    pass "happy path types the password without a show-password question"
  fi
  cleanup_sandbox
}

test_happy_line_default_country() {
  new_sandbox
  # country empty=default, SSID 1, password, confirm empty=Y, then msg Enters
  printf '\n1\nsecret\n\n\n\n\n' | {
    MMEK_SETUP_FORCE_WHIPTAIL=0 timeout 15 bash "${SCRIPT}" --accepted >"${SANDBOX}/stdout" 2>"${SANDBOX}/stderr"
    echo $? > "${SANDBOX}/rc"
  }
  assert_eq "$(cat "${SANDBOX}/rc")" "0" "line-prompt happy path exits 0"
  assert_file "${MMEK_FAKE_STATE}/wifi-connected" "line-prompt happy path connects Wi-Fi"
  assert_contains "$(cat "${SANDBOX}/stderr")" "Scanning for Wi-Fi" "line-prompt shows scan in progress"
  assert_contains "$(cat "${SANDBOX}/stderr")" "Connecting to FacilityWiFi" "line-prompt shows Wi-Fi connect in progress"
  assert_contains "$(cat "${SANDBOX}/stdout")" "Network setup looks good." "line-prompt progress completes"
  if [[ ! -f "${MMEK_FAKE_STATE}/wifi-connected" ]]; then
    echo "line-prompt stdout:" >&2
    cat "${SANDBOX}/stdout" >&2 || true
    echo "line-prompt stderr:" >&2
    cat "${SANDBOX}/stderr" >&2 || true
  fi
  cleanup_sandbox
}

test_lowercase_country() {
  new_sandbox
  queue bz 1 secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "lowercase bz is accepted"
  assert_contains "$(cat "${MMEK_FAKE_STATE}/raspi-config.log" 2>/dev/null || true)" "BZ" "lowercase bz is uppercased"
  cleanup_sandbox
}

test_question_mark_examples() {
  new_sandbox
  queue '?' DEFAULT 1 secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "question mark then BZ succeeds"
  assert_contains "$(cat "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)" "two-letter ISO country code" "question mark shows examples"
  cleanup_sandbox
}

test_open_network() {
  new_sandbox
  printf 'OpenNet:70:--\n' > "${MMEK_FAKE_STATE}/scan.txt"
  queue DEFAULT 1 YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "open network happy path exits 0"
  assert_eq "$(cat "${MMEK_FAKE_STATE}/last-password")" "" "open network sends no password"
  cleanup_sandbox
}

test_hidden_ssid() {
  new_sandbox
  queue DEFAULT H HiddenNet secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "hidden SSID path exits 0"
  assert_eq "$(cat "${MMEK_FAKE_STATE}/last-ssid")" "HiddenNet" "hidden SSID is used"
  cleanup_sandbox
}

test_rescan_shows_scanning() {
  new_sandbox
  queue DEFAULT R 1 secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "rescan path exits 0"
  local hits
  hits="$(grep -c 'Scanning for Wi-Fi' "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)"
  if (( hits >= 2 )); then
    pass "rescan shows scanning feedback again"
  else
    fail "expected scanning feedback on first scan and rescan, got ${hits}"
  fi
  cleanup_sandbox
}

test_show_password() {
  new_sandbox
  export MMEK_PASSWORD_KEYS=1
  # shellcheck disable=SC1090
  source "${SCRIPT}"
  USE_WHIPTAIL=0
  local password="" rc=0 shown=""
  set +e
  password="$(printf 'ab\033[[B\n' | ask_wifi_password FacilityWiFi 2>"${SANDBOX}/pw.err")"
  rc=$?
  set -e
  shown="$(cat "${SANDBOX}/pw.err")"
  assert_eq "${rc}" "0" "F2 password entry succeeds"
  assert_eq "${password}" "ab" "F2 password entry returns the typed value"
  assert_contains "${shown}" "Password: **" "password entry starts masked"
  assert_contains "${shown}" "Password: ab" "F2 reveals the password on the same screen"
  assert_contains "${shown}" "F2 shows or hides the password" "password screen documents F2"
  if [[ "${shown}" == *'\n'* ]]; then
    fail "line-mode password screen printed a literal \\n"
  else
    pass "line-mode password screen interprets newlines"
  fi

  USE_WHIPTAIL=1
  shown=""
  set +e
  password="$(printf 'cd\033[[B\n' | ui_password_keys "Password for FacilityWiFi:" 2>"${SANDBOX}/pw-box.err")"
  rc=$?
  set -e
  shown="$(cat "${SANDBOX}/pw-box.err")"
  assert_eq "${rc}" "0" "F2 password entry on the blue setup screen succeeds"
  assert_eq "${password}" "cd" "F2 password entry on the blue setup screen returns the typed value"
  assert_contains "${shown}" "MMEK kiosk setup" "password screen keeps the setup title"
  assert_contains "${shown}" "Password: **" "blue password screen starts masked"
  assert_contains "${shown}" "Password: cd" "F2 reveals the password on the blue setup screen"
  if [[ "${shown}" == *'\n'* ]]; then
    fail "blue password screen printed a literal \\n"
    printf '%s\n' "${shown}" >&2
  else
    pass "blue password screen interprets newlines"
  fi
  local box_header=""
  box_header="$(printf '%s' "${shown}" | awk 'BEGIN{RS="Password:"} NR==1{print}')"
  if printf '%s\n' "${box_header}" | grep -qx '  | MMEK kiosk setup                                               |'; then
    pass "blue password screen puts the setup title on its own line"
  else
    fail "blue password screen title is not on its own boxed line"
    printf '%s\n' "${box_header}" >&2
  fi
  if printf '%s\n' "${box_header}" | grep -q '^  | Password for FacilityWiFi:'; then
    pass "blue password screen puts the SSID prompt on its own line"
  else
    fail "blue password screen SSID prompt is not on its own boxed line"
    printf '%s\n' "${box_header}" >&2
  fi
  if printf '%s\n' "${box_header}" | grep -q '^  | Enter = OK. F2 shows or hides the password. Esc goes back.'; then
    pass "blue password screen puts the key hint on its own line"
  else
    fail "blue password screen key hint is not on its own boxed line"
    printf '%s\n' "${box_header}" >&2
  fi
  unset MMEK_PASSWORD_KEYS

  queue DEFAULT 1 secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "masked confirm after password entry exits 0"
  local log
  log="$(cat "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)"
  assert_contains "${log}" "Password: ********" "confirm summary stays masked"
  if [[ "${log}" == *"Password: secret"* ]]; then
    fail "confirm summary showed the password after entry"
  else
    pass "confirm summary hides the password after entry"
  fi
  cleanup_sandbox
}

test_wifi_already_connected() {
  new_sandbox
  printf 'yes\n' > "${MMEK_FAKE_STATE}/wifi-connected"
  printf 'yes\n' > "${MMEK_FAKE_STATE}/default-route"
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "already-connected path exits 0"
  assert_contains "$(cat "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)" "already connected" "already-connected skips country prompt"
  if grep -q 'do_wifi_country' "${MMEK_FAKE_STATE}/raspi-config.log" 2>/dev/null; then
    fail "already-connected should not set country"
  else
    pass "already-connected skips country apply"
  fi
  cleanup_sandbox
}

# --- negative paths ----------------------------------------------------------

test_invalid_countries_retry() {
  new_sandbox
  queue B BELIZE 12 '' BZ 1 secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "invalid countries retry then succeed"
  local hits
  hits="$(grep -c 'Country must be two letters' "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)"
  if (( hits >= 4 )); then
    pass "invalid country shows two-letter error"
  else
    fail "expected repeated two-letter errors, got ${hits}"
  fi
  cleanup_sandbox
}

test_cancel_country() {
  new_sandbox
  queue CANCEL
  run_setup whiptail
  assert_eq "${SETUP_RC}" "1" "cancel country exits 1"
  assert_contains "$(cat "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)" "Setup cancelled" "cancel country shows a cancelled dialog"
  cleanup_sandbox
}

test_empty_scan_menu_and_exit() {
  new_sandbox
  : > "${MMEK_FAKE_STATE}/scan.txt"
  queue DEFAULT X
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "exit from empty scan exits 0"
  assert_contains "$(cat "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)" "Setup stopped" "exit setup is reported"
  local log
  log="$(cat "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)"
  assert_contains "${log}" "Enter a hidden network" "empty scan still offers hidden network"
  assert_contains "${log}" "Rescan" "empty scan still offers Rescan"
  assert_contains "${log}" "Exit setup" "empty scan still offers Exit"
  cleanup_sandbox
}

test_back_from_network() {
  new_sandbox
  queue DEFAULT CANCEL DEFAULT 1 secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "back from network returns to country and succeeds"
  local countries
  countries="$(grep -c 'WLAN country code' "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)"
  if (( countries >= 2 )); then
    pass "back from network shows the country prompt again"
  else
    fail "expected country prompt after network Back, got ${countries}"
  fi
  cleanup_sandbox
}

test_back_from_network_esc() {
  new_sandbox
  queue DEFAULT ESC DEFAULT 1 secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "Esc from network returns to country and succeeds"
  local countries
  countries="$(grep -c 'WLAN country code' "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)"
  if (( countries >= 2 )); then
    pass "Esc from network shows the country prompt again"
  else
    fail "expected country prompt after network Esc, got ${countries}"
  fi
  cleanup_sandbox
}

test_cancel_hidden_ssid() {
  new_sandbox
  queue DEFAULT H CANCEL 1 secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "cancel hidden SSID returns to the network list"
  local menus
  menus="$(grep -c 'Select the facility Wi-Fi network' "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)"
  if (( menus >= 2 )); then
    pass "cancel hidden SSID shows the network list again"
  else
    fail "expected network list after hidden SSID cancel, got ${menus}"
  fi
  cleanup_sandbox
}

test_cancel_password() {
  new_sandbox
  queue DEFAULT 1 CANCEL 1 secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "cancel password returns to the network list"
  local menus passwords
  menus="$(grep -c 'Select the facility Wi-Fi network' "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)"
  passwords="$(grep -c 'Password for FacilityWiFi' "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)"
  if (( menus >= 2 )); then
    pass "cancel password shows the network list again"
  else
    fail "expected network list after password cancel, got ${menus}"
  fi
  if (( passwords >= 2 )); then
    pass "password is asked again after returning from cancel"
  else
    fail "expected password prompt after reselecting, got ${passwords}"
  fi
  cleanup_sandbox
}

test_password_esc_keys() {
  new_sandbox
  export MMEK_PASSWORD_KEYS=1
  # shellcheck disable=SC1090
  source "${SCRIPT}"
  USE_WHIPTAIL=1
  local password="" rc=0
  set +e
  password="$(printf '\033' | ui_password_keys "Password for FacilityWiFi:" 2>"${SANDBOX}/pw-esc.err")"
  rc=$?
  set -e
  assert_eq "${rc}" "1" "Esc on the password screen goes back"
  assert_eq "${password}" "" "Esc on the password screen returns no password"
  unset MMEK_PASSWORD_KEYS
  cleanup_sandbox
}

count_whiptail_matches() {
  local needle="$1"
  grep -c "${needle}" "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true
}

test_decline_open_confirm() {
  new_sandbox
  printf 'TindallMedia:82:--\n' > "${MMEK_FAKE_STATE}/scan.txt"
  export MMEK_FAKE_OPEN_SSID=TindallMedia
  queue DEFAULT 1 NO 1 YES
  run_setup whiptail
  unset MMEK_FAKE_OPEN_SSID
  assert_eq "${SETUP_RC}" "0" "open-network confirm No then retry succeeds"
  local menus confirms
  menus="$(count_whiptail_matches 'Select the facility Wi-Fi network')"
  confirms="$(count_whiptail_matches 'Connect with these settings')"
  if (( menus >= 2 )); then
    pass "open-network confirm No returns to the network list"
  else
    fail "open-network confirm No stayed on the summary, menus=${menus}"
  fi
  if (( confirms >= 2 )); then
    pass "open-network confirm is shown again after reselecting"
  else
    fail "expected a second open-network confirm, got ${confirms}"
  fi
  assert_eq "$(cat "${MMEK_FAKE_STATE}/last-ssid")" "TindallMedia" "open-network retry uses the selected SSID"
  cleanup_sandbox
}

test_esc_open_confirm() {
  new_sandbox
  printf 'TindallMedia:82:--\n' > "${MMEK_FAKE_STATE}/scan.txt"
  export MMEK_FAKE_OPEN_SSID=TindallMedia
  queue DEFAULT 1 ESC 1 YES
  run_setup whiptail
  unset MMEK_FAKE_OPEN_SSID
  assert_eq "${SETUP_RC}" "0" "open-network confirm Esc then retry succeeds"
  local menus
  menus="$(count_whiptail_matches 'Select the facility Wi-Fi network')"
  if (( menus >= 2 )); then
    pass "open-network confirm Esc returns to the network list"
  else
    fail "open-network confirm Esc stayed on the summary, menus=${menus}"
  fi
  cleanup_sandbox
}

test_decline_secured_confirm() {
  new_sandbox
  queue DEFAULT 1 secret NO secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "secured confirm No then retry succeeds"
  local menus passwords confirms
  menus="$(count_whiptail_matches 'Select the facility Wi-Fi network')"
  passwords="$(count_whiptail_matches 'Password for FacilityWiFi')"
  confirms="$(count_whiptail_matches 'Connect with these settings')"
  assert_eq "${menus}" "1" "secured confirm No stays off the network list"
  if (( passwords >= 2 )); then
    pass "secured confirm No returns to the password"
  else
    fail "expected password prompt after secured confirm No, got ${passwords}"
  fi
  if (( confirms >= 2 )); then
    pass "secured confirm is shown again after the new password"
  else
    fail "expected a second secured confirm, got ${confirms}"
  fi
  cleanup_sandbox
}

test_esc_secured_confirm() {
  new_sandbox
  queue DEFAULT 1 secret ESC secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "secured confirm Esc then retry succeeds"
  local passwords
  passwords="$(count_whiptail_matches 'Password for FacilityWiFi')"
  if (( passwords >= 2 )); then
    pass "secured confirm Esc returns to the password"
  else
    fail "expected password prompt after secured confirm Esc, got ${passwords}"
  fi
  cleanup_sandbox
}

test_line_back_from_network() {
  new_sandbox
  printf '\nB\n\n1\nsecret\n\n\n\n\n' | {
    MMEK_SETUP_FORCE_WHIPTAIL=0 timeout 15 bash "${SCRIPT}" --accepted >"${SANDBOX}/stdout" 2>"${SANDBOX}/stderr"
    echo $? > "${SANDBOX}/rc"
  }
  assert_eq "$(cat "${SANDBOX}/rc")" "0" "line-prompt Back from network succeeds"
  local countries menus
  countries="$(grep -c 'WLAN country code' "${SANDBOX}/stderr" 2>/dev/null || true)"
  menus="$(grep -c 'Available Wi-Fi networks' "${SANDBOX}/stdout" 2>/dev/null || true)"
  if (( countries >= 2 )); then
    pass "line-prompt Back from network shows the country prompt again"
  else
    fail "expected country prompt after line-prompt Back, got ${countries}"
  fi
  if (( menus >= 2 )); then
    pass "line-prompt Back from network shows the network list again"
  else
    fail "expected network list after line-prompt Back, got ${menus}"
  fi
  cleanup_sandbox
}

test_line_decline_open_confirm() {
  new_sandbox
  printf 'TindallMedia:82:--\n' > "${MMEK_FAKE_STATE}/scan.txt"
  export MMEK_FAKE_OPEN_SSID=TindallMedia
  printf '\n1\nn\n1\ny\n\n\n\n' | {
    MMEK_SETUP_FORCE_WHIPTAIL=0 timeout 15 bash "${SCRIPT}" --accepted >"${SANDBOX}/stdout" 2>"${SANDBOX}/stderr"
    echo $? > "${SANDBOX}/rc"
  }
  unset MMEK_FAKE_OPEN_SSID
  assert_eq "$(cat "${SANDBOX}/rc")" "0" "line-prompt open confirm n then retry succeeds"
  local menus
  menus="$(grep -c 'Available Wi-Fi networks' "${SANDBOX}/stdout" 2>/dev/null || true)"
  if (( menus >= 2 )); then
    pass "line-prompt open confirm n returns to the network list"
  else
    fail "line-prompt open confirm n stayed on the summary, menus=${menus}"
    echo "line-prompt stdout:" >&2
    cat "${SANDBOX}/stdout" >&2 || true
  fi
  cleanup_sandbox
}

test_wrong_password_retry() {
  new_sandbox
  queue DEFAULT 1 wrong YES secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "wrong password retry succeeds"
  assert_contains "$(cat "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)" "Could not join" "wrong password shows retry message"
  assert_eq "$(cat "${MMEK_FAKE_STATE}/last-password")" "secret" "retry uses the new password"
  cleanup_sandbox
}

test_decline_confirm() {
  test_decline_secured_confirm
}

test_join_without_route() {
  new_sandbox
  export MMEK_FAKE_NO_ROUTE=1
  queue DEFAULT 1 secret YES secret YES
  run_setup whiptail
  unset MMEK_FAKE_NO_ROUTE
  assert_eq "${SETUP_RC}" "0" "missing default route retries then succeeds"
  assert_contains "$(cat "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)" "no default route" "missing route shows error"
  cleanup_sandbox
}

test_skip_setup() {
  new_sandbox
  set +e
  printf 'n\n\n' | MMEK_SETUP_FORCE_WHIPTAIL=0 bash "${SCRIPT}" >"${SANDBOX}/stdout" 2>"${SANDBOX}/stderr"
  local rc=$?
  set -e
  assert_eq "${rc}" "0" "skip setup exits 0"
  assert_contains "$(cat "${SANDBOX}/stdout")" "Setup skipped" "skip setup is reported"
  cleanup_sandbox
}

test_skip_setup_whiptail() {
  new_sandbox
  queue NO
  set +e
  MMEK_SETUP_FORCE_WHIPTAIL=1 timeout 15 bash "${SCRIPT}" >"${SANDBOX}/stdout" 2>"${SANDBOX}/stderr"
  local rc=$?
  set -e
  assert_eq "${rc}" "0" "whiptail skip setup exits 0"
  local log
  log="$(cat "${MMEK_FAKE_STATE}/whiptail.log" 2>/dev/null || true)"
  assert_contains "${log}" "Would you like to begin the automatic setup?" "begin setup uses a yes/no dialog"
  assert_contains "${log}" "Setup skipped" "whiptail skip setup shows a dialog"
  cleanup_sandbox
}

test_already_running_decline() {
  new_sandbox
  mkdir -p "${MMEK_RUN_DIR}/setup-instances"
  sleep 30 &
  local holder=$!
  printf '%s\n' "${holder}" > "${MMEK_RUN_DIR}/setup-instances/${holder}"
  set +e
  printf 'n\n\n' | MMEK_SETUP_FORCE_WHIPTAIL=0 bash "${SCRIPT}" --accepted >"${SANDBOX}/stdout" 2>"${SANDBOX}/stderr"
  local rc=$?
  set -e
  kill "${holder}" 2>/dev/null || true
  wait "${holder}" 2>/dev/null || true
  assert_eq "${rc}" "0" "decline second setup exits 0"
  assert_contains "$(cat "${SANDBOX}/stdout")" "Leaving the other setup session running." "second setup can leave the first running"
  cleanup_sandbox
}

test_noninteractive_no_console() {
  new_sandbox
  # Production still refuses a noninteractive launch. Test mode is allowed to
  # continue without a TTY so GitHub Actions can drive the mocked happy paths.
  unset MMEK_SETUP_TEST
  set +e
  # Drop the controlling terminal so /dev/tty is unavailable, matching a
  # noninteractive launch. timeout keeps a live console from hanging the suite.
  if command -v setsid >/dev/null 2>&1; then
    timeout 5 setsid bash "${SCRIPT}" --accepted </dev/null >"${SANDBOX}/stdout" 2>"${SANDBOX}/stderr"
  else
    timeout 5 bash "${SCRIPT}" --accepted </dev/null >"${SANDBOX}/stdout" 2>"${SANDBOX}/stderr"
  fi
  local rc=$?
  set -e
  if [[ "${rc}" -eq 124 ]]; then
    fail "noninteractive invocation hung"
  else
    assert_eq "${rc}" "1" "noninteractive invocation exits 1"
    assert_contains "$(cat "${SANDBOX}/stderr")" "interactive console" "noninteractive invocation explains the console requirement"
  fi
  cleanup_sandbox
}

test_accepted_requires_root() {
  new_sandbox
  # Drop the fake id so the real uid is visible.
  PATH="${FAKES}:${PATH}"
  local filtered=""
  local dir
  IFS=':' read -r -a dirs <<< "${PATH}"
  for dir in "${dirs[@]}"; do
    if [[ "${dir}" == "${FAKES}" ]]; then
      continue
    fi
    filtered="${filtered:+${filtered}:}${dir}"
  done
  # Keep other fakes except id.
  local tmpfakes="${SANDBOX}/fakes-noid"
  mkdir -p "${tmpfakes}"
  local cmd
  for cmd in "${FAKES}/"*; do
    [[ "$(basename "${cmd}")" == "id" ]] && continue
    cp "${cmd}" "${tmpfakes}/"
  done
  chmod +x "${tmpfakes}/"*
  set +e
  PATH="${tmpfakes}:${filtered}" MMEK_SETUP_FORCE_WHIPTAIL=0 bash "${SCRIPT}" --accepted >"${SANDBOX}/stdout" 2>"${SANDBOX}/stderr"
  local rc=$?
  set -e
  if [[ "$(command id -u)" -eq 0 ]]; then
    pass "--accepted root check skipped: tests are running as root"
  else
    assert_eq "${rc}" "1" "--accepted without root exits 1"
    assert_contains "$(cat "${SANDBOX}/stderr")" "--accepted requires root" "--accepted without root is rejected"
  fi
  cleanup_sandbox
}

test_bash_syntax() {
  if bash -n "${SCRIPT}"; then
    pass "mmek-wifi-setup.sh parses"
  else
    fail "mmek-wifi-setup.sh has a syntax error"
  fi
}

last_menu_geometry() {
  local log="$1"
  grep '^menu-geometry ' "${log}" | tail -n 1
}

geometry_field() {
  local line="$1" key="$2"
  printf '%s\n' "${line}" | sed -n "s/.*${key}=\\([0-9][0-9]*\\).*/\\1/p"
}

test_menu_geometry_helpers() {
  new_sandbox
  export MMEK_TERM_ROWS=33
  export MMEK_TERM_COLS=120
  # shellcheck disable=SC1090
  source "${SCRIPT}"
  refresh_term_size
  local prompt=$'Select the facility Wi-Fi network\n\nEnter = OK. Tab or arrows move. Esc goes back.'
  local short_list long_list short_height long_height max_dialog
  short_list="$(menu_rows 4 "${prompt}")"
  short_height="$(menu_dialog_height 4 "${prompt}")"
  long_list="$(menu_rows 30 "${prompt}")"
  long_height="$(menu_dialog_height 30 "${prompt}")"
  max_dialog="$(screen_dialog_max)"
  assert_eq "${short_list}" "4" "short scan list height matches item count"
  if (( short_height <= max_dialog && short_height < 33 )); then
    pass "short scan dialog fits a 33-row console"
  else
    fail "short scan dialog height ${short_height} exceeds console"
  fi
  if (( long_list < 30 && long_list + 10 <= long_height && long_height <= max_dialog )); then
    pass "long scan keeps a fitted scrolling viewport"
  else
    fail "long scan geometry list=${long_list} height=${long_height} max=${max_dialog}"
  fi
  cleanup_sandbox
}

test_menu_fits_large_font_console() {
  new_sandbox
  export MMEK_TERM_ROWS=33
  export MMEK_TERM_COLS=120
  local i
  : > "${MMEK_FAKE_STATE}/scan.txt"
  for i in $(seq 1 12); do
    printf 'Net%02d:8%s:WPA2\n' "${i}" "${i}" >> "${MMEK_FAKE_STATE}/scan.txt"
  done
  queue DEFAULT 1 secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "long scan happy path exits 0"
  local log geom height width list
  log="${MMEK_FAKE_STATE}/whiptail.log"
  geom="$(last_menu_geometry "${log}")"
  height="$(geometry_field "${geom}" height)"
  width="$(geometry_field "${geom}" width)"
  list="$(geometry_field "${geom}" list)"
  if [[ -n "${height}" && -n "${list}" ]] && (( list + 10 <= height && height <= 31 && width <= 118 )); then
    pass "33-row console menu list fits inside the dialog"
  else
    fail "33-row menu geometry '${geom}'"
  fi
  assert_contains "$(cat "${log}")" "Net01" "long scan still offers the first SSID"
  assert_contains "$(cat "${log}")" "Net12" "long scan still offers the last SSID"
  if (( list < 15 )); then
    pass "long scan viewport is smaller than the item count"
    assert_contains "$(cat "${log}")" "Up/Down shows more networks." "overflowing scan shows scroll hint"
  else
    pass "12-network scan fits a 33-row viewport without scrolling"
  fi
  cleanup_sandbox
}

test_short_scan_list_matches_items() {
  new_sandbox
  export MMEK_TERM_ROWS=33
  export MMEK_TERM_COLS=120
  queue DEFAULT 1 secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "short scan happy path exits 0"
  local geom list
  geom="$(last_menu_geometry "${MMEK_FAKE_STATE}/whiptail.log")"
  list="$(geometry_field "${geom}" list)"
  # Hidden + one SSID + Rescan + Exit setup
  assert_eq "${list}" "4" "short scan does not pad the list past the item count"
  cleanup_sandbox
}

test_overflow_scan_scrolls() {
  new_sandbox
  export MMEK_TERM_ROWS=24
  export MMEK_TERM_COLS=80
  local i
  : > "${MMEK_FAKE_STATE}/scan.txt"
  for i in $(seq 1 20); do
    printf 'Lab%02d:70:WPA2\n' "${i}" >> "${MMEK_FAKE_STATE}/scan.txt"
  done
  queue DEFAULT 1 secret YES
  run_setup whiptail
  assert_eq "${SETUP_RC}" "0" "overflow scan happy path exits 0"
  local log geom height list
  log="${MMEK_FAKE_STATE}/whiptail.log"
  geom="$(last_menu_geometry "${log}")"
  height="$(geometry_field "${geom}" height)"
  list="$(geometry_field "${geom}" list)"
  if [[ -n "${height}" && -n "${list}" ]] && (( list < 23 && list + 10 <= height && height <= 22 )); then
    pass "overflow scan uses a scrolling list that fits the dialog"
  else
    fail "overflow menu geometry '${geom}'"
  fi
  assert_contains "$(cat "${log}")" "Lab01" "overflow scan still offers the first SSID"
  assert_contains "$(cat "${log}")" "Lab20" "overflow scan still offers the last SSID"
  assert_contains "$(cat "${log}")" "Up/Down shows more networks." "overflow scan shows scroll hint"
  cleanup_sandbox
}

test_bash_syntax
test_menu_geometry_helpers
test_menu_fits_large_font_console
test_short_scan_list_matches_items
test_overflow_scan_scrolls
test_captured_default_country
test_captured_password
test_happy_whiptail_default_country
test_happy_line_default_country
test_lowercase_country
test_question_mark_examples
test_open_network
test_hidden_ssid
test_rescan_shows_scanning
test_show_password
test_wifi_already_connected
test_invalid_countries_retry
test_cancel_country
test_empty_scan_menu_and_exit
test_back_from_network
test_back_from_network_esc
test_cancel_hidden_ssid
test_cancel_password
test_password_esc_keys
test_wrong_password_retry
test_decline_confirm
test_decline_open_confirm
test_esc_open_confirm
test_esc_secured_confirm
test_line_back_from_network
test_line_decline_open_confirm
test_join_without_route
test_skip_setup
test_skip_setup_whiptail
test_already_running_decline
test_noninteractive_no_console
test_accepted_requires_root

echo
echo "${PASS} passed, ${FAIL} failed"
if (( FAIL > 0 )); then
  exit 1
fi
