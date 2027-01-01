# Raspberry Pi players

Physical mount, BOM, and NovoTouch panel wiring:
[`docs/facility-physical-setup.md`](../../docs/facility-physical-setup.md).

Golden image + first-boot config:
[`ops/players/image/`](image/).

## Target stack

- **Raspberry Pi 5** (8 GB preferred; 4 GB acceptable for static Glance & Match)
- Aluminium **VESA** case mounted to the display rear / wall-mount brackets (not a
  separate wall plate) — see facility doc BOM
- Fleet OS: **golden image** from [`image/`](image/) (Raspberry Pi OS 64-bit Lite + Arexibo)
- Community **Arexibo** player (aarch64), pinned to **romoloman 0.6.5-1** in the
  golden image (see [`image/README.md`](image/README.md) for upgrade debt vs
  0.6.9 / Qt 6.10)
- Display: Vivitek NovoTouch LK7530i (or equivalent) via HDMI at **1920×1080**

Official **Xibo for Linux** requires x86-64 and is **not** supported on Raspberry Pi.
Arexibo is community-supported only. Docker QA continues to use the official Linux
player on x86 ([`ops/qa/`](../qa/)).

## Authentication

Players authenticate to XMDS with the shared **CMS Key** (in `kiosk.conf` /
`/etc/mmek/arexibo.env`) plus a per-display hardware key. On recipe **1.0.10+**
that hardware key is the kiosk hostname, so a reflash of the same name reconnects
the existing CMS display. **Client certificates cannot replace the CMS key.** Use HTTPS to the CMS
  (`https://server.kiosks.local.belize.savemarinemammals.com`). Public Let's Encrypt
  chains are trusted via Pi `ca-certificates`. Resolution of that hostname for
  players is via **Tailscale split DNS** (XMDS/XMR over the tailnet) — see
  [`../runbooks/facility-tailscale.md`](../runbooks/facility-tailscale.md).
OAuth client credentials are for the CMS REST API only, not player registration.

**Never** put `CMS_KEY`, `TS_AUTHKEY`, or generated `kiosk.conf` / `*-config.zip`
into GitHub Actions inputs, workflow artifacts, Issues, or PRs. Generate config
**only on a trusted local machine**.

## Signing in to a kiosk

**Use SSH with the kiosk private key.** Connect to the Pi's Wi-Fi LAN IP address from the
facility network, as user `mmek`:

```bash
ssh -i <private-key> mmek@<pi-lan-ip>
```

The same command works in PowerShell. The key must match the `KIOSK_SSH_PUBKEY`
repository secret that was set when the image was built. Images built with that secret
refuse passwords over SSH. SSH over Tailscale is not allowed by the documented policy
([`facility-tailscale.md`](../runbooks/facility-tailscale.md)).

### When you need the password

The `mmek` password comes from the `KIOSK_USER_PASSWORD` repository secret. You need it for:

- **`sudo` commands.** From image **1.0.6**, `sudo` asks again after 30 minutes without
  use. Older images use the system default, normally 15 minutes. Each new SSH session
  asks again. Run `sudo -k` to end the time early.
- **Signing in with a keyboard at the kiosk**, including first-boot Wi-Fi setup and
  when SSH is not working. Press **Ctrl+Alt+F1** for a text sign-in screen.

### Keep the key and password safe

- Store both in the team password manager. GitHub cannot show a secret after it is saved.
- Never commit either one, or paste it into an Issue or PR.
- Changing a repository secret affects **new images only**. Kiosks that are already
  running keep their old key and password.

### Set the 30-minute timeout on an older kiosk

Flash image 1.0.6 or later, or sign in and run:

```bash
sudo visudo -f /etc/sudoers.d/020_mmek-timeout
```

Add this line, then save:

```text
Defaults:mmek timestamp_timeout=30
```

### If the key or password is lost

| Problem | What to do |
| --- | --- |
| Password lost | Flash the card again with an image that has a known password. `sudo passwd mmek` cannot help, because `sudo` asks for the old one |
| SSH key lost | Sign in with a keyboard and the password, then add a new public key to `~/.ssh/authorized_keys` |
| SSH key leaked | Remove it from `~/.ssh/authorized_keys` on **every** kiosk and add a new one. Update `KIOSK_SSH_PUBKEY` before the next image build |
| Both lost | Flash the card again |

Before flashing the same Pi again, follow [`reflash-kiosk.md`](../runbooks/reflash-kiosk.md)
so the kiosk keeps its name. To swap failed hardware, follow
[`replace-pi.md`](../runbooks/replace-pi.md).

## Image / config as code

**Setting up a kiosk? Use the scripted runbook for your computer** instead of the
manual steps below:

- **Windows 11 or WSL:** [`install-player-windows.md`](../runbooks/install-player-windows.md)
- **Linux:** [`install-player-linux.md`](../runbooks/install-player-linux.md)

### 1. Build or pick an approved golden image

- **Approved fleet image:** GitHub Release tagged `player-image-v*` (e.g.
  `player-image-v1.0.0`). Built by [`.github/workflows/player-image.yml`](../../.github/workflows/player-image.yml).
- **Soak / pre-release:** Actions → **Player image** → Run workflow
  (`workflow_dispatch`). Download the run artifact (retained ~30 days); do not
  flash soak builds to production until approved and released.
- **Publish a release that does not expire:**
  [`../runbooks/release-player-image.md`](../runbooks/release-player-image.md).

Recipe details: [`image/`](image/).

### 2. Download the image locally

Requires [GitHub CLI](https://cli.github.com/) (`gh auth login`). Run these from
a clone of this repo so `gh` picks up the remotes (Linux/WSL):

**From an approved Release (preferred for production):**

```bash
mkdir -p ~/Downloads/mmek-images
# List releases if needed:
gh release list | grep player-image

TAG=player-image-v1.0.0   # match the approved tag
gh release download "$TAG" \
  --pattern '*.img.xz' \
  --pattern 'sha256sums.txt' \
  --pattern 'build-info.txt' \
  --dir ~/Downloads/mmek-images
ls -lh ~/Downloads/mmek-images
```

**From a workflow_dispatch soak build:**

Each dispatch run gets a unique version `{VERSION}-b.{run_number}` (e.g.
`1.0.0-b.42`). Artifact name is `mmek-kiosk-<that-version>`.

```bash
mkdir -p ~/Downloads/mmek-images
gh run list --workflow=player-image.yml --limit 5

RUN_ID=123456789          # successful run id from the list
# List artifact names for that run (includes the generated version):
gh run view "$RUN_ID" --json artifacts --jq '.artifacts[].name'

VERSION=1.0.0-b.42        # from artifact name / build-info.txt
gh run download "$RUN_ID" \
  --name "mmek-kiosk-${VERSION}" \
  --dir ~/Downloads/mmek-images
ls -lh ~/Downloads/mmek-images
grep recipe_version ~/Downloads/mmek-images/build-info.txt
```

**Verify checksum:**

```bash
cd ~/Downloads/mmek-images
sha256sum -c sha256sums.txt
```

### 3. Generate per-kiosk config (local only)

```bash
cd /path/to/marine-mammal-education-kiosks
export CMS_KEY='…'      # from CMS; do not commit or paste into Actions
export TS_AUTHKEY='…'   # tag:mmek-players; do not commit or paste into Actions
python3 ops/players/image/generate_kiosk_config.py \
  --location lobby --unit 01 \
  --cms-url https://server.kiosks.local.belize.savemarinemammals.com \
  --cms-key "$CMS_KEY" \
  --ts-authkey "$TS_AUTHKEY" \
  --image-version "$(grep '^recipe_version=' ~/Downloads/mmek-images/build-info.txt | cut -d= -f2)" \
  --out-dir /tmp/kiosk-configs
# writes /tmp/kiosk-configs/kiosk-lobby-01/kiosk.conf (+ zip); keep private
# --image-version should match the flashed image (Release tag or soak build-info).
```

Full flags: [`image/README.md`](image/README.md).

### 4. Flash the SD card

Identify the SD device carefully (`lsblk`). **Wrong `of=` destroys disks.**

```bash
# Example device — confirm yours (often /dev/sdX or /dev/mmcblkN)
lsblk -o NAME,SIZE,TYPE,MOUNTPOINT,MODEL

IMG=~/Downloads/mmek-images/image_2026-01-31-mmek-kiosk-1.0.0-b.42.img.xz   # match downloaded name
DEV=/dev/sdX                                         # NO partition suffix

# Unmount any auto-mounted partitions on that device first
sudo umount "${DEV}"* 2>/dev/null || true

# Write image (xz-compressed) and sync
xzcat "$IMG" | sudo dd of="$DEV" bs=4M status=progress conv=fsync
sudo sync
```

Alternatively use [Raspberry Pi Imager](https://www.raspberrypi.com/software/):
**Choose OS → Use custom** → select the `.img.xz` → select the SD card → Write.
Do **not** apply Imager’s “OS customisation” overlay; first-boot identity comes
from `kiosk.conf` below.

### 5. Place `kiosk.conf` on the boot partition

There is **no** `/bootfs` folder inside the card. After a flash, the SD card’s
**FAT boot volume** is the boot partition (often labeled `bootfs`). Its **root**
holds `config.txt`, `cmdline.txt`, and the kernels. Put `kiosk.conf` **next to
`config.txt`** at that root. On a running Pi that same file is
`/boot/firmware/kiosk.conf`.

**How to recognize it:** you should see `config.txt` and `cmdline.txt` in the
volume root. The large `ext4` rootfs partition is invisible on Windows (that is
normal).

**Windows (Explorer):** open the removable drive letter for the card → copy
`kiosk.conf` into that drive’s root (same folder as `config.txt`) → Eject.

**Windows + WSL** (card appears as e.g. `D:`):

```bash
# Mount the Windows drive letter that shows config.txt
sudo mkdir -p /mnt/d
sudo mount -t drvfs D: /mnt/d
ls /mnt/d/config.txt          # must exist — confirms this is the boot volume
cp /tmp/kiosk-configs/kiosk-demo-01/kiosk.conf /mnt/d/kiosk.conf
sync
sudo umount /mnt/d
# Then Eject the card in Windows before unplugging
```

**Linux desktop** (auto-mount by label):

```bash
BOOT=/media/$USER/bootfs      # or /run/media/$USER/bootfs — ls for config.txt
test -f "$BOOT/config.txt"
cp /tmp/kiosk-configs/kiosk-lobby-01/kiosk.conf "$BOOT/kiosk.conf"
sync
udisksctl unmount -b /dev/sdX1    # boot partition; adjust device
udisksctl power-off -b /dev/sdX
```

### 6. Network, power on, authorize

1. Insert the SD card, connect a USB keyboard, and power on.
2. On the console, sign in as `mmek` and accept automatic setup
   ([steps](../networking/README.md#player-setup-on-first-boot)). Use the USB
   keyboard to confirm or go back. If setup was skipped: `sudo mmek-wifi-setup`.
3. First-boot applies hostname, joins Tailscale (`tag:mmek-players`), writes
   Arexibo env, and starts the player after the setup screen finishes.
4. Create a DHCP reservation for the Pi **Wi-Fi** MAC → hostname `kiosk-<location>-<nn>`.
5. In CMS: authorize the display; assign a location/role **display group** (`lobby`,
   not exhibit names).
6. Set display profile to **1920×1080** landscape.

## Bootstrap outline (golden image)

1. Download + verify approved `mmek-kiosk-*` image; refuse to flash it if the rootfs
   kiosk text files contain CR; flash SD; place `kiosk.conf`
   **before** first power-on (next to `config.txt` on the FAT boot volume).
   Kiosk image text files under `image/stage-kiosk/` must stay LF. Do not flash an
   image that fails the CR scan in `prepare-kiosk-card.ps1` or `prepare-kiosk-card.sh`.
2. First boot sets hostname `kiosk-<location>-<nn>`, waits for setup Wi-Fi, joins Tailscale,
   writes Arexibo env, and queues `mmek-kiosk-display` + `arexibo` (requires recipe **1.0.1+** for
  reliable X11/KMS; **1.0.2+** for Arexibo 0.6.5 pin; **1.0.4+** for Tailscale in
  the golden image and a clean apt graph after Arexibo install; **1.0.5+** for
  off-hours unattended reboot + admin-alert Lambda client; **1.0.6+** for the
  30-minute `sudo` timeout; **1.0.7+** for the login setup script; **1.0.8+** for
  the setup country-code capture fix, KMS 1080p HDMI lock, and `mmek-hdmi-status`;
  **1.0.9+** for a clean tty1 login prompt and a Wi-Fi menu that fits the console;
  **1.0.10+** for a hostname hardware key so a reflash reconnects the CMS display;
  **1.0.11+** for first-boot setup screens that stay on the same blue dialogs;
  **1.0.12+** so **No** or **Esc** on the Wi-Fi confirm summary goes back;
  **1.0.13+** restarts Arexibo if a layout load stalls and leaves the panel blank;
  **1.0.14+** keeps systemd status lines off the setup screen and logs any that
  still appear).
3. Authorize the display in CMS; assign to a **display group** by location/role.
4. Set display profile (resolution **1920×1080**, landscape, stats).
5. Verify a known test layout plays offline after CMS cache (see runbook `offline-cache.md`).
6. Confirm USB touch HID is visible if the panel touch cable is connected.
7. Check the kiosk over SSH from a workstation with the repo cloned:

   ```bash
   # Linux
   bash ops/players/scripts/check-kiosk.sh --target <pi-lan-ip> --expected-hostname kiosk-lobby-01
   ```

   ```powershell
   # Windows
   powershell -ExecutionPolicy Bypass -File ops\players\scripts\check-kiosk.ps1 -Target <pi-lan-ip> -ExpectedHostname kiosk-lobby-01
   ```

## Checklist (new Pi)

- [ ] Approved Release (or approved soak) image downloaded and `sha256sum -c` OK
- [ ] Image LF scan passed; do not flash an image whose kiosk text files contain CR
- [ ] SD flashed; `kiosk.conf` on boot partition as `kiosk.conf`
- [ ] WLAN country set and facility Wi-Fi connected
- [ ] Hostname + Wi-Fi DHCP reservation set
- [ ] Network + CMS reachable
- [ ] Arexibo registered and authorized as required
- [ ] Display group assigned
- [ ] Test layout plays at 1920×1080
- [ ] Touch HID present (when cabled)
- [ ] Reboot persistence confirmed
- [ ] `check-kiosk.sh` or `check-kiosk.ps1` passes (step 7 above)
