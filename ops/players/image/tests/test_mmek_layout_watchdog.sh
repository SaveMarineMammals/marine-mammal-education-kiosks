#!/bin/bash
# Mocked tests for the kiosk layout-load watchdog.
# Run from the repo root:
#   bash ops/players/image/tests/test_mmek_layout_watchdog.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
SCRIPT="${ROOT}/ops/players/image/stage-kiosk/files/mmek-layout-watchdog.sh"
PASS=0
FAIL=0

chmod +x "${SCRIPT}" 2>/dev/null || true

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

WORKDIR="$(mktemp -d)"
trap 'rm -rf "${WORKDIR}"' EXIT

run_watchdog() {
  local journal="$1"
  shift
  local restarts="${WORKDIR}/restarts"
  : > "${restarts}"
  MMEK_LAYOUT_LOAD_TIMEOUT_S="${MMEK_LAYOUT_LOAD_TIMEOUT_S:-1}" \
  MMEK_LAYOUT_WATCHDOG_COOLDOWN_S="${MMEK_LAYOUT_WATCHDOG_COOLDOWN_S:-0}" \
  MMEK_LAYOUT_WATCHDOG_MAX_RESTARTS="${MMEK_LAYOUT_WATCHDOG_MAX_RESTARTS:-4}" \
  MMEK_LAYOUT_WATCHDOG_STATE="${WORKDIR}/state" \
  MMEK_LAYOUT_WATCHDOG_RESTART_CMD="printf 'restart\n' >> '${restarts}'" \
    bash "${SCRIPT}" --simulate < "${journal}" >/dev/null
  if [[ -f "${restarts}" ]]; then
    wc -l < "${restarts}" | tr -d '[:space:]'
  else
    echo 0
  fi
}

journal() {
  local path="${WORKDIR}/journal.txt"
  printf '%s\n' "$@" > "${path}"
  echo "${path}"
}

# Healthy exhibit load must not restart the player.
out="$(run_watchdog "$(journal \
  'INFO : [arexibo::qt] layout 97 initialized' \
  'DEBUG: [arexibo::qt] page finished loading (http://localhost:9696/97.xlf.html)')")"
assert_eq "${out}" "0" "healthy layout load does not restart"

# Splash then default layout, both finishing, must stay up.
out="$(run_watchdog "$(journal \
  'INFO : [arexibo::qt] layout 0 initialized' \
  'DEBUG: [arexibo::qt] page finished loading (http://localhost:9696/0.xlf.html)' \
  'INFO : [arexibo::qt] layout 1 initialized' \
  'DEBUG: [arexibo::qt] page finished loading (http://localhost:9696/1.xlf.html)')")"
assert_eq "${out}" "0" "splash and default layout do not restart"

# The blank-screen failure: layout initialized, load never finishes.
out="$(run_watchdog "$(journal \
  'INFO : [arexibo::qt] layout 1 initialized' \
  'DEBUG: [arexibo::qt] page finished loading (http://localhost:9696/1.xlf.html)' \
  'INFO : [arexibo::qt] layout 97 initialized')")"
assert_eq "${out}" "1" "stalled layout 97 load restarts the player"

# Overlay init must not look like a main-layout stall.
out="$(run_watchdog "$(journal \
  'INFO : [arexibo::qt] layout 97 initialized' \
  'DEBUG: [arexibo::qt] page finished loading (http://localhost:9696/97.xlf.html)' \
  'INFO : [arexibo::qt] overlay layout 12 initialized')")"
assert_eq "${out}" "0" "overlay layout init is ignored"

# A finish for a different layout must not clear the pending exhibit load.
out="$(run_watchdog "$(journal \
  'INFO : [arexibo::qt] layout 97 initialized' \
  'DEBUG: [arexibo::qt] page finished loading (http://localhost:9696/1.xlf.html)')")"
assert_eq "${out}" "1" "mismatched page finish does not clear the pending layout"

# Rate limit: second stall in the same window is skipped when max is 1.
rm -f "${WORKDIR}/state"
MMEK_LAYOUT_WATCHDOG_MAX_RESTARTS=1
out="$(run_watchdog "$(journal 'INFO : [arexibo::qt] layout 97 initialized')")"
assert_eq "${out}" "1" "first stalled load restarts under the rate limit"
out="$(run_watchdog "$(journal 'INFO : [arexibo::qt] layout 97 initialized')")"
assert_eq "${out}" "0" "second stalled load is rate-limited"

echo
echo "${PASS} passed, ${FAIL} failed"
if (( FAIL > 0 )); then
  exit 1
fi
