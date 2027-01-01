#!/bin/bash -e
# Create kiosk user, X session, HDMI preference, enable first-boot unit.
set -euo pipefail

if ! id -u kiosk >/dev/null 2>&1; then
  useradd --create-home --shell /bin/bash --groups video,render,input,audio,tty kiosk
else
  usermod -aG video,render,input,audio,tty kiosk || true
fi

install -d -m 0755 /home/kiosk /home/kiosk/.cache
if [[ -f /etc/mmek/xinitrc ]]; then
  install -m 0755 /etc/mmek/xinitrc /home/kiosk/.xinitrc
else
  install -m 0755 /dev/stdin /home/kiosk/.xinitrc <<'EOF'
#!/bin/sh
exec openbox-session
EOF
fi
chown -R kiosk:kiosk /home/kiosk

install -d -m 0755 /var/lib/arexibo /var/lib/mmek
install -d -m 0750 /var/log/mmek
chown -R kiosk:kiosk /var/lib/arexibo

# Prefer 1920x1080 for Glance & Match (panel may be native 4K / ultrawide).
# Firmware hdmi_* still helps the pre-KMS console. Pi 5 KMS ignores those
# after the kernel takes over, so lock 1080p60 on the kernel cmdline too.
BOOT_CFG=""
BOOT_CMDLINE=""
for candidate in /boot/firmware/config.txt /boot/config.txt; do
  if [[ -f "${candidate}" ]]; then
    BOOT_CFG="${candidate}"
    break
  fi
done
for candidate in /boot/firmware/cmdline.txt /boot/cmdline.txt; do
  if [[ -f "${candidate}" ]]; then
    BOOT_CMDLINE="${candidate}"
    break
  fi
done
if [[ -n "${BOOT_CFG}" ]]; then
  if ! grep -q 'hdmi_group=1' "${BOOT_CFG}"; then
    cat >> "${BOOT_CFG}" <<'EOF'

# MMEK kiosk: firmware 1080p60 for the early console (KMS uses cmdline video=)
hdmi_group=1
hdmi_mode=16
hdmi_force_hotplug=1
EOF
  fi
fi
if [[ -n "${BOOT_CMDLINE}" ]]; then
  cmdline="$(tr -d '\r' < "${BOOT_CMDLINE}" | tr '\n' ' ')"
  # Keep cmdline.txt as a single line.
  for token in \
    'video=HDMI-A-1:1920x1080@60D' \
    'video=HDMI-A-2:1920x1080@60D' \
    'consoleblank=0' \
    'cloud-init=disabled' \
    'quiet' \
    'loglevel=3' \
    'systemd.show_status=0'; do
    if [[ " ${cmdline} " != *" ${token} "* ]]; then
      cmdline="${token} ${cmdline}"
    fi
  done
  # Collapse repeated spaces and force a single trailing newline.
  cmdline="$(printf '%s' "${cmdline}" | awk '{$1=$1; print}')"
  printf '%s\n' "${cmdline}" > "${BOOT_CMDLINE}"
fi

# Disable console blanking
if [[ -f /etc/kbd/config ]]; then
  sed -i 's/^BLANK_TIME=.*/BLANK_TIME=0/' /etc/kbd/config || true
fi
# Trixie still ships cloud-init. This image first-boots from kiosk.conf, and
# leftover cloud-init prints kmsg lines over the tty1 login prompt.
install -d -m 0755 /etc/cloud
touch /etc/cloud/cloud-init.disabled
chmod 0644 /etc/cloud/cloud-init.disabled

mkdir -p /etc/systemd/system/getty@tty1.service.d
# Keep tty1 available for recovery; graphical session uses vt7 via xinit.
# Quiet late kernel and systemd status so they stay in the journal, not on the
# login line or the first-boot setup dialogs.
cat >/etc/systemd/system/getty@tty1.service.d/mmek-quiet-console.conf <<'EOF'
[Service]
ExecStartPre=-/usr/local/sbin/mmek-quiet-console
EOF
chmod 0644 /etc/systemd/system/getty@tty1.service.d/mmek-quiet-console.conf

systemctl enable mmek-quiet-console.service
systemctl enable first-boot-kiosk.service
systemctl enable mmek-hdmi-status.service
# Display + arexibo are enabled by first-boot after kiosk.conf is present.
systemctl disable arexibo.service mmek-kiosk-display.service mmek-layout-watchdog.service 2>/dev/null || true
# Health runs after first-boot enables the player stack; enable unit now.
systemctl enable mmek-post-update-health.service 2>/dev/null || true

# Facility local time for off-hours reboot window (01:00-05:00).
timedatectl set-timezone America/Belize || ln -sf /usr/share/zoneinfo/America/Belize /etc/localtime

# Ask for the sudo password again after 30 minutes without sudo use.
SUDO_TIMEOUT_FILE=/etc/sudoers.d/020_mmek-timeout
echo 'Defaults:mmek timestamp_timeout=30' > "${SUDO_TIMEOUT_FILE}"
chmod 0440 "${SUDO_TIMEOUT_FILE}"
visudo -cf "${SUDO_TIMEOUT_FILE}"

# Unattended security updates; reboot at 02:00 local when a reboot is required.
cat >/etc/apt/apt.conf.d/52unattended-reboot-mmek <<'EOF'
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-Time "02:00";
Unattended-Upgrade::Automatic-Reboot-WithUsers "true";
EOF
