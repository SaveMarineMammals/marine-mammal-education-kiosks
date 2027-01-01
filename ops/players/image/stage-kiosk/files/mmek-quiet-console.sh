#!/bin/bash
# Keep kernel and systemd status text off the HDMI console.
# Journald still records the same events for SSH recovery.
set -euo pipefail

if [[ "${MMEK_QUIET_TEST:-0}" == 1 ]]; then
  echo "quiet-console-test"
  exit 0
fi

if [[ "$(id -u)" -ne 0 ]]; then
  echo "mmek-quiet-console requires root" >&2
  exit 1
fi

# Emergency messages only. Late kernel lines stay in dmesg/journal.
dmesg -n 1 >/dev/null 2>&1 || true

# PID 1 honors SIGRTMIN+21 as systemd.show_status=0 for this boot.
kill -RTMIN+21 1 >/dev/null 2>&1 || true

if command -v busctl >/dev/null 2>&1; then
  busctl call org.freedesktop.systemd1 /org/freedesktop/systemd1 \
    org.freedesktop.systemd1.Manager SetShowStatus b false >/dev/null 2>&1 || true
fi
