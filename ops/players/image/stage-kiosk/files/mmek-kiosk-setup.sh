# Offer automatic first-boot setup on interactive kiosk logins.
# Installed as /etc/profile.d/mmek-kiosk-setup.sh

case $- in
  *i*) ;;
  *) return 0 2>/dev/null || exit 0 ;;
esac

_mmek_first_boot_state="$(systemctl show -p ActiveState --value first-boot-kiosk.service 2>/dev/null || true)"

# After a successful first boot, later reboots should not reopen the wizard.
if [[ -f /var/lib/mmek/first-boot-complete ]]; then
  case "${_mmek_first_boot_state}" in
    activating|active) ;;
    *)
      unset _mmek_first_boot_state
      return 0 2>/dev/null || exit 0
      ;;
  esac
  if [[ -f /run/mmek/setup-ui-complete ]]; then
    unset _mmek_first_boot_state
    return 0 2>/dev/null || exit 0
  fi
fi

unset _mmek_first_boot_state

if [[ -x /usr/local/sbin/mmek-wifi-setup ]]; then
  /usr/local/sbin/mmek-wifi-setup || true
fi
