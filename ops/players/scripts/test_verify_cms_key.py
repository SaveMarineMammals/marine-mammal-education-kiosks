#!/usr/bin/env python3
"""Unit tests for CMS server-key verification."""
from __future__ import annotations

import io
import json
import os
import unittest
import urllib.error
from unittest import mock

import verify_cms_key as v


MISMATCH_XML = """<?xml version="1.0"?>
<soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/">
  <soap:Body>
    <soap:Fault>
      <faultstring>The Server key you entered does not match with the server key at this address</faultstring>
    </soap:Fault>
  </soap:Body>
</soap:Envelope>
"""

UNAUTH_XML = """<?xml version="1.0"?>
<soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/">
  <soap:Body>
    <soap:Fault>
      <faultstring>This Display is not authorised.</faultstring>
    </soap:Fault>
  </soap:Body>
</soap:Envelope>
"""


class ClassifyTests(unittest.TestCase):
    def test_mismatch_is_invalid(self) -> None:
        result = v.classify_response(500, MISMATCH_XML)
        self.assertEqual(result["status"], "invalid")

    def test_unknown_display_means_key_accepted(self) -> None:
        result = v.classify_response(500, UNAUTH_XML)
        self.assertEqual(result["status"], "ok")

    def test_html_is_unreachable(self) -> None:
        result = v.classify_response(200, "<html>login</html>")
        self.assertEqual(result["status"], "unreachable")


class VerifyTests(unittest.TestCase):
    def test_http_error_mismatch(self) -> None:
        error = urllib.error.HTTPError(
            "https://cms.example/xmds.php?v=5",
            500,
            "Server Error",
            hdrs=None,
            fp=io.BytesIO(MISMATCH_XML.encode()),
        )
        with mock.patch("urllib.request.urlopen", side_effect=error):
            result = v.verify("https://cms.example", "wrong-key")
        self.assertEqual(result["status"], "invalid")
        self.assertNotIn("wrong-key", json.dumps(result))

    def test_network_error_is_unreachable(self) -> None:
        with mock.patch(
            "urllib.request.urlopen",
            side_effect=urllib.error.URLError("timed out"),
        ):
            result = v.verify("https://cms.example", "secret-key")
        self.assertEqual(result["status"], "unreachable")
        self.assertNotIn("secret-key", json.dumps(result))


class CliTests(unittest.TestCase):
    def test_empty_key_exits_2(self) -> None:
        with mock.patch.dict(os.environ, {"CMS_KEY": ""}, clear=False):
            with mock.patch("sys.stdout", new=io.StringIO()) as stdout:
                code = v.main(["--cms-url", "https://cms.example"])
        self.assertEqual(code, 2)
        payload = json.loads(stdout.getvalue())
        self.assertEqual(payload["status"], "invalid")


if __name__ == "__main__":
    unittest.main()
