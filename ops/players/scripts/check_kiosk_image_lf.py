#!/usr/bin/env python3
"""Refuse a kiosk image whose rootfs text files contain CR bytes.

Reads the downloaded .img or .img.xz. Does not mount a card reader.
"""
from __future__ import annotations

import argparse
import lzma
import os
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

# Paths that already broke first boot, plus the other kiosk text files copied
# into the golden image by stage-kiosk/02-kiosk-files.
REQUIRED_PATHS = (
    "/etc/mmek/xinitrc",
    "/home/kiosk/.xinitrc",
    "/etc/X11/Xwrapper.config",
    "/etc/X11/xorg.conf.d/99-mmek-fbdev-ignore.conf",
    "/etc/systemd/system/first-boot-kiosk.service",
    "/etc/systemd/system/mmek-kiosk-display.service",
    "/etc/systemd/system/arexibo.service",
    "/etc/systemd/system/mmek-hdmi-status.service",
    "/etc/mmek/kiosk.conf.example",
)
OPTIONAL_PATHS = (
    "/usr/local/sbin/first-boot-kiosk.sh",
    "/usr/local/sbin/mmek-wifi-setup",
    "/usr/local/sbin/mmek-kiosk-console-status",
    "/usr/local/sbin/mmek-arexibo-start",
    "/usr/local/sbin/mmek-select-kms-card.sh",
    "/usr/local/sbin/mmek-admin-alert",
    "/usr/local/sbin/mmek-post-update-health",
    "/usr/local/sbin/mmek-hdmi-status",
    "/usr/local/sbin/mmek-layout-watchdog",
    "/usr/local/sbin/mmek-quiet-console",
    "/usr/local/sbin/mmek-console-artifacts",
    "/etc/systemd/system/mmek-quiet-console.service",
    "/etc/systemd/system.conf.d/10-mmek-quiet-console.conf",
    "/etc/systemd/system/mmek-layout-watchdog.service",
    "/etc/systemd/system/mmek-post-update-health.service",
    "/etc/systemd/system/mmek-hdmi-status.service",
    "/etc/systemd/system/mmek-admin-alert@.service",
    "/etc/issue",
    "/etc/profile.d/mmek-kiosk-setup.sh",
    "/etc/mmek/image-recipe-version",
)

SECTOR = 512
LINUX_PART_TYPES = {0x83}
GPT_LINUX = "0fc63daf-8483-4772-8e79-3d69d8477de4"


def die(message: str, code: int = 1) -> None:
    print(message, file=sys.stderr)
    raise SystemExit(code)


def find_debugfs() -> str:
    for candidate in ("debugfs", "/usr/sbin/debugfs", "/sbin/debugfs"):
        path = shutil.which(candidate) if os.sep not in candidate else candidate
        if path and Path(path).exists():
            return path
    die("debugfs was not found. Install e2fsprogs, then run the card script again.")


def decompress_if_needed(image: Path, work: Path) -> Path:
    if image.suffixes[-2:] == [".img", ".xz"] or image.name.endswith(".img.xz"):
        raw = work / "kiosk.img"
        with lzma.open(image, "rb") as src, raw.open("wb") as dst:
            shutil.copyfileobj(src, dst, length=1024 * 1024)
        return raw
    return image


def read_at(path: Path, offset: int, size: int) -> bytes:
    with path.open("rb") as fh:
        fh.seek(offset)
        data = fh.read(size)
    if len(data) != size:
        die(f"Could not read {size} bytes at offset {offset} from {path.name}.")
    return data


def linux_partition_offset(image: Path) -> int:
    mbr = read_at(image, 0, 512)
    if mbr[510:512] != b"\x55\xaa":
        die(f"{image.name} is not a partitioned disk image.")
    # Protective MBR: parse GPT for a Linux filesystem partition.
    if any(mbr[446 + i * 16 + 4] == 0xEE for i in range(4)):
        gpt = read_at(image, SECTOR, 512)
        if gpt[0:8] != b"EFI PART":
            die(f"{image.name} has a GPT protective MBR but no GPT header.")
        entry_lba = struct.unpack_from("<Q", gpt, 72)[0]
        entry_count = struct.unpack_from("<I", gpt, 80)[0]
        entry_size = struct.unpack_from("<I", gpt, 84)[0]
        table = read_at(image, entry_lba * SECTOR, entry_count * entry_size)
        for i in range(entry_count):
            entry = table[i * entry_size : (i + 1) * entry_size]
            type_guid = entry[0:16]
            # Mixed-endian GUID
            guid = (
                f"{int.from_bytes(type_guid[0:4], 'little'):08x}-"
                f"{int.from_bytes(type_guid[4:6], 'little'):04x}-"
                f"{int.from_bytes(type_guid[6:8], 'little'):04x}-"
                f"{type_guid[8:10].hex()}-"
                f"{type_guid[10:16].hex()}"
            )
            if guid == GPT_LINUX:
                first_lba = struct.unpack_from("<Q", entry, 32)[0]
                return first_lba * SECTOR
        die(f"{image.name} has no Linux filesystem partition.")
    for i in range(4):
        entry = mbr[446 + i * 16 : 446 + (i + 1) * 16]
        if entry[4] in LINUX_PART_TYPES:
            start_lba = struct.unpack_from("<I", entry, 8)[0]
            return start_lba * SECTOR
    die(f"{image.name} has no Linux filesystem partition.")


def debugfs_cat(debugfs: str, image: Path, offset: int, guest_path: str) -> bytes | None:
    spec = f"{image}?offset={offset}"
    proc = subprocess.run(
        [debugfs, "-c", "-R", f"cat {guest_path}", spec],
        check=False,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    err = proc.stderr.decode("utf-8", "replace")
    if proc.returncode != 0 or "File not found" in err or "Ext2 file not found" in err:
        return None
    return proc.stdout


def scan_image(image: Path) -> list[str]:
    debugfs = find_debugfs()
    problems: list[str] = []
    with tempfile.TemporaryDirectory(prefix="mmek-image-lf-") as tmp:
        raw = decompress_if_needed(image, Path(tmp))
        offset = linux_partition_offset(raw)
        for guest_path in REQUIRED_PATHS:
            data = debugfs_cat(debugfs, raw, offset, guest_path)
            if data is None:
                problems.append(f"{guest_path} (missing)")
            elif b"\r" in data:
                problems.append(f"{guest_path} (CRLF)")
        for guest_path in OPTIONAL_PATHS:
            data = debugfs_cat(debugfs, raw, offset, guest_path)
            if data is not None and b"\r" in data:
                problems.append(f"{guest_path} (CRLF)")
    return problems


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path, help="Path to .img or .img.xz")
    args = parser.parse_args()
    image = args.image.expanduser().resolve()
    if not image.is_file():
        die(f"Image not found: {image}")
    problems = scan_image(image)
    if problems:
        print("Kiosk image text files must be LF-only. Do not flash this image:", file=sys.stderr)
        for item in problems:
            print(f"  {item}", file=sys.stderr)
        return 1
    print(f"LF scan passed: {image.name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
