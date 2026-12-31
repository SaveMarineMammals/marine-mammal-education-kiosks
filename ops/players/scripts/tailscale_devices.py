#!/usr/bin/env python3
"""Look up or delete Tailscale machines that match a kiosk hostname.

Used by prepare-kiosk-card scripts. Never prints TAILSCALE_API_KEY.
Lookup failures are reported in JSON and exit 0 so flashing can continue.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.error
import urllib.request
from typing import Any

API_BASE = "https://api.tailscale.com/api/v2"
PLAYER_TAG = "tag:mmek-players"
CMS_TAG = "tag:mmek-cms"
API_TIMEOUT = 15
CLI_TIMEOUT = 8
HOSTNAME_RE = re.compile(r"^kiosk-[a-z0-9-]+-[0-9]{2,3}$")


def _short_name(value: str) -> str:
    text = (value or "").strip().rstrip(".").lower()
    if not text:
        return ""
    return text.split(".", 1)[0]


def hostname_matches(candidate: str, kiosk_name: str) -> bool:
    short = _short_name(candidate)
    if not short:
        return False
    if short == kiosk_name:
        return True
    return bool(re.fullmatch(re.escape(kiosk_name) + r"-[0-9]+", short))


def _tags_of(device: dict[str, Any]) -> list[str]:
    tags = device.get("tags")
    if tags is None:
        tags = device.get("Tags")
    if not tags:
        return []
    return [str(tag) for tag in tags]


def _is_cms(device: dict[str, Any]) -> bool:
    return CMS_TAG in _tags_of(device)


def _is_player(device: dict[str, Any], *, require_tag: bool) -> bool:
    if _is_cms(device):
        return False
    tags = _tags_of(device)
    if require_tag:
        return PLAYER_TAG in tags
    if tags and PLAYER_TAG not in tags:
        return False
    return True


def _device_names(device: dict[str, Any]) -> list[str]:
    values = [
        str(device.get("hostname") or ""),
        str(device.get("Hostname") or ""),
        str(device.get("HostName") or ""),
        str(device.get("name") or ""),
        str(device.get("Name") or ""),
        str(device.get("DNSName") or ""),
    ]
    return [value for value in values if value]


def device_matches(device: dict[str, Any], kiosk_name: str) -> bool:
    return any(hostname_matches(name, kiosk_name) for name in _device_names(device))


def _match_record(device: dict[str, Any], *, source: str) -> dict[str, Any]:
    hostname = (
        str(device.get("hostname") or "")
        or str(device.get("HostName") or "")
        or _short_name(str(device.get("name") or device.get("DNSName") or ""))
    )
    device_id = device.get("id")
    if device_id is None:
        device_id = device.get("ID")
    last_seen = device.get("lastSeen") or device.get("LastSeen") or ""
    return {
        "id": "" if device_id is None else str(device_id),
        "hostname": hostname,
        "name": str(device.get("name") or device.get("DNSName") or hostname),
        "lastSeen": str(last_seen),
        "tags": _tags_of(device),
        "source": source,
    }


def _api_request(method: str, path: str, api_key: str) -> Any:
    request = urllib.request.Request(
        f"{API_BASE}{path}",
        method=method,
        headers={
            "Authorization": f"Bearer {api_key}",
            "Accept": "application/json",
        },
    )
    with urllib.request.urlopen(request, timeout=API_TIMEOUT) as response:
        body = response.read()
    if not body:
        return None
    return json.loads(body.decode("utf-8"))


def list_api_devices(api_key: str) -> list[dict[str, Any]]:
    payload = _api_request("GET", "/tailnet/-/devices", api_key)
    devices = payload.get("devices") if isinstance(payload, dict) else payload
    if not isinstance(devices, list):
        raise RuntimeError("Tailscale API device list was not a list")
    return [device for device in devices if isinstance(device, dict)]


def find_tailscale_cli() -> str | None:
    found = shutil.which("tailscale")
    if found:
        return found
    if os.name == "nt":
        for candidate in (
            os.path.join(os.environ.get("ProgramFiles", r"C:\Program Files"), "Tailscale", "tailscale.exe"),
            os.path.join(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)"), "Tailscale", "tailscale.exe"),
        ):
            if os.path.isfile(candidate):
                return candidate
    return None


def list_cli_devices() -> list[dict[str, Any]]:
    binary = find_tailscale_cli()
    if not binary:
        raise FileNotFoundError("tailscale CLI not found")
    completed = subprocess.run(
        [binary, "status", "--json"],
        check=False,
        capture_output=True,
        text=True,
        timeout=CLI_TIMEOUT,
    )
    if completed.returncode != 0:
        raise RuntimeError("tailscale status failed")
    payload = json.loads(completed.stdout or "{}")
    devices: list[dict[str, Any]] = []
    self_device = payload.get("Self")
    if isinstance(self_device, dict):
        devices.append(self_device)
    peers = payload.get("Peer") or {}
    if isinstance(peers, dict):
        devices.extend(peer for peer in peers.values() if isinstance(peer, dict))
    return devices


def lookup(kiosk_name: str) -> dict[str, Any]:
    api_key = (os.environ.get("TAILSCALE_API_KEY") or "").strip()
    errors: list[str] = []

    if api_key:
        try:
            matches = [
                _match_record(device, source="api")
                for device in list_api_devices(api_key)
                if device_matches(device, kiosk_name) and _is_player(device, require_tag=True)
            ]
            return {"available": True, "source": "api", "matches": matches, "error": ""}
        except (urllib.error.URLError, urllib.error.HTTPError, TimeoutError, RuntimeError, json.JSONDecodeError, OSError) as exc:
            errors.append(f"api: {exc.__class__.__name__}")

    try:
        matches = [
            _match_record(device, source="cli")
            for device in list_cli_devices()
            if device_matches(device, kiosk_name) and _is_player(device, require_tag=False)
        ]
        return {"available": True, "source": "cli", "matches": matches, "error": ""}
    except (FileNotFoundError, subprocess.TimeoutExpired, RuntimeError, json.JSONDecodeError, OSError) as exc:
        errors.append(f"cli: {exc.__class__.__name__}")

    return {
        "available": False,
        "source": "none",
        "matches": [],
        "error": "; ".join(errors) or "Tailscale lookup unavailable",
    }


def delete_matches(kiosk_name: str) -> dict[str, Any]:
    api_key = (os.environ.get("TAILSCALE_API_KEY") or "").strip()
    if not api_key:
        return {"ok": False, "deleted": [], "error": "TAILSCALE_API_KEY is not set"}
    try:
        devices = list_api_devices(api_key)
    except (urllib.error.URLError, urllib.error.HTTPError, TimeoutError, RuntimeError, json.JSONDecodeError, OSError) as exc:
        return {"ok": False, "deleted": [], "error": f"api list failed: {exc.__class__.__name__}"}

    deleted: list[str] = []
    for device in devices:
        if not (device_matches(device, kiosk_name) and _is_player(device, require_tag=True)):
            continue
        device_id = device.get("id")
        if device_id is None:
            continue
        try:
            _api_request("DELETE", f"/device/{device_id}", api_key)
        except (urllib.error.URLError, urllib.error.HTTPError, TimeoutError, RuntimeError, OSError) as exc:
            return {
                "ok": False,
                "deleted": deleted,
                "error": f"api delete failed: {exc.__class__.__name__}",
            }
        deleted.append(str(device.get("hostname") or device.get("name") or device_id))
    return {"ok": True, "deleted": deleted, "error": ""}


def _validate_hostname(value: str) -> str:
    name = value.strip().lower()
    if not HOSTNAME_RE.match(name):
        raise argparse.ArgumentTypeError("hostname must look like kiosk-lobby-01")
    return name


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    lookup_parser = sub.add_parser("lookup", help="Find matching Tailscale machines")
    lookup_parser.add_argument("--hostname", required=True, type=_validate_hostname)

    delete_parser = sub.add_parser("delete", help="Delete matching player machines")
    delete_parser.add_argument("--hostname", required=True, type=_validate_hostname)

    args = parser.parse_args(argv)
    if args.command == "lookup":
        json.dump(lookup(args.hostname), sys.stdout)
        sys.stdout.write("\n")
        return 0
    result = delete_matches(args.hostname)
    json.dump(result, sys.stdout)
    sys.stdout.write("\n")
    return 0 if result.get("ok") else 2


if __name__ == "__main__":
    sys.exit(main())
