# Networking

## Hostname scheme

```text
kiosk-<location>-<nn>
```

Examples: `kiosk-lobby-01`, `kiosk-classroom-a-02`.

## Display groups vs hosts

- **Display groups** in Xibo are named by location/role (`lobby`, `classroom-a`).
- Individual players keep unique hostnames; CMS display names should match hostnames for supportability.

## Assumptions

- **Tailscale overlay:** CMS host (`tag:mmek-cms`) and every kiosk Pi (`tag:mmek-players`)
  join the same tailnet. Players reach the CMS over Tailscale for **HTTPS 443**
  (XMDS / WebSocket XMR) and **9505** (classic XMR). Operators use the same
  overlay for the CMS UI and SSH to the CMS; SSH to a Pi uses the LAN. See
  [`../runbooks/facility-tailscale.md`](../runbooks/facility-tailscale.md).
- Facility **Wi-Fi** is the player underlay (DHCP, internet, Tailscale direct/DERP)
  and a LAN break-glass path when the tailnet is down. The CMS host stays on
  Ethernet.
- Canonical CMS hostname:
  `server.kiosks.local.belize.savemarinemammals.com` (Let's Encrypt DNS-01 via
  Route 53 zone `kiosks.local.belize.savemarinemammals.com` + host Caddy — see
  [`../cms/caddy/README.md`](../cms/caddy/README.md) and
  [`../../infra/`](../../infra/)). Tailscale **split DNS** maps that name to the
  CMS Tailscale IPv4 for tailnet clients; do not put `100.x` addresses in Route 53.
- DHCP reservations for each Pi **Wi-Fi** MAC (`wlan0`) simplify replacement.
- Firewall (CMS UFW after Tailscale install): allow player → CMS on **443** and
  **9505** from `tailscale0` and the facility LAN CIDR; SSH similarly scoped.
  Public inbound **80** is not required for ACME (DNS-01).
- DNS zones (Terraform): `belize.savemarinemammals.com` →
  `kiosks.local.belize.savemarinemammals.com` (ACME TXT + CMS A/AAAA); parent
  `savemarinemammals.com` already exists.

## Player Wi-Fi on first boot

Raspberry Pi OS leaves dual-band Wi-Fi blocked by rfkill until a WLAN country is
set. The golden image does not store the facility SSID or password. Configure the
radio on the kiosk console during first boot, **before** Tailscale can join.

Use a USB keyboard. The tty1 login banner says the kiosk is not online yet.
Sign in as `mmek`; the shell then prints the Wi-Fi commands below. If the panel
is already showing the player, press **Ctrl+Alt+F1**. The facility SSID and
password come from the team password manager. Do not put them in Git,
`kiosk.conf`, or command history.

```bash
# Belize regulatory domain; also clears the login banner
sudo raspi-config nonint do_wifi_country BZ
sudo rfkill unblock wifi
sudo nmcli radio wifi on

nmcli radio wifi
rfkill list
nmcli device wifi rescan
nmcli device wifi list

# --ask prompts for the Wi-Fi password
sudo nmcli --ask device wifi connect '<facility-ssid>'

nmcli device status
ip -br addr show wlan0
cat /sys/class/net/wlan0/address
```

`wlan0` should show `connected` and a LAN address. Then, if first boot has not
finished:

```bash
sudo systemctl start first-boot-kiosk.service
sudo journalctl -u first-boot-kiosk -b --no-pager
```

On images whose first-boot script already waits for a default route, connecting
Wi-Fi is enough for that wait to continue. The login banner updates while first
boot waits for Wi-Fi or Tailscale, and it clears after setup finishes. On earlier
images, first boot fails until you connect Wi-Fi and start the unit again. Do not
rely on journal messages remaining visible above the login prompt.

Install steps: [`../runbooks/install-player.md`](../runbooks/install-player.md).

## Inventory stub

Maintain a private inventory (not necessarily in Git) of Wi-Fi MAC, hostname, location, and display group. A sanitized template:

| Hostname | Location | Display group | Notes |
| --- | --- | --- | --- |
| kiosk-lobby-01 | Lobby | lobby | |
