# Runbook: reflash an existing kiosk Pi

Keep the kiosk hostname. A new golden image wipes the SD card, so Tailscale and
Xibo cannot see the old on-disk identity. This runbook reuses the **name**.

The card script asks for the settings and keys, then checks Tailscale for that
hostname. Replacing failed hardware? Use [`replace-pi.md`](replace-pi.md) instead.

## 1. Record the kiosk

Note these before you change anything:

- Hostname, such as `kiosk-lobby-01`
- Location and unit number from that hostname, such as `lobby` and `01`
- Display group in CMS
- CMS display name

Have the CMS key and a **new** Tailscale player auth key tagged only
`tag:mmek-players` ready. See [`facility-tailscale.md`](facility-tailscale.md)
section 1.

Optional: set `TAILSCALE_API_KEY` on the flashing PC if you want the card script
to remove an old Tailscale machine. That key is a `tskey-api-...` access token,
not the player join key.

## 2. Make the card

Use the same approved golden image (`player-image-v*` Release). Follow the
scripted install for the computer with the card reader:

| Your computer | Runbook | Card script |
| --- | --- | --- |
| Windows 11 | [`install-player-windows.md`](install-player-windows.md) | `prepare-kiosk-card.ps1` |
| Linux | [`install-player-linux.md`](install-player-linux.md) | `prepare-kiosk-card.sh` |

When the script asks, reuse the kiosk identity:

| Prompt | What to enter |
| --- | --- |
| Image | **Enter** for the approved release |
| Location | The same location, such as `lobby` |
| Unit number | The same unit, such as `01` |
| Display group | The same display group. **Enter** uses the location |
| CMS URL | **Enter** for the facility CMS |
| CMS key from Xibo Settings | Paste the CMS key, not the kiosk `mmek` password. Nothing appears on screen |
| Tailscale player key | Paste a current `tskey-auth-...` key. Nothing appears on screen |
| Set up failure alerts? | The same choice as before |
| Disk | The card you are flashing |

After the hostname is known, the script looks up that name on Tailscale:

1. If `TAILSCALE_API_KEY` is set, it lists devices through the Tailscale API.
2. If the key is unset, it does **not** ask for it. If the Tailscale app is
   installed, it checks `tailscale status`.
3. If Tailscale is missing, logged out, or this PC cannot see the tailnet, the
   script continues. Flashing does not fail.

If a matching player machine is found, the script offers to remove it. Default
is **no**. Removing a machine needs a Tailscale API key; the script asks for
that key only after you choose **yes**. A dry run reports a match and does not
delete it.

Check the summary hostname. It must match the kiosk, such as `kiosk-lobby-01`.
Then confirm erase and let the script flash the card and write `kiosk.conf`.

The card holds the keys in plain text until first boot. Treat it like a password.

## 3. Free the Tailscale name if it is still taken

If the card script could not see or remove the old node, delete
`kiosk-lobby-01` in Tailscale admin **Machines** before first boot. If the old
node is still present, the new join may become `kiosk-lobby-01-1`.

## 4. Start the Pi

Boot with a USB keyboard. Sign in as `mmek` and complete automatic setup,
including facility Wi-Fi
([steps](../networking/README.md#player-setup-on-first-boot)). First boot
re-applies the hostname, joins Tailscale, and starts Arexibo with the hostname
as the Xibo hardware key (recipe **1.0.10+**). The full start steps are in the
install runbook for your computer, section 4.

## 5. CMS

Recipe **1.0.10+** registers with hardware key `kiosk-lobby-01`.

- Later reflashes of that same name should reconnect the existing display. Leave
  it authorized, in the same display group, with profile **1920x1080**
  landscape.
- The **first** reflash onto 1.0.10 from an older image still creates a new CMS
  display, because the old display used a machine-id hardware key. Authorize
  the new display, copy the group and profile, then decommission the old one.

## 6. Check it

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
This is expected after reflashing.

Confirm Tailscale shows one machine named `kiosk-lobby-01`, with no `-1`
suffix.

## Related

- [`install-player.md`](install-player.md): choose the install runbook for your computer
- [`replace-pi.md`](replace-pi.md): replace a failed Pi
- [`facility-tailscale.md`](facility-tailscale.md): tailnet, keys, and split DNS
- [`release-player-image.md`](release-player-image.md): publish an approved image
