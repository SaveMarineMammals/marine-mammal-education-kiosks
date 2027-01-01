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

## Player setup on first boot

Raspberry Pi OS leaves dual-band Wi-Fi blocked by rfkill until a WLAN country is
set. The golden image does not store the facility SSID or password. The
interactive setup script owns Wi-Fi and the console. The background
`first-boot-kiosk` service logs to `/var/log/mmek/first-boot-kiosk.log`, waits
for a network route, then joins Tailscale.

Use a USB keyboard. The tty1 login banner says to sign in as `mmek`. After
login, setup uses a larger console font and the same blue dialogs throughout
(recipe **1.0.11+**; confirm-summary back is recipe **1.0.12+**). Choose **Yes** on **Would you like to begin the automatic
setup?** The script then asks for the `mmek` sudo password. Use the USB
keyboard: **Enter** confirms, **Tab** or arrows move, and **Esc** goes back or
leaves. Follow WLAN country (default `BZ`; Enter accepts `BZ`). After the
country is accepted, the screen says it is scanning for Wi-Fi networks, then
opens the network list. Rescan shows the same scanning message. The list always
offers **Enter a hidden network**. When more networks are in range than fit on
the screen, **Up/Down** scrolls the list. For a secured network, type the
password masked on the same blue screen. **Enter** submits it. **F2** shows or
hides the password on that same screen. The confirm summary always masks the
password. **No** or **Esc** on that summary goes back one step: a secured
network returns to the password, and an open network returns to the Wi-Fi list.
If the join fails, the old password is cleared so the next try uses
the new one. While Wi-Fi connects, the screen says it is connecting, then
waiting for a network address. Tailscale and CMS progress, then player start,
use the same wait dialogs. The script then reminds you to check the hostname
in Xibo CMS **Displays**. A reflash of an already authorized hostname on
recipe **1.0.10+** should reconnect. Recipe **1.0.14+** keeps boot and service
status lines off those blue setup screens. If a stray line still appears,
`sudo mmek-console-artifacts` prints it and
`/var/log/mmek/console-artifacts.log` keeps the hit.

If another session is already running setup, the script warns and asks whether
to start anyways. **No** leaves the first session running. A reboot clears that
lock.

The facility SSID and password come from the team password manager. Do not put
them in Git, `kiosk.conf`, or command history.

To rerun setup on the same boot:

```bash
sudo mmek-wifi-setup
```

If first boot fails, read the service log:

```bash
sudo cat /var/log/mmek/first-boot-kiosk.log
```

Install steps: [`../runbooks/install-player.md`](../runbooks/install-player.md).

## Inventory stub

Maintain a private inventory (not necessarily in Git) of Wi-Fi MAC, hostname, location, and display group. A sanitized template:

| Hostname | Location | Display group | Notes |
| --- | --- | --- | --- |
| kiosk-lobby-01 | Lobby | lobby | |
