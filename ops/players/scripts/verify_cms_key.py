#!/usr/bin/env python3
"""Check a Xibo CMS server key without creating a display.

Used by prepare-kiosk-card scripts. Reads CMS_KEY from the environment and never
prints it. Exit codes: 0 accepted, 2 rejected, 3 CMS unreachable, 1 usage error.
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from typing import Any
from xml.sax.saxutils import escape

PROBE_HARDWARE_KEY = "mmek-cms-key-probe"
SOAP_TIMEOUT = 15
MISMATCH_MARK = "server key you entered does not match"


def _soap_body(server_key: str) -> bytes:
    key = escape(server_key, {'"': "&quot;", "'": "&apos;"})
    hardware = escape(PROBE_HARDWARE_KEY)
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<soapenv:Envelope xmlns:soapenv="http://schemas.xmlsoap.org/soap/envelope/" xmlns:x="urn:xmds.xibo.org.uk">
  <soapenv:Header/>
  <soapenv:Body>
    <x:RequiredFiles>
      <serverKey>{key}</serverKey>
      <hardwareKey>{hardware}</hardwareKey>
    </x:RequiredFiles>
  </soapenv:Body>
</soapenv:Envelope>
""".encode("utf-8")


def _fault_text(body: str) -> str:
    try:
        root = ET.fromstring(body)
    except ET.ParseError:
        return ""
    for element in root.iter():
        if element.tag.endswith("faultstring") and element.text:
            return element.text.strip()
    return ""


def classify_response(status: int, body: str) -> dict[str, str]:
    text = body or ""
    lowered = text.lower()
    fault = _fault_text(text)
    if MISMATCH_MARK in lowered:
        return {
            "status": "invalid",
            "detail": "CMS rejected the server key. Use the CMS key from Xibo Settings, not the kiosk password.",
        }
    looks_like_xmds = (
        "envelope" in lowered
        or "faultstring" in lowered
        or "requiredfiles" in lowered
        or "not authorised" in lowered
        or "not authorized" in lowered
    )
    if looks_like_xmds and status in (200, 500):
        return {"status": "ok", "detail": "CMS accepted the server key"}
    snippet = fault or text.strip().replace("\n", " ")[:120] or f"HTTP {status}"
    return {
        "status": "unreachable",
        "detail": f"CMS did not return an XMDS response ({snippet})",
    }


def verify(cms_url: str, cms_key: str, timeout: int = SOAP_TIMEOUT) -> dict[str, Any]:
    url = cms_url.strip().rstrip("/") + "/xmds.php?v=5"
    request = urllib.request.Request(
        url,
        data=_soap_body(cms_key),
        headers={
            "Content-Type": "text/xml; charset=utf-8",
            "SOAPAction": "RequiredFiles",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            body = response.read().decode("utf-8", "replace")
            result = classify_response(int(response.status), body)
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8", "replace")
        result = classify_response(int(exc.code), body)
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        reason = getattr(exc, "reason", exc)
        result = {
            "status": "unreachable",
            "detail": f"CMS could not be reached ({reason})",
        }
    result["cms_url"] = cms_url.strip().rstrip("/")
    return result


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cms-url", required=True, help="Xibo CMS base URL")
    args = parser.parse_args(argv)
    cms_key = os.environ.get("CMS_KEY", "").strip()
    if not cms_key:
        print(json.dumps({"status": "invalid", "detail": "CMS_KEY is empty"}))
        return 2
    result = verify(args.cms_url, cms_key)
    print(json.dumps(result))
    return {"ok": 0, "invalid": 2, "unreachable": 3}.get(result["status"], 1)


if __name__ == "__main__":
    raise SystemExit(main())
