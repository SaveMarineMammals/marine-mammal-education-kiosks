# Runbook: replace a failed Raspberry Pi

1. Note the failed unit’s hostname, display group, CMS display name, and MAC.
2. Flash the same approved golden image (`player-image-v*` Release) — download,
   verify, and flash steps: [`ops/players/README.md`](../players/README.md).
   Steps 2 and 3 are one script on
   [Windows 11](install-player-windows.md) or [Linux](install-player-linux.md).
3. Generate a fresh config zip **locally** (never via GitHub Actions) using the
   **same** hostname fields (`location` / `unit`) and CMS URL/key:

   ```bash
   export CMS_KEY='…'        # do not commit
   export TS_AUTHKEY='…'     # tag:mmek-players; do not commit
   # IMAGE_VERSION = recipe_version from the flashed image's build-info.txt
   python3 ops/players/image/generate_kiosk_config.py \
     --location lobby --unit 01 \
     --cms-url https://server.kiosks.local.belize.savemarinemammals.com \
     --cms-key "$CMS_KEY" \
     --ts-authkey "$TS_AUTHKEY" \
     --image-version "$IMAGE_VERSION" \
     --out-dir /tmp/kiosk-configs
   ```

   Copy `kiosk.conf` from the zip bundle to the SD boot partition as `kiosk.conf`.
4. Prefer reusing the same hostname and DHCP reservation (update the new Pi **Wi-Fi**
   MAC in DHCP).
   MagicDNS name matches `HOSTNAME`; remove or disable the old Pi’s Tailscale
   node in the admin console if it still appears online.
5. Boot with a USB keyboard; join facility Wi-Fi
   ([commands](../networking/README.md#player-wi-fi-on-first-boot)); first-boot
   re-applies hostname, joins Tailscale, and writes Arexibo env.
6. In CMS: decommission the old display if needed; authorize the new one into the
   **same display group**.
7. Confirm schedules apply automatically via the display group (no per-exhibit rebinding).
8. Verify playback / reboot persistence, then check the Pi over SSH, using its Wi-Fi
   LAN IP address. This needs the kiosk SSH key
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

9. Update private inventory (MAC address).
