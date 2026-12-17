#!/usr/bin/env python3
"""Build Xibo HTML Package (.zip) archives from loose HTML + sibling assets."""

from __future__ import annotations

import argparse
import hashlib
import zipfile
from pathlib import Path


def build_html_package(
    html_path: Path,
    *,
    out_path: Path | None = None,
    bundle: list[Path] | None = None,
) -> Path:
    """Write a zip with index.html plus bundled files (paths inside zip = basenames)."""
    html_path = html_path.resolve()
    if not html_path.is_file():
        raise FileNotFoundError(html_path)
    out = out_path or html_path.with_suffix(".zip")
    out = out.resolve()
    members = list(bundle or [])
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("index.html", html_path.read_text(encoding="utf-8"))
        for path in members:
            p = path.resolve()
            if not p.is_file():
                raise FileNotFoundError(p)
            zf.write(p, p.name)
    return out


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    h.update(path.read_bytes())
    return h.hexdigest()


def bundle_paths_for_marine_puzzle(assets_dir: Path) -> list[Path]:
    names = [
        "bg-board-full.jpg",
        "graphic-piece-coral-placed.png",
        "graphic-piece-seagrass-placed.png",
        "graphic-piece-mangrove-placed.png",
        "graphic-piece-reef-life-placed.png",
    ]
    return [assets_dir / n for n in names]


def bundle_paths_for_word_drag(assets_dir: Path) -> list[Path]:
    names = [
        "photo-habitat-coral.jpg",
        "photo-habitat-seagrass.jpg",
        "photo-habitat-mangrove.jpg",
        "graphic-piece-reef-life-placed.png",
    ]
    return [assets_dir / n for n in names]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--html",
        type=Path,
        default=Path("exhibits/marine-life-puzzle/media/assets/puzzle-app.html"),
        help="Source HTML entry file",
    )
    parser.add_argument(
        "--out",
        type=Path,
        default=None,
        help="Output .zip (default: same stem as --html)",
    )
    args = parser.parse_args(argv)
    assets_dir = args.html.parent
    stem = args.html.stem
    if stem == "puzzle-word-drag":
        bundle = bundle_paths_for_word_drag(assets_dir)
    else:
        bundle = bundle_paths_for_marine_puzzle(assets_dir)
    out = build_html_package(
        args.html,
        out_path=args.out,
        bundle=bundle,
    )
    digest = sha256_file(out)
    print(f"Wrote {out} ({out.stat().st_size} bytes) sha256={digest}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())