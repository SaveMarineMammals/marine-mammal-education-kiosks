# Kiosk player golden image

Reproducible **Raspberry Pi OS arm64** image for NovoTouch kiosks: Lite base +
Arexibo + first-boot config from `/boot/firmware/kiosk.conf`.

Recipe **base** version: [`VERSION`](VERSION) (e.g. `1.0.0`). Each CI run
assigns a unique **build** version:

| Trigger | Image version | Artifact / image name |
| --- | --- | --- |
| `workflow_dispatch` | `{VERSION}-b.{run_number}` (e.g. `1.0.0-b.42`) | `mmek-kiosk-1.0.0-b.42` |
| Tag `player-image-v1.2.3` | `1.2.3` | `mmek-kiosk-1.2.3` |

That build version is written into the image as `/etc/mmek/image-recipe-version`
and recorded in `build-info.txt`.

## Pipelines

| Workflow | Purpose |
| --- | --- |
| **Player image** (`.github/workflows/player-image.yml`) | Build `.img.xz` on demand (`workflow_dispatch`) or publish approved Releases on tags `player-image-v*` |

There is **no** GitHub Action for per-kiosk config. `CMS_KEY`, `TS_AUTHKEY`, and
generated `kiosk.conf` stay on operator machines only — see
[`../README.md`](../README.md) and
[`../../runbooks/facility-tailscale.md`](../../runbooks/facility-tailscale.md).

Physical mount / BOM: [`docs/facility-physical-setup.md`](../../../docs/facility-physical-setup.md).  
Player ops (download, flash, config): [`ops/players/README.md`](../README.md).

## Authentication (CMS key — not client certificates)

Xibo players use **XMDS** with a shared **CMS Key** plus a per-display hardware key.
Arexibo is configured with `--host` / `--key` (see `stage-kiosk/files/mmek-arexibo-start`).
Recipe **1.0.10+** also passes `--display-id` and `--display-name` set to the kiosk
hostname, so a reflash of the same name reconnects the existing CMS display.

**Client certificates cannot replace the CMS key.** OAuth client credentials are for
the CMS REST API only. Use HTTPS to the CMS
(`https://server.kiosks.local.belize.savemarinemammals.com`); public Let's Encrypt
chains are trusted via Pi `ca-certificates`.

## What’s in the image

- Raspberry Pi OS Lite (pi-gen `stage0`–`stage2`) + custom `stage-kiosk`
- **Arexibo** pinned to **romoloman/arexibo 0.6.5-1** (mirrored GitHub Release; see
  `vendor/arexibo.manifest.yaml`). Not the older xiboplayer.org apt package (still
  0.4.1 on Debian trixie).
- Minimal X11 (`xinit` + openbox) for Qt rendering: Xorg as root (VT access), openbox as
  `kiosk`, Pi 5 KMS card selection, `Xwrapper` allowing non-console start
- **Tailscale** via `stage-kiosk/04-tailscale` (pkgs.tailscale.com Debian suite; joins on
  first-boot as `tag:mmek-players` via `TS_AUTHKEY`)
- `first-boot-kiosk.service` waits for D-Bus, reads `/boot/firmware/kiosk.conf` (CRLF-safe),
  sets hostname, waits for a network route created by `mmek-wifi-setup`, joins
  Tailscale, writes `/etc/mmek/arexibo.env`, optional `/etc/mmek/alert.env` from
  `ALERT_*`, enables display + player + layout watchdog + post-update health units, strips secrets
  from bootfs, then waits until the setup script releases the console before
  queueing those units with `systemctl start --no-block`. The service logs to
  `/var/log/mmek/first-boot-kiosk.log` and does not configure Wi-Fi or write setup
  text to the screen. After login, `/etc/profile.d/mmek-kiosk-setup.sh` offers
  automatic setup. Facility SSID and password are **not** stored in the image or
  in `kiosk.conf` — see
  [`../../networking/README.md`](../../networking/README.md#player-setup-on-first-boot)
- Unattended security upgrades with automatic reboot at **02:00** local
  (`America/Belize`); Arexibo remains apt-held
- HDMI locked to **1920×1080@60** for Glance & Match: firmware `hdmi_*` for the
  early console, plus KMS `video=HDMI-A-1:1920x1080@60D` and
  `video=HDMI-A-2:1920x1080@60D` on `cmdline.txt` (recipe **1.0.8+**).
  Recipe **1.0.14+** also adds `quiet`, `loglevel=3`, and `systemd.show_status=0`
  so boot and service status stay off the panel.
  `sudo mmek-hdmi-status` prints connector, mode, and EDID details
- SSH as `mmek`, **key only** when the `KIOSK_SSH_PUBKEY` secret is set (required for
  releases). How to connect: [Signing in to a kiosk](../README.md#signing-in-to-a-kiosk)
- `sudo` needs the `mmek` password, and asks again after **30 minutes** without use
  (recipe **1.0.6+**, set in `stage-kiosk/03-kiosk-system`)
- Login setup script `mmek-wifi-setup` owns Wi-Fi and the console; first boot
  logs only to `/var/log/mmek/first-boot-kiosk.log` (recipe **1.0.7+**). Setup
  uses a larger console font, keyboard confirm/back, a first-pass Wi-Fi scan
  with a hidden-SSID choice, and a cleared password retry. Enter accepts the
  default WLAN country `BZ` (recipe **1.0.8+**). Recipe **1.0.9+** keeps the
  tty1 login prompt free of leftover Trixie cloud-init lines and sizes the
  Wi-Fi menu to the console so a long scan scrolls in one dialog. After the
  country is accepted, setup shows that a Wi-Fi scan is underway, starts
  password entry masked, uses **F2** to show or hide the password on that
  screen, and never prints the password on the confirm summary. Recipe **1.0.10+**
  pins the Arexibo hardware key to the kiosk hostname so a reflash reconnects the
  existing CMS display. Recipe **1.0.11+** keeps first-boot setup on the same
  blue dialogs from the begin-setup question through player start, using wait
  popups for scan, connect, Tailscale/CMS, and player start. Recipe **1.0.12+**
  sends **No** or **Esc** on the Wi-Fi confirm summary back to the password or
  the network list. Recipe **1.0.13+** runs `mmek-layout-watchdog`: Arexibo 0.6.5
  hides every widget until the layout page finishes loading, and the main view
  has no hang watchdog, so a stalled Qt WebEngine load leaves a black panel.
  If `layout N initialized` is not followed by `page finished loading` for that
  layout within 25 seconds, the watchdog restarts `arexibo.service` (rate-limited).
  Recipe **1.0.14+** keeps systemd and kernel status off the HDMI console
  (`quiet`, `systemd.show_status=0`, and `ShowStatus=no`) so lines such as
  `[ OK ] Finished dpkg-db-backup.service` cannot paint over the setup dialogs.
  Setup logs `nmcli` and `raspi-config` output to `/var/log/mmek/wifi-setup.log`,
  watches the text console for stray status lines, and records any hits in
  `/var/log/mmek/console-artifacts.log`. `sudo mmek-console-artifacts` scans the
  current console. Mocked setup, watchdog, and console-artifact tests:
  `bash ops/players/image/tests/test_mmek_wifi_setup.sh`,
  `bash ops/players/image/tests/test_mmek_layout_watchdog.sh`, and
  `bash ops/players/image/tests/test_mmek_console_artifacts.sh`

CMS, Tailscale, and alert ingest credentials are **never** baked into the golden image.
See [`ops/runbooks/security-patching.md`](../../runbooks/security-patching.md).

### Arexibo pin and upgrade debt

| Pin | Source | Notes |
| --- | --- | --- |
| **0.6.5-1** (current) | [romoloman/arexibo](https://github.com/romoloman/arexibo) v0.6.5 | Validated on Trixie + system Qt **6.8.2**; XMR / Collect Now OK on soak. Main layout view has no hang watchdog (added in 0.6.7); recipe **1.0.13+** recovers stalled loads with `mmek-layout-watchdog`. |
| 0.6.6+ / 0.6.9 | same fork | Declares `libqt6*t64 (>= 6.10.2)`; Trixie has no installable Qt 6.10 stack → runtime symbol failures |
| 0.4.1-1 | xiboplayer.org Debian trixie | Older; hit collect-path panic on soak |

Revisit newer Arexibo only when Debian/RPi OS ships Qt ≥ 6.10, upstream ships a
Qt-6.8-linked arm64 `.deb`, or we deliberately vendor a Qt 6.10 SDK (high cost).
The image install pulls Trixie Qt 6.8 WebEngine + pulseaudio packages first,
then rewrites the 0.6.5 `.deb` Depends (`libqt6gui6t64` / `libqt6widgets6t64` →
non-t64 Trixie names) before `dpkg -i` so apt stays consistent for later stages
(Tailscale, export-image). `apt-mark hold arexibo` keeps the pin from drifting.

Kiosk image text files under `stage-kiosk/` must stay LF. Windows `core.autocrlf`
must not rewrite `xinitrc`, `Xwrapper.config`, systemd units, `mmek-wifi-setup`,
or the other files copied into the golden image. `.gitattributes` sets those
paths to `text eol=lf`.

## Download and flash

Full Linux commands (Release vs soak artifact, `sha256sum`, `xzcat | dd`, boot
partition `kiosk.conf`): [`ops/players/README.md`](../README.md).

The card scripts scan the verified `.img.xz` before erase/flash and refuse an image
whose rootfs copies of those kiosk files contain CR. Do not flash an image that
fails that scan. Existing published images stay bad until a new image is built from
the corrected sources.

Scripted install from Windows 11 or Linux: [`install-player.md`](../../runbooks/install-player.md).
Publish a permanent release: [`release-player-image.md`](../../runbooks/release-player-image.md).

## Per-kiosk config (local only)

Generate on a trusted workstation — never via GitHub Actions inputs/artifacts:

```bash
export CMS_KEY='…'      # do not commit
export TS_AUTHKEY='…'   # tag:mmek-players; do not commit
python3 ops/players/image/generate_kiosk_config.py \
  --location lobby --unit 01 \
  --cms-url https://server.kiosks.local.belize.savemarinemammals.com \
  --cms-key "$CMS_KEY" \
  --ts-authkey "$TS_AUTHKEY" \
  --image-version "$IMAGE_VERSION" \
  --out-dir /tmp/kiosk-configs
```

Set `IMAGE_VERSION` to the flashed image’s `recipe_version` from `build-info.txt`
(or the `player-image-v*` tag suffix for Releases)—not only the in-repo base
`VERSION` file, which is the lineage prefix for soak builds.

Copy `kiosk.conf` to the **root of the FAT boot volume** (next to `config.txt`;
not a nested `bootfs/` folder). On the Pi that is `/boot/firmware/kiosk.conf`.

## Build notes (CI)

- Runner: `ubuntu-24.04-arm` (native arm64). Private orgs need ARM runner entitlement.
- Action: [`usimd/pi-gen-action`](https://github.com/usimd/pi-gen-action) with
  `pi-gen-version: arm64`, stages `stage0 stage1 stage2` + this `stage-kiosk`.
- Set both of these repo secrets before building any image for a real kiosk:
  - `KIOSK_SSH_PUBKEY`: the public key allowed to sign in as `mmek`. It also turns off
    SSH passwords. Without it, soak builds allow SSH passwords and release builds fail.
  - `KIOSK_USER_PASSWORD`: the `mmek` password, needed for `sudo` and keyboard sign-in.
    Without it, the build uses a random password that nobody can retrieve, so `sudo`
    cannot be used on that kiosk.
- Arexibo is installed from a **mirrored** arm64 `.deb` (GitHub Release tag
  `deps-arexibo-*`, see `vendor/arexibo.manifest.yaml`). Upstream
  `dl.xiboplayer.org` returns Cloudflare **403** to GitHub-hosted runners; the
  mirrored pin is romoloman 0.6.5, not xiboplayer.org’s apt version.
  Optional `AREXIBO_VERSION` input must match the mirrored version or the build fails.

If the arm64 Arexibo package is unavailable for the Pi OS release, the stage **fails**
(no silent unsigned binary fallback).

## Local pi-gen (optional)

Requires a Debian/Ubuntu host (or Docker) with pi-gen `arm64` branch. Prefer CI.
See the Player image workflow for the exact stage list and compression settings.
