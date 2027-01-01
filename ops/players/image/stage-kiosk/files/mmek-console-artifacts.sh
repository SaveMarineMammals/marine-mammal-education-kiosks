#!/bin/bash
# Detect systemd, kernel, and package-manager text that does not belong on the
# kiosk setup screen. Reads a saved console dump or the live virtual console.
set -euo pipefail

SCREEN_FILE="${MMEK_CONSOLE_SCREEN:-}"
LOG_FILE="${MMEK_ARTIFACT_LOG:-/var/log/mmek/console-artifacts.log}"
SEEN_FILE="${MMEK_ARTIFACT_SEEN:-/run/mmek/console-artifacts.seen}"
COLS="${MMEK_TERM_COLS:-}"
MODE="scan"
LOG_HITS=0
STOP_PID=""

usage() {
  echo "Usage: mmek-console-artifacts [scan|watch] [--log] [--screen <file>] [--cols <n>] [--pid <pid>]" >&2
}

artifact_line() {
  local line="$1"
  [[ "${line}" =~ \[[[:space:]]*(OK|FAILED|DEPEND)[[:space:]]*\] ]] && return 0
  [[ "${line}" =~ (Starting|Started|Stopping|Stopped|Finished|Failed)[[:space:]].+\.(service|timer|socket|target|mount) ]] && return 0
  [[ "${line}" =~ \[[[:space:]]*[0-9]+\.[0-9]+\] ]] && return 0
  [[ "${line}" =~ (^|[[:space:]])(dpkg|apt-get|apt)([:[:space:]]|$) ]] && return 0
  return 1
}

console_cols() {
  local size=""
  if [[ -n "${COLS}" ]]; then
    printf '%s' "${COLS}"
    return 0
  fi
  if [[ -c /dev/tty ]]; then
    size="$(stty size </dev/tty 2>/dev/null || true)"
  fi
  if [[ "${size}" =~ ^[0-9]+[[:space:]]+([0-9]+)$ ]]; then
    printf '%s' "${BASH_REMATCH[1]}"
    return 0
  fi
  printf '80'
}

read_screen() {
  local cols raw ttyn vcs
  if [[ -n "${SCREEN_FILE}" ]]; then
    if [[ ! -f "${SCREEN_FILE}" ]]; then
      echo "mmek-console-artifacts: missing screen dump ${SCREEN_FILE}" >&2
      return 2
    fi
    cat "${SCREEN_FILE}"
    return 0
  fi
  ttyn="$(fgconsole 2>/dev/null || true)"
  if [[ ! "${ttyn}" =~ ^[0-9]+$ ]]; then
    ttyn=1
  fi
  vcs="/dev/vcs${ttyn}"
  if [[ ! -r "${vcs}" ]]; then
    vcs="/dev/vcs1"
  fi
  if [[ ! -r "${vcs}" ]]; then
    echo "mmek-console-artifacts: cannot read ${vcs}" >&2
    return 2
  fi
  cols="$(console_cols)"
  raw="$(dd if="${vcs}" bs=1 status=none 2>/dev/null || true)"
  if [[ -z "${raw}" ]]; then
    return 0
  fi
  printf '%s' "${raw}" | fold -w "${cols}"
}

remember_hit() {
  local line="$1"
  install -d -m 0755 "$(dirname "${SEEN_FILE}")" 2>/dev/null || true
  if [[ -f "${SEEN_FILE}" ]] && grep -Fqx -- "${line}" "${SEEN_FILE}" 2>/dev/null; then
    return 1
  fi
  printf '%s\n' "${line}" >> "${SEEN_FILE}" 2>/dev/null || true
  return 0
}

log_hit() {
  local line="$1"
  remember_hit "${line}" || return 0
  install -d -m 0750 "$(dirname "${LOG_FILE}")" 2>/dev/null || true
  printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${line}" >> "${LOG_FILE}" 2>/dev/null || true
}

scan_screen() {
  local line hits=0 screen=""
  screen="$(read_screen)" || return $?
  while IFS= read -r line || [[ -n "${line}" ]]; do
    line="${line%"${line##*[![:space:]]}"}"
    [[ -n "${line}" ]] || continue
    if artifact_line "${line}"; then
      hits=$((hits + 1))
      if [[ "${MODE}" == "scan" ]]; then
        printf '%s\n' "${line}"
      fi
      if [[ "${LOG_HITS}" -eq 1 ]]; then
        log_hit "${line}"
      fi
    fi
  done <<< "${screen}"
  if (( hits > 0 )); then
    return 1
  fi
  return 0
}

watch_screen() {
  while true; do
    if [[ -n "${STOP_PID}" ]] && ! kill -0 "${STOP_PID}" 2>/dev/null; then
      return 0
    fi
    scan_screen >/dev/null || true
    sleep 1
  done
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    scan|watch) MODE="$1" ;;
    --log) LOG_HITS=1 ;;
    --screen)
      [[ $# -ge 2 ]] || { usage; exit 2; }
      SCREEN_FILE="$2"
      shift
      ;;
    --cols)
      [[ $# -ge 2 ]] || { usage; exit 2; }
      COLS="$2"
      shift
      ;;
    --pid)
      [[ $# -ge 2 ]] || { usage; exit 2; }
      STOP_PID="$2"
      shift
      ;;
    -h|--help) usage; exit 0 ;;
    *) usage; exit 2 ;;
  esac
  shift
done

case "${MODE}" in
  scan) scan_screen ;;
  watch)
    LOG_HITS=1
    watch_screen
    ;;
  *) usage; exit 2 ;;
esac
