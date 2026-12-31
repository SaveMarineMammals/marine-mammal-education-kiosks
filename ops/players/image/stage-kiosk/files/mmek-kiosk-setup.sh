# Interactive first-boot help for the kiosk console and SSH sessions.
# Installed as /etc/profile.d/mmek-kiosk-setup.sh

case $- in
  *i*) ;;
  *) return 0 2>/dev/null || exit 0 ;;
esac

if [[ -f /var/lib/mmek/first-boot-complete ]]; then
  return 0 2>/dev/null || exit 0
fi

_mmek_state=""
if [[ -r /run/mmek/console-state ]]; then
  _mmek_state="$(tr -d '\r\n' < /run/mmek/console-state)"
fi

echo
echo "MMEK kiosk setup is not finished."
case "${_mmek_state}" in
  tailscale)
    echo "The kiosk has a network route and is joining Tailscale."
    echo "If setup does not finish, run:"
    echo "  sudo journalctl -u first-boot-kiosk -b --no-pager"
    ;;
  failed)
    echo "First boot stopped. Connect facility Wi-Fi if needed, then:"
    echo "  sudo systemctl start first-boot-kiosk"
    echo
    ;;
  *)
    echo "This device is not online yet. Connect facility Wi-Fi:"
    ;;
esac

if [[ "${_mmek_state}" != "tailscale" ]]; then
  cat <<'EOF'
  sudo raspi-config nonint do_wifi_country BZ
  sudo rfkill unblock wifi
  sudo nmcli radio wifi on
  nmcli device wifi rescan
  nmcli device wifi list
  sudo nmcli --ask device wifi connect '<facility-ssid>'
  nmcli device status
  ip -br addr show wlan0

wlan0 should show connected and a LAN address. First boot continues once a
default route exists. If it stopped, run:
  sudo systemctl start first-boot-kiosk
EOF
fi
echo
unset _mmek_state
