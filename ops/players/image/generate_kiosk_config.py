#!/usr/bin/env python3
"""Generate per-kiosk first-boot configuration artifacts.

For local operators only — do not run in CI or pass CMS_KEY / TS_AUTHKEY through
Actions. Does not print secrets to stdout.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import sys
import zipfile
from pathlib import Path

LOCATION_RE = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
UNIT_RE = re.compile(r"^\d{1,3}$")


def _pad_unit(unit: str) -> str:
    n = int(unit)
    if n < 0 or n > 999:
        raise ValueError("unit must be 0–999")
    return f"{n:02d}" if n < 100 else f"{n:03d}"


def _hostname(location: str, unit: str) -> str:
    if not LOCATION_RE.match(location):
        raise ValueError(
            f"invalid location {location!r}: use kebab-case ASCII (e.g. lobby, classroom-a)"
        )
    padded = _pad_unit(unit)
    if not UNIT_RE.match(unit.strip()) and not padded:
        raise ValueError(f"invalid unit {unit!r}")
    return f"kiosk-{location}-{padded}"


def _validate_cms_url(url: str) -> str:
    url = url.strip().rstrip("/")
    if not (url.startswith("https://") or url.startswith("http://")):
        raise ValueError("cms_url must start with https:// or http://")
    return url


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    h.update(path.read_bytes())
    return h.hexdigest()


def build_conf(
    *,
    location: str,
    unit: str,
    cms_url: str,
    cms_key: str,
    ts_authkey: str,
    display_group: str | None,
    alert_lambda_url: str = "",
    alert_ingest_token: str = "",
) -> tuple[str, str, str, str]:
    """Validate settings; return (kiosk.conf text, hostname, CMS URL, display group)."""
    if not cms_key.strip():
        raise ValueError("cms_key must be non-empty")
    if not ts_authkey.strip():
        raise ValueError("ts_authkey must be non-empty (tag:mmek-players Tailscale auth key)")

    alert_url = alert_lambda_url.strip()
    alert_token = alert_ingest_token.strip()
    if bool(alert_url) != bool(alert_token):
        raise ValueError("alert_lambda_url and alert_ingest_token must be set together")

    host = _hostname(location.strip().lower(), unit.strip())
    url = _validate_cms_url(cms_url)
    group = (display_group or location).strip().lower()
    if not LOCATION_RE.match(group):
        raise ValueError(f"invalid display_group {group!r}")

    conf_lines = [
        f"HOSTNAME={host}",
        f"CMS_URL={url}",
        f"CMS_KEY={cms_key.strip()}",
        f"TS_AUTHKEY={ts_authkey.strip()}",
        f"DISPLAY_GROUP={group}",
    ]
    if alert_url and alert_token:
        conf_lines.extend(
            [
                f"ALERT_LAMBDA_URL={alert_url}",
                f"ALERT_INGEST_TOKEN={alert_token}",
            ]
        )
    conf_lines.append("")
    return "\n".join(conf_lines), host, url, group


def write_conf(path: Path, text: str) -> None:
    # Always LF: first boot on the Pi keeps a trailing CR as part of each value.
    path.write_text(text, encoding="utf-8", newline="\n")


def generate(
    *,
    location: str,
    unit: str,
    cms_url: str,
    cms_key: str,
    ts_authkey: str,
    display_group: str | None,
    image_version: str,
    out_dir: Path,
    alert_lambda_url: str = "",
    alert_ingest_token: str = "",
) -> Path:
    conf_text, host, url, group = build_conf(
        location=location,
        unit=unit,
        cms_url=cms_url,
        cms_key=cms_key,
        ts_authkey=ts_authkey,
        display_group=display_group,
        alert_lambda_url=alert_lambda_url,
        alert_ingest_token=alert_ingest_token,
    )

    bundle = out_dir / host
    bundle.mkdir(parents=True, exist_ok=True)

    write_conf(bundle / "kiosk.conf", conf_text)

    inventory = bundle / "inventory.env"
    inventory.write_text(
        "\n".join(
            [
                f"HOSTNAME={host}",
                f"CMS_URL={url}",
                f"DISPLAY_GROUP={group}",
                f"IMAGE_VERSION={image_version}",
                "",
            ]
        ),
        encoding="utf-8",
    )

    deploy = bundle / "DEPLOY.md"
    deploy.write_text(
        "\n".join(
            [
                f"# Deploy {host}",
                "",
                "Full download / flash / config steps: `ops/players/README.md`.",
                "",
                "## 1. Flash golden image",
                "",
                f"- Download approved Release **player-image-v{image_version}** "
                "(or a matching soak artifact) via `gh release download` / `gh run download`.",
                "- Verify: `sha256sum -c sha256sums.txt`",
                "- Flash (confirm device with `lsblk` first):",
                "",
                "```bash",
                f"xzcat mmek-kiosk-{image_version}.img.xz | sudo dd of=/dev/sdX bs=4M status=progress conv=fsync",
                "```",
                "",
                "## 2. Copy first-boot config",
                "",
                "There is no nested `bootfs` folder. Copy this folder's `kiosk.conf` to the",
                "**root of the SD card's FAT boot volume** (same folder as `config.txt`).",
                "On the running Pi that path is `/boot/firmware/kiosk.conf`.",
                "",
                "```bash",
                "# Linux: BOOT=/media/$USER/bootfs  (confirm config.txt is there)",
                "# WSL:   sudo mount -t drvfs D: /mnt/d   # drive letter with config.txt",
                "cp kiosk.conf \"$BOOT/kiosk.conf\"",
                "```",
                "",
                "## 3. Network",
                "",
                f"- After Wi-Fi is connected, create a DHCP reservation for this Pi's "
                f"**wlan0** MAC → hostname `{host}`.",
                "- First-boot joins Tailscale as `tag:mmek-players` (see "
                "`ops/runbooks/facility-tailscale.md`). XMDS uses the CMS hostname via "
                "Tailscale split DNS. The player underlay is facility Wi-Fi.",
                "",
                "## 4. Power on, connect Wi-Fi, and authorize",
                "",
                "1. Boot the kiosk with a USB keyboard. Sign in as `mmek`.",
                "2. Set WLAN country `BZ`, unblock Wi-Fi, and join the facility SSID "
                "(see `ops/runbooks/install-player.md`).",
                "3. If first-boot stopped without a network route: "
                "`sudo systemctl start first-boot-kiosk`.",
                "4. In Xibo CMS → Displays: authorize the new display.",
                f"5. Assign display group **`{group}`** (location/role, not exhibit name).",
                "6. Set display profile to **1920×1080** landscape.",
                "",
                "## Authentication note",
                "",
                "Players authenticate to XMDS with the shared **CMS Key** (in `kiosk.conf`) "
                "plus a per-display hardware key. Client certificates cannot replace the CMS key. "
                "Tailscale uses a separate **TS_AUTHKEY** (`tag:mmek-players`). "
                "Optional **ALERT_*** keys configure permanent-failure SMS/email via the "
                "admin-alert Lambda (see `ops/runbooks/security-patching.md`). "
                "Never upload CMS_KEY, TS_AUTHKEY, ALERT_INGEST_TOKEN, or this bundle to "
                "GitHub Actions.",
                "",
                "## 5. Verify",
                "",
                "```bash",
                f"bash ops/scripts/bootstrap-check.sh {host}",
                "```",
                "",
            ]
        ),
        encoding="utf-8",
    )

    # Checksums for non-secret files only (kiosk.conf contains CMS_KEY — hash still OK for integrity)
    sums = bundle / "sha256sums.txt"
    lines = []
    for name in ("kiosk.conf", "inventory.env", "DEPLOY.md"):
        p = bundle / name
        lines.append(f"{_sha256_file(p)}  {name}")
    sums.write_text("\n".join(lines) + "\n", encoding="utf-8")

    zip_path = out_dir / f"{host}-config.zip"
    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for path in bundle.iterdir():
            if path.is_file():
                zf.write(path, arcname=f"{host}/{path.name}")

    return zip_path


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--location", required=True, help="kebab-case location (e.g. lobby)")
    parser.add_argument("--unit", required=True, help="unit number (e.g. 01)")
    parser.add_argument("--cms-url", required=True, help="Xibo CMS base URL")
    parser.add_argument(
        "--cms-key",
        default=os.environ.get("CMS_KEY", ""),
        help="Xibo CMS key (default: CMS_KEY environment variable; not printed)",
    )
    parser.add_argument(
        "--ts-authkey",
        default=os.environ.get("TS_AUTHKEY", ""),
        help="Tailscale auth key tagged tag:mmek-players "
        "(default: TS_AUTHKEY environment variable; not printed)",
    )
    parser.add_argument(
        "--display-group",
        default="",
        help="Xibo display group (default: same as location)",
    )
    parser.add_argument(
        "--image-version",
        default="1.0.0",
        help="Golden image recipe version to reference in DEPLOY.md",
    )
    parser.add_argument(
        "--out-dir",
        type=Path,
        default=Path("kiosk-configs"),
        help="Output directory for bundle + zip",
    )
    parser.add_argument(
        "--alert-lambda-url",
        default="",
        help="Optional admin-alert Function URL (with --alert-ingest-token)",
    )
    parser.add_argument(
        "--alert-ingest-token",
        default="",
        help="Optional bearer token for admin-alert Lambda (default: ALERT_INGEST_TOKEN "
        "environment variable when --alert-lambda-url is set; not printed)",
    )
    output = parser.add_mutually_exclusive_group()
    output.add_argument(
        "--conf-only",
        type=Path,
        metavar="PATH",
        help="Write only kiosk.conf to PATH (no bundle or zip)",
    )
    output.add_argument(
        "--validate-only",
        action="store_true",
        help="Check the settings and write nothing",
    )
    args = parser.parse_args(argv)

    alert_token = args.alert_ingest_token
    if args.alert_lambda_url and not alert_token:
        alert_token = os.environ.get("ALERT_INGEST_TOKEN", "")

    settings = {
        "location": args.location,
        "unit": args.unit,
        "cms_url": args.cms_url,
        "cms_key": args.cms_key,
        "ts_authkey": args.ts_authkey,
        "display_group": args.display_group or None,
        "alert_lambda_url": args.alert_lambda_url,
        "alert_ingest_token": alert_token,
    }

    try:
        if args.validate_only or args.conf_only:
            conf_text, host, _, _ = build_conf(**settings)
            if args.validate_only:
                print(f"ok {host}")
            else:
                write_conf(args.conf_only, conf_text)
                print(f"wrote {args.conf_only}")
            return 0
        zip_path = generate(
            **settings,
            image_version=args.image_version.strip() or "1.0.0",
            out_dir=args.out_dir,
        )
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2

    # Never print cms_key / ts_authkey; only paths.
    print(f"wrote {zip_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
