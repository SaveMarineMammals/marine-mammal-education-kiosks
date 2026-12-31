#!/usr/bin/env python3
"""Unit tests for tailscale_devices hostname matching and lookup fallbacks."""
from __future__ import annotations

import os
import unittest
from unittest import mock

import tailscale_devices as td


class HostnameMatchTests(unittest.TestCase):
    def test_exact_and_suffix(self) -> None:
        self.assertTrue(td.hostname_matches("kiosk-lobby-01", "kiosk-lobby-01"))
        self.assertTrue(td.hostname_matches("kiosk-lobby-01.tailnet.ts.net.", "kiosk-lobby-01"))
        self.assertTrue(td.hostname_matches("kiosk-lobby-01-1", "kiosk-lobby-01"))
        self.assertFalse(td.hostname_matches("kiosk-lobby-02", "kiosk-lobby-01"))
        self.assertFalse(td.hostname_matches("kiosk-server", "kiosk-lobby-01"))


class LookupTests(unittest.TestCase):
    def test_api_matches_player_tag_only(self) -> None:
        devices = [
            {
                "id": "1",
                "hostname": "kiosk-lobby-01",
                "name": "kiosk-lobby-01.example.ts.net",
                "tags": ["tag:mmek-players"],
                "lastSeen": "2026-12-31T00:00:00Z",
            },
            {
                "id": "2",
                "hostname": "kiosk-server",
                "name": "kiosk-server.example.ts.net",
                "tags": ["tag:mmek-cms"],
            },
        ]
        with mock.patch.dict(os.environ, {"TAILSCALE_API_KEY": "tskey-api-test"}, clear=False):
            with mock.patch.object(td, "list_api_devices", return_value=devices):
                result = td.lookup("kiosk-lobby-01")
        self.assertTrue(result["available"])
        self.assertEqual(result["source"], "api")
        self.assertEqual(len(result["matches"]), 1)
        self.assertEqual(result["matches"][0]["id"], "1")

    def test_cli_used_when_api_key_missing(self) -> None:
        peers = [
            {"HostName": "kiosk-lobby-01", "DNSName": "kiosk-lobby-01.example.ts.net.", "ID": "n1"},
        ]
        env = os.environ.copy()
        env.pop("TAILSCALE_API_KEY", None)
        with mock.patch.dict(os.environ, env, clear=True):
            with mock.patch.object(td, "list_cli_devices", return_value=peers):
                result = td.lookup("kiosk-lobby-01")
        self.assertTrue(result["available"])
        self.assertEqual(result["source"], "cli")
        self.assertEqual(result["matches"][0]["hostname"], "kiosk-lobby-01")

    def test_unavailable_does_not_raise(self) -> None:
        env = os.environ.copy()
        env.pop("TAILSCALE_API_KEY", None)
        with mock.patch.dict(os.environ, env, clear=True):
            with mock.patch.object(td, "list_cli_devices", side_effect=FileNotFoundError):
                result = td.lookup("kiosk-lobby-01")
        self.assertFalse(result["available"])
        self.assertEqual(result["matches"], [])

    def test_delete_requires_api_key(self) -> None:
        env = os.environ.copy()
        env.pop("TAILSCALE_API_KEY", None)
        with mock.patch.dict(os.environ, env, clear=True):
            result = td.delete_matches("kiosk-lobby-01")
        self.assertFalse(result["ok"])


if __name__ == "__main__":
    unittest.main()
