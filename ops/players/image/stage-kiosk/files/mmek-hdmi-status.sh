#!/bin/bash
# Print a compact HDMI/KMS report for kiosk display debugging.
# Usage: mmek-hdmi-status [--log-only]
set -euo pipefail

LOG_DIR="/var/log/mmek"
LOG_FILE="${LOG_DIR}/hdmi-status.log"
LOG_ONLY=0
if [[ "${1:-}" == "--log-only" ]]; then
  LOG_ONLY=1
fi

report() {
  echo "MMEK HDMI status"
  echo "time: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  if [[ -f /etc/mmek/image-recipe-version ]]; then
    echo "recipe: $(tr -d '[:space:]' < /etc/mmek/image-recipe-version)"
  else
    echo "recipe: unknown"
  fi
  echo "cmdline: $(tr -d '\n' < /proc/cmdline 2>/dev/null || true)"
  echo

  local status_path conn modes_path edid_path mode enabled bytes
  local found=0
  shopt -s nullglob
  for status_path in /sys/class/drm/card*-HDMI-A-*/status; do
    found=1
    conn="$(basename "$(dirname "${status_path}")")"
    modes_path="$(dirname "${status_path}")/modes"
    edid_path="$(dirname "${status_path}")/edid"
    enabled="$(cat "$(dirname "${status_path}")/enabled" 2>/dev/null || echo unknown)"
    mode="$(head -n 1 "$(dirname "${status_path}")/mode" 2>/dev/null || true)"
    echo "${conn}:"
    echo "  status: $(cat "${status_path}" 2>/dev/null || echo unknown)"
    echo "  enabled: ${enabled}"
    echo "  mode: ${mode:-unknown}"
    if [[ -f "${modes_path}" ]]; then
      echo "  modes: $(tr '\n' ' ' < "${modes_path}" | awk '{$1=$1; print}')"
    else
      echo "  modes: none"
    fi
    if [[ -f "${edid_path}" ]]; then
      bytes="$(wc -c < "${edid_path}" | tr -d ' ')"
      if [[ "${bytes}" -gt 0 ]]; then
        echo "  edid: present (${bytes} bytes)"
      else
        echo "  edid: empty"
      fi
    else
      echo "  edid: missing"
    fi
    echo
  done
  shopt -u nullglob
  if [[ "${found}" -eq 0 ]]; then
    echo "No DRM HDMI connectors found."
    echo
  fi

  echo "mmek-kiosk-display: $(systemctl is-active mmek-kiosk-display.service 2>/dev/null || echo unknown)"
  echo "arexibo: $(systemctl is-active arexibo.service 2>/dev/null || echo unknown)"
  echo
  echo "display journal:"
  journalctl -u mmek-kiosk-display.service -b --no-pager -n 20 2>/dev/null || echo "  (journal unavailable)"
}

install -d -m 0750 "${LOG_DIR}"
tmp="$(mktemp)"
report > "${tmp}"
cp "${tmp}" "${LOG_FILE}"
chmod 0640 "${LOG_FILE}" || true
if [[ "${LOG_ONLY}" -eq 0 ]]; then
  cat "${tmp}"
fi
rm -f "${tmp}"
