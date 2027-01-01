#!/bin/bash
# Recover a blank kiosk panel when Arexibo 0.6.5 stalls a layout load.
#
# Arexibo keeps every widget hidden until the layout page fires `load`. The
# layout background is often black, so a stalled Qt WebEngine load looks like a
# dead screen even though the player process, HDMI, and CMS assignment are fine.
# Arexibo 0.6.5 enables the hang watchdog only on native webpage widgets, not on
# the main layout view. This service watches the player journal and restarts
# arexibo.service when `layout N initialized` is not followed by
# `page finished loading (.../N.xlf.html)` within the timeout.
#
# Test mode:
#   MMEK_LAYOUT_LOAD_TIMEOUT_S=1 mmek-layout-watchdog --simulate < journal.txt
set -euo pipefail

TIMEOUT_S="${MMEK_LAYOUT_LOAD_TIMEOUT_S:-25}"
COOLDOWN_S="${MMEK_LAYOUT_WATCHDOG_COOLDOWN_S:-60}"
MAX_RESTARTS="${MMEK_LAYOUT_WATCHDOG_MAX_RESTARTS:-4}"
WINDOW_S="${MMEK_LAYOUT_WATCHDOG_WINDOW_S:-1800}"
POLL_S="${MMEK_LAYOUT_WATCHDOG_POLL_S:-1}"
UNIT="${MMEK_AREXIBO_UNIT:-arexibo.service}"
STATE_FILE="${MMEK_LAYOUT_WATCHDOG_STATE:-/run/mmek/layout-watchdog.restarts}"
RESTART_CMD="${MMEK_LAYOUT_WATCHDOG_RESTART_CMD:-}"

pending_id=""
pending_epoch=0

log() {
  echo "mmek-layout-watchdog: $*"
}

now_epoch() {
  date +%s
}

is_uint() {
  [[ "${1}" =~ ^[0-9]+$ ]]
}

if ! is_uint "${TIMEOUT_S}" || (( TIMEOUT_S < 1 )); then
  echo "mmek-layout-watchdog: MMEK_LAYOUT_LOAD_TIMEOUT_S must be a positive integer" >&2
  exit 2
fi

prune_restarts() {
  local now cutoff line
  now="$(now_epoch)"
  cutoff=$((now - WINDOW_S))
  if [[ ! -f "${STATE_FILE}" ]]; then
    return 0
  fi
  local kept=()
  while IFS= read -r line || [[ -n "${line}" ]]; do
    if is_uint "${line}" && (( line >= cutoff )); then
      kept+=("${line}")
    fi
  done < "${STATE_FILE}"
  if ((${#kept[@]} == 0)); then
    rm -f "${STATE_FILE}"
    return 0
  fi
  printf '%s\n' "${kept[@]}" > "${STATE_FILE}"
}

restart_count() {
  prune_restarts
  if [[ ! -f "${STATE_FILE}" ]]; then
    echo 0
    return 0
  fi
  local n=0 line
  while IFS= read -r line || [[ -n "${line}" ]]; do
    if is_uint "${line}"; then
      n=$((n + 1))
    fi
  done < "${STATE_FILE}"
  echo "${n}"
}

last_restart_epoch() {
  prune_restarts
  if [[ ! -f "${STATE_FILE}" ]]; then
    echo 0
    return 0
  fi
  local line last=0
  while IFS= read -r line || [[ -n "${line}" ]]; do
    if is_uint "${line}"; then
      last="${line}"
    fi
  done < "${STATE_FILE}"
  echo "${last}"
}

record_restart() {
  local dir
  dir="$(dirname "${STATE_FILE}")"
  mkdir -p "${dir}"
  now_epoch >> "${STATE_FILE}"
}

can_restart() {
  local now count last
  now="$(now_epoch)"
  last="$(last_restart_epoch)"
  if (( last > 0 && now - last < COOLDOWN_S )); then
    log "skip restart; last recovery was $((now - last))s ago"
    return 1
  fi
  count="$(restart_count)"
  if (( count >= MAX_RESTARTS )); then
    log "skip restart; already recovered ${count} time(s) in ${WINDOW_S}s"
    return 1
  fi
  return 0
}

do_restart() {
  local reason="$1"
  if ! can_restart; then
    # Keep watching this load, but wait another timeout before trying again.
    pending_epoch="$(now_epoch)"
    return 0
  fi
  pending_id=""
  pending_epoch=0
  log "restarting ${UNIT}: ${reason}"
  record_restart
  if [[ -n "${RESTART_CMD}" ]]; then
    # Test hook: operators never set this on a kiosk.
    bash -c "${RESTART_CMD}"
  else
    systemctl restart "${UNIT}"
  fi
}

handle_line() {
  local line="$1"
  # Overlay loads use the same page-finished log; ignore their init lines.
  if [[ "${line}" == *"overlay layout "* ]]; then
    return 0
  fi
  if [[ "${line}" =~ layout\ ([0-9]+)\ initialized ]]; then
    pending_id="${BASH_REMATCH[1]}"
    pending_epoch="$(now_epoch)"
    return 0
  fi
  if [[ "${line}" =~ page\ finished\ loading\ \(.*\/([0-9]+)\.xlf\.html\) ]]; then
    if [[ -z "${pending_id}" || "${pending_id}" == "${BASH_REMATCH[1]}" ]]; then
      pending_id=""
      pending_epoch=0
    fi
  fi
}

check_timeout() {
  local now elapsed
  [[ -n "${pending_id}" ]] || return 0
  now="$(now_epoch)"
  elapsed=$((now - pending_epoch))
  if (( elapsed >= TIMEOUT_S )); then
    do_restart "layout ${pending_id} initialized ${elapsed}s ago with no page finished loading"
  fi
}

scan_boot_journal() {
  local line
  pending_id=""
  pending_epoch=0
  while IFS= read -r line || [[ -n "${line}" ]]; do
    handle_line "${line}"
  done < <(journalctl -u "${UNIT}" -b --no-pager -o cat 2>/dev/null || true)
  if [[ -n "${pending_id}" ]]; then
    log "boot scan: layout ${pending_id} has not finished loading"
  fi
}

follow_journal() {
  local line status
  scan_boot_journal
  while true; do
    status=0
    IFS= read -r -t "${POLL_S}" line || status=$?
    if (( status == 0 )); then
      handle_line "${line}"
    elif (( status > 128 )); then
      : # poll timeout
    else
      log "journal stream ended; exiting so systemd can restart the watchdog"
      return 1
    fi
    check_timeout
  done
}

simulate() {
  local line
  pending_id=""
  pending_epoch=0
  while IFS= read -r line || [[ -n "${line}" ]]; do
    handle_line "${line}"
  done
  if [[ -n "${pending_id}" ]]; then
    log "simulate: layout ${pending_id} still pending; waiting ${TIMEOUT_S}s"
    sleep "${TIMEOUT_S}"
    check_timeout
  fi
}

case "${1:-}" in
  --simulate)
    simulate
    ;;
  --help | -h)
    echo "Usage: mmek-layout-watchdog [--simulate]"
    ;;
  "")
    follow_journal < <(journalctl -u "${UNIT}" -n 0 -o cat -f)
    ;;
  *)
    echo "Unknown option '$1'. See --help." >&2
    exit 2
    ;;
esac
