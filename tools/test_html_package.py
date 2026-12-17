"""HTML package zip helper tests."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

import sync_media
from html_package import build_html_package, sha256_file


class HtmlPackageZipTests(unittest.TestCase):
    def test_prefer_zip_for_html_package_role(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            html = root / "app.html"
            z = root / "app.zip"
            html.write_text("<html></html>", encoding="utf-8")
            z.write_bytes(b"PK\x03\x04")
            asset = {"role": "html-package", "filename": "app.html"}
            self.assertEqual(sync_media._prefer_html_package_zip(html, asset), z)
            self.assertEqual(
                sync_media._prefer_html_package_zip(z, asset),
                z,
            )

    def test_build_marine_puzzle_zip_contains_index_and_assets(self) -> None:
        repo = Path(__file__).resolve().parents[1]
        exhibit = repo / "exhibits/marine-life-puzzle/media/assets"
        if not (exhibit / "puzzle-app.html").is_file():
            self.skipTest("marine-life-puzzle assets not present")
        from html_package import bundle_paths_for_marine_puzzle
        import zipfile

        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "puzzle-app.zip"
            build_html_package(
                exhibit / "puzzle-app.html",
                out_path=out,
                bundle=bundle_paths_for_marine_puzzle(exhibit),
            )
            with zipfile.ZipFile(out) as zf:
                names = set(zf.namelist())
            self.assertIn("index.html", names)
            self.assertIn("bg-board-full.jpg", names)
            self.assertGreater(out.stat().st_size, 1000)


if __name__ == "__main__":
    unittest.main()