#!/bin/bash -e
# Install MMEK kiosk scripts and units into the image rootfs.
# Files live under stage-kiosk/files (must be inside the Docker-mounted stage).
set -euo pipefail

STAGE_DIR="$(cd "$(dirname "$0")/.." && pwd)"
FILES_DIR="${STAGE_DIR}/files"
VERSION_FILE="${STAGE_DIR}/VERSION"

install -d "${ROOTFS_DIR}/etc/mmek"
install -d "${ROOTFS_DIR}/usr/local/sbin"
install -d "${ROOTFS_DIR}/etc/systemd/system"
install -d "${ROOTFS_DIR}/etc/systemd/system.conf.d"
install -d "${ROOTFS_DIR}/boot/firmware"
install -d "${ROOTFS_DIR}/etc/X11"
install -d "${ROOTFS_DIR}/etc/X11/xorg.conf.d"
install -d "${ROOTFS_DIR}/etc/profile.d"
install -d -m 0750 "${ROOTFS_DIR}/var/log/mmek"

install -m 0755 "${FILES_DIR}/first-boot-kiosk.sh" "${ROOTFS_DIR}/usr/local/sbin/first-boot-kiosk.sh"
install -m 0755 "${FILES_DIR}/mmek-wifi-setup.sh" "${ROOTFS_DIR}/usr/local/sbin/mmek-wifi-setup"
install -m 0755 "${FILES_DIR}/mmek-kiosk-console-status.sh" "${ROOTFS_DIR}/usr/local/sbin/mmek-kiosk-console-status"
install -m 0755 "${FILES_DIR}/mmek-arexibo-start" "${ROOTFS_DIR}/usr/local/sbin/mmek-arexibo-start"
install -m 0755 "${FILES_DIR}/mmek-select-kms-card.sh" "${ROOTFS_DIR}/usr/local/sbin/mmek-select-kms-card.sh"
install -m 0755 "${FILES_DIR}/mmek-admin-alert.sh" "${ROOTFS_DIR}/usr/local/sbin/mmek-admin-alert"
install -m 0755 "${FILES_DIR}/mmek-post-update-health.sh" "${ROOTFS_DIR}/usr/local/sbin/mmek-post-update-health"
install -m 0755 "${FILES_DIR}/mmek-hdmi-status.sh" "${ROOTFS_DIR}/usr/local/sbin/mmek-hdmi-status"
install -m 0755 "${FILES_DIR}/mmek-layout-watchdog.sh" "${ROOTFS_DIR}/usr/local/sbin/mmek-layout-watchdog"
install -m 0755 "${FILES_DIR}/mmek-quiet-console.sh" "${ROOTFS_DIR}/usr/local/sbin/mmek-quiet-console"
install -m 0755 "${FILES_DIR}/mmek-console-artifacts.sh" "${ROOTFS_DIR}/usr/local/sbin/mmek-console-artifacts"
install -m 0644 "${FILES_DIR}/first-boot-kiosk.service" "${ROOTFS_DIR}/etc/systemd/system/first-boot-kiosk.service"
install -m 0644 "${FILES_DIR}/mmek-quiet-console.service" "${ROOTFS_DIR}/etc/systemd/system/mmek-quiet-console.service"
install -m 0644 "${FILES_DIR}/mmek-quiet-console.conf" "${ROOTFS_DIR}/etc/systemd/system.conf.d/10-mmek-quiet-console.conf"
install -m 0644 "${FILES_DIR}/mmek-hdmi-status.service" "${ROOTFS_DIR}/etc/systemd/system/mmek-hdmi-status.service"
install -m 0644 "${FILES_DIR}/mmek-kiosk-display.service" "${ROOTFS_DIR}/etc/systemd/system/mmek-kiosk-display.service"
install -m 0644 "${FILES_DIR}/arexibo.service" "${ROOTFS_DIR}/etc/systemd/system/arexibo.service"
install -m 0644 "${FILES_DIR}/mmek-post-update-health.service" "${ROOTFS_DIR}/etc/systemd/system/mmek-post-update-health.service"
install -m 0644 "${FILES_DIR}/mmek-layout-watchdog.service" "${ROOTFS_DIR}/etc/systemd/system/mmek-layout-watchdog.service"
install -m 0644 "${FILES_DIR}/mmek-admin-alert@.service" "${ROOTFS_DIR}/etc/systemd/system/mmek-admin-alert@.service"
install -m 0644 "${FILES_DIR}/kiosk.conf.example" "${ROOTFS_DIR}/etc/mmek/kiosk.conf.example"
install -m 0644 "${FILES_DIR}/Xwrapper.config" "${ROOTFS_DIR}/etc/X11/Xwrapper.config"
install -m 0644 "${FILES_DIR}/99-mmek-fbdev-ignore.conf" "${ROOTFS_DIR}/etc/X11/xorg.conf.d/99-mmek-fbdev-ignore.conf"
install -m 0755 "${FILES_DIR}/xinitrc" "${ROOTFS_DIR}/etc/mmek/xinitrc"
install -m 0644 "${FILES_DIR}/mmek-kiosk.issue" "${ROOTFS_DIR}/etc/issue"
install -m 0644 "${FILES_DIR}/mmek-kiosk-setup.sh" "${ROOTFS_DIR}/etc/profile.d/mmek-kiosk-setup.sh"

if [[ -f "${VERSION_FILE}" ]]; then
  install -m 0644 "${VERSION_FILE}" "${ROOTFS_DIR}/etc/mmek/image-recipe-version"
fi
