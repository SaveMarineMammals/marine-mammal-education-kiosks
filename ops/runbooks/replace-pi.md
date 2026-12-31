# Runbook: replace a failed Raspberry Pi

Keep the kiosk's hostname and display group. Make a new card with the same
prompted install script used for a new Pi, then swap the hardware.

The card script asks for the settings and keys. It writes `kiosk.conf` onto the
card, so you do not export `CMS_KEY` or `TS_AUTHKEY` or copy a config zip.

## 1. Record the failed unit

Note these before you change anything:

- Hostname, such as `kiosk-lobby-01`
- Location and unit number from that hostname, such as `lobby` and `01`
- Display group in CMS
- CMS display name
- Current Wi-Fi MAC address, if you still have it

Have the CMS key and a **new** Tailscale auth key tagged only `tag:mmek-players`
ready. Tailscale keys are usually one-time, so do not reuse the failed Pi's key.
See [`facility-tailscale.md`](facility-tailscale.md) section 1.

## 2. Make the replacement card

Use the same approved golden image (`player-image-v*` Release). Follow the
scripted install for the computer with the card reader:

| Your computer | Runbook | Card script |
| --- | --- | --- |
| Windows 11 | [`install-player-windows.md`](install-player-windows.md) | `prepare-kiosk-card.ps1` |
| Linux | [`install-player-linux.md`](install-player-linux.md) | `prepare-kiosk-card.sh` |

When the script asks, reuse the failed kiosk's identity:

| Prompt | What to enter |
| --- | --- |
| Image | **Enter** for the approved release |
| Location | The same location, such as `lobby` |
| Unit number | The same unit, such as `01` |
| Display group | The same display group. **Enter** uses the location |
| CMS URL | **Enter** for the facility CMS |
| CMS key from Xibo Settings | Paste the CMS key, not the kiosk `mmek` password. Nothing appears on screen |
| Tailscale player key | Paste the **new** `tskey-auth-...` key. Nothing appears on screen |
| Set up failure alerts? | The same choice as the failed kiosk |
| Disk | The replacement card |

Check the summary hostname. It must match the failed unit, such as
`kiosk-lobby-01`. Then confirm erase and let the script flash the card and write
`kiosk.conf`.

The card holds the keys in plain text until first boot. Treat it like a password.

The card script checks Tailscale for the reused hostname and offers to remove a
matching player machine. If that check is skipped, remove the old node yourself
before first boot. Details: [`reflash-kiosk.md`](reflash-kiosk.md).

## 3. Swap the Pi

1. Prefer reusing the same hostname and DHCP reservation. Update the reservation
   to the **new** Pi **Wi-Fi** MAC after it joins the network.
2. If the old Tailscale node is still listed, remove it before first boot.
   MagicDNS matches the hostname.
3. Boot the new Pi with a USB keyboard. Sign in as `mmek` and complete automatic
   setup, including facility Wi-Fi
   ([steps](../networking/README.md#player-setup-on-first-boot)). First boot
   re-applies the hostname, joins Tailscale, and writes Arexibo env. The full
   start steps are in the install runbook for your computer, section 4.

## 4. Authorize it in CMS

On recipe **1.0.10+**, Arexibo uses the hostname as the hardware key. If that
display was already authorized under the same hostname key, it reconnects.

1. If CMS still shows the old machine-id display, decommission it after the new
   one is authorized.
2. Authorize a new display into the **same display group** only when CMS does
   not already have this hostname key.
3. Set the display profile to **1920x1080** landscape.
4. Confirm schedules apply automatically via the display group. There is no
   per-exhibit rebinding.

## 5. Check it

Verify playback and reboot persistence, then check the Pi over SSH with its
Wi-Fi LAN IP address. This needs the kiosk SSH key
([Signing in to a kiosk](../players/README.md#signing-in-to-a-kiosk)):

```bash
# Linux
bash ops/players/scripts/check-kiosk.sh --target <pi-lan-ip> --expected-hostname kiosk-lobby-01
```

```powershell
# Windows
powershell -ExecutionPolicy Bypass -File ops\players\scripts\check-kiosk.ps1 -Target <pi-lan-ip> -ExpectedHostname kiosk-lobby-01
```

If SSH says the host key changed, run `ssh-keygen -R <pi-lan-ip>` and try again.
This is expected when a new Pi reuses the old address.

## 6. Update inventory

Update the private inventory with the new Wi-Fi MAC address.

## Related

- [`install-player.md`](install-player.md): choose the install runbook for your computer
- [`reflash-kiosk.md`](reflash-kiosk.md): reflash the same Pi and keep its name
- [`release-player-image.md`](release-player-image.md): publish an approved image
