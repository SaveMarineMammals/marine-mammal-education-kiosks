# Runbook: install the player on a new Raspberry Pi

Choose the runbook for the computer that has the **microSD card reader**:

| Your computer | Runbook | Card script | Check script |
| --- | --- | --- | --- |
| **Windows 11** | [`install-player-windows.md`](install-player-windows.md) | [`prepare-kiosk-card.ps1`](../players/scripts/prepare-kiosk-card.ps1) | [`check-kiosk.ps1`](../players/scripts/check-kiosk.ps1) |
| **Linux** | [`install-player-linux.md`](install-player-linux.md) | [`prepare-kiosk-card.sh`](../players/scripts/prepare-kiosk-card.sh) | [`check-kiosk.sh`](../players/scripts/check-kiosk.sh) |

**Using WSL?** Follow the Windows runbook. WSL cannot see card readers. On Windows,
the card script uses WSL only to scan the downloaded image for LF-only kiosk files.

Both runbooks have the same steps in the same order, and both scripts ask the same
questions. Option names match too: `-DryRun` on Windows is `--dry-run` on Linux.

1. Gather what you need
2. Install the tools
3. Flash the card
4. Start the Pi and connect Wi-Fi
5. Authorize it in CMS
6. Check it

## Related

- [`reflash-kiosk.md`](reflash-kiosk.md): reflash an existing Pi and keep its name
- [`replace-pi.md`](replace-pi.md): replace a failed Pi
- [`release-player-image.md`](release-player-image.md): publish an approved image
