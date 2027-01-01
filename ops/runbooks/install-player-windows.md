# Runbook: install the player on a new Raspberry Pi from Windows 11

Flash a microSD card on a Windows 11 PC, start the Pi, and confirm it is playing.
Flashing stays in PowerShell. WSL is used only to scan the downloaded image for
LF-only kiosk files; it is still unused for the card reader. On Linux, use
[`install-player-linux.md`](install-player-linux.md) instead.

One script asks for the settings and keys, downloads and checks the image, flashes the
card, and writes `kiosk.conf` directly to it. Reflashing an existing Pi? Read
[`reflash-kiosk.md`](reflash-kiosk.md) first. Replacing a failed Pi? Read
[`replace-pi.md`](replace-pi.md) first, then use this runbook to make the card.

> **Test status (2026-12-29):** sections 3 (flash, configure, eject) and `-ConfigOnly`
> were tested on Windows 11 with a real card, dummy keys, and soak image `1.0.5-b.12`.
> Sections 4 to 6 (first boot, CMS, and a passing check) and flashing by hand have
> **not** been tested yet. Update this note after the first full install.

## 1. Gather what you need

- [ ] Raspberry Pi 5, power supply, USB keyboard, and a microSD card (128 GB
      recommended). See the [parts list](../../docs/facility-physical-setup.md).
- [ ] The facility **Wi-Fi SSID and password**, from the team password manager.
- [ ] A microSD card reader. **Everything on the card will be erased.**
- [ ] The kiosk's **location** and **unit number**, such as `lobby` and `01`. These
      become the hostname `kiosk-lobby-01`.
- [ ] The **CMS key**, from the Xibo CMS settings page. This is not the kiosk `mmek` password.
- [ ] A **Tailscale auth key** tagged only `tag:mmek-players`. See
      [`facility-tailscale.md`](facility-tailscale.md) section 1.
- [ ] A CMS that is already running with Tailscale split DNS
      ([`facility-tailscale.md`](facility-tailscale.md) section 2).
- [ ] For the final checks, the SSH private key that matches the `KIOSK_SSH_PUBKEY`
      repository secret. See
      [Signing in to a kiosk](../players/README.md#signing-in-to-a-kiosk).
- [ ] Optional: the failure alert URL and token
      ([`security-patching.md`](security-patching.md)).

## 2. Install the tools (once per PC)

1. Right-click **Start** and choose **Terminal**.
2. Run:

   ```powershell
   winget install --id RaspberryPiFoundation.RaspberryPiImager --exact
   winget install --id GitHub.cli --exact
   winget install --id Python.Python.3.12 --exact
   winget install --id Git.Git --exact
   winget install --id Microsoft.WSL --exact
   ```

   Then install Ubuntu if it is not already present (`wsl --install -d Ubuntu`) and
   make sure that distro has Python 3.10+ and `e2fsprogs`:

   ```powershell
   wsl -e sudo apt update
   wsl -e sudo apt install -y python3 e2fsprogs
   ```

3. **Close Terminal and open it again** so it can find the new tools.
4. Sign in to GitHub and get the repository:

   ```powershell
   gh auth login
   gh repo clone SaveMarineMammals/marine-mammal-education-kiosks "$HOME\Projects\marine-mammal-education-kiosks"
   ```

## 3. Flash the card

1. Insert the microSD card. If Windows offers to format it, click **Cancel**.
2. Unplug other USB drives and cards, so only the right one can be chosen.
3. Right-click **Start**, choose **Terminal (Admin)**, and click **Yes**.
4. Go to the repository and run the script:

   ```powershell
   cd "$HOME\Projects\marine-mammal-education-kiosks"
   powershell -ExecutionPolicy Bypass -File ops\players\scripts\prepare-kiosk-card.ps1
   ```

5. Answer the prompts. Press **Enter** to accept a value in `[brackets]`.
   After the hostname is known, the script checks Tailscale for that name. If a
   matching player machine exists, it offers to remove it. Details:
   [`reflash-kiosk.md`](reflash-kiosk.md).

   | Prompt | What to enter |
   | --- | --- |
   | Image | **Enter** for the approved release. For a test kiosk, a soak run ID |
   | Location | Such as `lobby` |
   | Unit number | Such as `01` |
   | Display group | **Enter** to use the location |
   | CMS URL | **Enter** for the facility CMS |
   | CMS key from Xibo Settings | Paste the CMS key, not the kiosk `mmek` password. Nothing appears on screen. If this PC can reach the CMS, the script checks the key before writing the card |
   | Tailscale player key | Paste the `tskey-auth-...` key. Nothing appears on screen |
   | Set up failure alerts? | **Enter** for no, or `yes` to add the URL and token |
   | Disk number | The number next to your card in the list |

   If only a soak build is offered, no release has been approved yet. Do not use soak
   builds in production; see [`release-player-image.md`](release-player-image.md).

6. **Check the summary**, especially the disk size and drive letter. Then type the
   phrase it asks for, such as `ERASE 1`. Any other answer stops without writing.
7. Leave the card in place while the script works. There are no more questions. After
   the download is verified, the script uses WSL to scan the image for LF-only kiosk
   files and refuses to flash if any of those files still contain CR. If Windows
   offers to format a disk during this step, click **Cancel**.
8. Wait for these lines:

   ```text
   Image written and verified.
   Wrote and checked E:\kiosk.conf (5 settings, keys not shown)
   Card ejected. You can remove it now.
   ==> Done: kiosk-lobby-01
   ```

   The drive letter may differ, and alerts add two settings. If you see `STOPPED:`,
   read the message and go to [Troubleshooting](#troubleshooting).

9. Remove the card. **It holds the keys in plain text until the Pi's first boot, so
   treat it like a password.**

### Useful options

| Option | Effect |
| --- | --- |
| `-DryRun` | Asks, downloads, checks the hash and scans for LF-only kiosk files, but writes nothing to the card. Does not need admin |
| `-ConfigOnly` | Rewrites only `kiosk.conf` on a flashed card that has **not** been booted |
| `-SoakRunId <id>` | Uses a test build. Find IDs with `gh run list --workflow=player-image.yml` |
| `-ReleaseTag <tag>` | Uses a specific release |
| `-Location`, `-Unit`, `-DisplayGroup`, `-CmsUrl`, `-SkipAlerts` | Skip those prompts |

Keys cannot be passed as options, because they would be saved in the command history.

## 4. Start the Pi

1. Insert the card into the Pi with the power off.
2. Connect HDMI to the panel, the USB touch cable, and a USB keyboard.
3. Connect the power. The login banner says to sign in as `mmek`. If the player is
   already on the screen, press **Ctrl+Alt+F1** for a text sign-in.
4. Sign in as `mmek` and choose **Yes** on
   `Would you like to begin the automatic setup?`. Enter the `mmek`
   password when sudo asks. The setup screens use a larger console font and
   stay on the same blue dialogs. Press **Enter** to confirm, **Tab** or arrows
   to move, and **Esc** to go back. Follow the prompts for WLAN country
   (default `BZ`; Enter accepts `BZ`). After the country is accepted, wait
   while the screen says it is scanning for Wi-Fi networks. The first network
   screen always offers a hidden network. Type the Wi-Fi password masked;
   press **F2** to show or hide it while typing. The summary never shows the
   password in the clear. If the join fails, enter the password again; the old
   value is cleared. Confirm the summary. Wait dialogs then cover connecting,
   Tailscale, and player start. The script then reminds you to **Authorise**
   the hostname in Xibo CMS. Full notes:
   [`../networking/README.md`](../networking/README.md#player-setup-on-first-boot).
5. If setup was skipped or stopped, run `sudo mmek-wifi-setup`. First boot logs
   stay off the screen:

   ```bash
   sudo cat /var/log/mmek/first-boot-kiosk.log
   ```

   First boot sets the hostname, joins Tailscale, starts the player after the
   setup screen finishes, and removes the keys from the card's boot partition.
6. In the facility router, **reserve the Wi-Fi IP address** for the `wlan0` MAC.
   Record the MAC address, IP address, hostname and location in the private
   inventory. Remove the USB keyboard.

## 5. Authorize it in CMS

1. Sign in to the CMS and open **Displays**.
2. Find the new display and **authorize** it.
3. Add it to the display group for its location, such as `lobby`.
4. Set its display profile to **1920x1080** landscape.

## 6. Check it

Run this in a normal Terminal from the repository, with the Pi's Wi-Fi LAN IP address:

```powershell
powershell -ExecutionPolicy Bypass -File ops\players\scripts\check-kiosk.ps1 -Target <pi-ip> -ExpectedHostname kiosk-lobby-01
```

Add `-IdentityFile <path>` if your SSH key is not in the default location. Use the
Wi-Fi LAN IP address: the documented Tailscale policy does not allow SSH to players.

All seven lines should say `PASS`:

```text
PASS  Hostname: kiosk-lobby-01
PASS  First boot finished: yes
PASS  Player (arexibo.service): active
PASS  Display (mmek-kiosk-display.service): active
PASS  Tailscale address: 100.x.x.x
PASS  CMS name resolves over Tailscale: 100.x.x.x
PASS  CMS server key accepted: ok
```

Then:

- [ ] Scheduled content is on the screen and fills it.
- [ ] Turn the Pi off and on. Content returns, and the check passes again.
- [ ] Offline playback works ([`offline-cache.md`](offline-cache.md)).

## Flash by hand (if the script cannot be used)

1. Download the image. For a release:

   ```powershell
   $dir = "$HOME\Downloads\mmek-images\manual"
   gh release download player-image-v1.0.6 --dir $dir
   ```

2. Compare these two hashes for the `.img.xz` file. **Stop if they differ.**

   ```powershell
   (Get-FileHash "$dir\*.img.xz").Hash.ToLower()
   Get-Content "$dir\sha256sums.txt"
   ```

3. Open **Raspberry Pi Imager**.
4. For the device, choose **Raspberry Pi 5** (or **No filtering**).
5. For the operating system, scroll down to **Use custom** and pick the `.img.xz` file.
6. For storage, choose the microSD card. Check its size.
7. If Imager offers OS customisation, **skip it or choose No**. The kiosk takes its
   settings from `kiosk.conf`.
8. Write the image, and wait for Imager to finish verifying. If Windows offers to
   format a disk, click **Cancel**.
9. Remove the card and insert it again.
10. In **Terminal (Admin)**, from the repository, add the config:

    ```powershell
    powershell -ExecutionPolicy Bypass -File ops\players\scripts\prepare-kiosk-card.ps1 -ConfigOnly
    ```

If `-ConfigOnly` cannot be used either, create `kiosk.conf` with
[`generate_kiosk_config.py`](../players/image/README.md#per-kiosk-config-local-only) and
copy it next to `config.txt` on the card. In File Explorer, turn on **View > Show >
File name extensions** and make sure it is not named `kiosk.conf.txt`. Then delete the
generated folder and zip from the PC, because they contain the keys.

## Troubleshooting

### Making the card

| Problem | What to do |
| --- | --- |
| `Administrator rights are required` | Open **Terminal (Admin)** and run it again |
| `WSL was not found` or the LF scan cannot run | Install WSL with Ubuntu, Python 3, and `e2fsprogs` as in [section 2](#2-install-the-tools-once-per-pc). The card reader stays on Windows |
| CRLF kiosk files | Do not flash that image. Wait for a rebuild from LF sources, then download again |
| Card is not listed | Reinsert it or try another reader. Cards under 8 GB and USB hard drives are never listed |
| Pasting a key does nothing, or it is rejected | Right-click to paste instead of Ctrl+V |
| Imager fails or access is denied | Check the card's lock switch and close File Explorer windows showing the card. Check **Windows Security > Ransomware protection > Controlled folder access**. Try again |
| Verification fails | Try again once, then use a different card. Do not use a card that failed |
| No boot partition was found | Reinsert the card, then run with `-ConfigOnly` |
| `already completed first boot` | A booted card ignores new settings. Flash it again without `-ConfigOnly` |
| Windows did not eject the card | Use **Safely Remove Hardware** in the taskbar |

### After starting the Pi

Commands that start with `sudo` run on the Pi and ask for the `mmek` password. See
[Signing in to a kiosk](../players/README.md#signing-in-to-a-kiosk).

| Problem | What to do |
| --- | --- |
| Login does not offer automatic setup | Run `sudo mmek-wifi-setup` |
| Setup says it is already running | Choose **Yes** to start anyways, or finish the other session |
| Console says Wi-Fi is blocked by rfkill | Start `sudo mmek-wifi-setup` and set the WLAN country |
| `wlan0` is unavailable or missing | Confirm `nmcli radio wifi` is `enabled`. If `wlan0` is missing, reseat power and check `rfkill list` |
| Wi-Fi connect fails | Check the SSID, password, and that the facility AP is in range. The setup script clears the failed password so you can type it again. Rescan or choose a hidden network if needed |
| No answer on SSH | Check power, Wi-Fi association, and the IP address. Finish [section 4](#4-start-the-pi) first |
| SSH permission denied | Use the key that matches `KIOSK_SSH_PUBKEY`, with `-IdentityFile` |
| SSH host key changed | Expected after reflashing. Run `ssh-keygen -R <pi-ip>` |
| First boot or Tailscale fails | Finish Wi-Fi in `sudo mmek-wifi-setup`. If Tailscale still fails, the key is usually expired, used, or wrongly tagged. Make a new one ([`facility-tailscale.md`](facility-tailscale.md)), put the card back in the PC, and run with `-ConfigOnly`. Details: `sudo cat /var/log/mmek/first-boot-kiosk.log` |
| CMS name does not resolve to `100.x` | Check split DNS ([`facility-tailscale.md`](facility-tailscale.md) section 2) |
| Display is missing from CMS | Usually a wrong CMS key, such as the kiosk password pasted at the CMS key prompt. Check with `check-kiosk.ps1`. If **CMS server key accepted** fails, write the card again with `-ConfigOnly` only if the Pi has not booted; otherwise flash again with the CMS key from Xibo Settings |
| Black screen | Unplug and replug HDMI if needed to restore the console, then run `sudo mmek-hdmi-status` and read `/var/log/mmek/hdmi-status.log`. Also check the HDMI cable and `sudo journalctl -u mmek-kiosk-display -u arexibo -u mmek-layout-watchdog`. If the journal shows `layout N initialized` with no matching `page finished loading`, Arexibo stalled the layout paint; recipe **1.0.13+** restarts the player automatically. |
| Status lines print over the setup dialogs | Recipe **1.0.14+** silences those console messages. Run `sudo mmek-console-artifacts` and read `/var/log/mmek/console-artifacts.log`. Older images need a reflash onto 1.0.14 or newer. |

## Related

- [`install-player.md`](install-player.md): choose the runbook for your computer
- [`reflash-kiosk.md`](reflash-kiosk.md): reflash an existing Pi and keep its name
- [`replace-pi.md`](replace-pi.md): replace a failed Pi
- [`release-player-image.md`](release-player-image.md): publish an approved image
- [`../players/README.md`](../players/README.md): player details
- [`../../docs/facility-physical-setup.md`](../../docs/facility-physical-setup.md): mounting and cabling
