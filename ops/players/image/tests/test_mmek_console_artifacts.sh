#!/bin/bash
# Detect stray console text from saved screen dumps.
# Run from the repo root:
#   bash ops/players/image/tests/test_mmek_console_artifacts.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
SCAN="${ROOT}/ops/players/image/stage-kiosk/files/mmek-console-artifacts.sh"
QUIET="${ROOT}/ops/players/image/stage-kiosk/files/mmek-quiet-console.sh"
PASS=0
FAIL=0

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

WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/mmek-artifacts.XXXXXX")"
cleanup() { rm -rf "${WORKDIR}"; }
trap cleanup EXIT

if bash -n "${SCAN}" && bash -n "${QUIET}"; then
  pass "console artifact and quiet scripts parse"
else
  fail "console artifact or quiet script has a syntax error"
fi

CLEAN="${WORKDIR}/clean.txt"
cat > "${CLEAN}" <<'EOF'
                    MMEK kiosk setup
Wi-Fi connected.
Address: 10.1.0.90/23
wlan0 MAC: aa:bb:cc:dd:ee:ff

Reserve this MAC in DHCP after setup.
Enter = OK. Tab or arrows move. Esc goes back.
EOF

DIRTY="${WORKDIR}/dirty.txt"
cat > "${DIRTY}" <<'EOF'
                    MMEK kiosk setup
Wi-Fi connected.
Address: 10.1.0.90/23
wlan0 MAC: aa:bb:cc:dd:ee:ff

Reserve this MAC in DHCP after setup.
Enter = OK. Tab or arrows move. Esc goes back.
[  OK  ] Finished dpkg-db-backup.service - Daily dpkg database
backup service.
EOF

KERNEL="${WORKDIR}/kernel.txt"
printf '%s\n' '[    12.345678] brcmfmac: power management' > "${KERNEL}"

LOG="${WORKDIR}/artifacts.log"
SEEN="${WORKDIR}/seen.txt"

set +e
clean_out="$(MMEK_ARTIFACT_LOG="${LOG}" MMEK_ARTIFACT_SEEN="${SEEN}" bash "${SCAN}" scan --screen "${CLEAN}")"
clean_rc=$?
dirty_out="$(MMEK_ARTIFACT_LOG="${LOG}" MMEK_ARTIFACT_SEEN="${SEEN}" bash "${SCAN}" scan --log --screen "${DIRTY}")"
dirty_rc=$?
kernel_out="$(bash "${SCAN}" scan --screen "${KERNEL}")"
kernel_rc=$?
set -e

assert_eq "${clean_rc}" "0" "clean setup screen has no artifacts"
assert_eq "${clean_out}" "" "clean setup screen prints nothing"
assert_eq "${dirty_rc}" "1" "systemd status on the setup screen is detected"
assert_contains "${dirty_out}" "Finished dpkg-db-backup.service" "detector reports the backup service line"
assert_eq "${kernel_rc}" "1" "kernel printk lines are detected"
assert_contains "$(cat "${LOG}")" "Finished dpkg-db-backup.service" "detected lines are written to the artifact log"

# A second logged scan of the same line should not duplicate the log entry.
before="$(wc -l < "${LOG}" | tr -d ' ')"
set +e
MMEK_ARTIFACT_LOG="${LOG}" MMEK_ARTIFACT_SEEN="${SEEN}" bash "${SCAN}" scan --log --screen "${DIRTY}" >/dev/null
set -e
after="$(wc -l < "${LOG}" | tr -d ' ')"
assert_eq "${after}" "${before}" "repeat detections are not logged twice"

quiet_out="$(MMEK_QUIET_TEST=1 bash "${QUIET}")"
assert_eq "${quiet_out}" "quiet-console-test" "quiet console test mode does not signal PID 1"

# Recipe 1.0.14 quiet check used by check-kiosk.
quiet_for_recipe() {
  local recipe="$1" cmdline="$2" conf="$3"
  local base quiet
  base="${recipe%%-*}"
  quiet=skip
  case "${base}" in
    1.0.1[4-9]|1.0.[2-9][0-9]|1.[1-9]*|[2-9]*)
      quiet=no
      if printf '%s\n' "${cmdline}" | grep -Eq 'systemd\.show_status=(0|false|no|off)'; then
        quiet=yes
      elif printf '%s\n' "${conf}" | grep -q '^ShowStatus=no'; then
        quiet=yes
      fi
      ;;
  esac
  printf '%s' "${quiet}"
}

assert_eq "$(quiet_for_recipe '1.0.13' 'quiet' '')" "skip" "recipe 1.0.13 skips the quiet-console check"
assert_eq "$(quiet_for_recipe '1.0.14' 'console=tty1 systemd.show_status=0' '')" "yes" "recipe 1.0.14 accepts systemd.show_status=0"
assert_eq "$(quiet_for_recipe '1.0.14-b.12' '' $'[Manager]\nShowStatus=no')" "yes" "soak builds accept the ShowStatus drop-in"
assert_eq "$(quiet_for_recipe '1.0.14' 'console=tty1' '')" "no" "recipe 1.0.14 fails when status is still visible"

echo
echo "${PASS} passed, ${FAIL} failed"
if (( FAIL > 0 )); then
  exit 1
fi
