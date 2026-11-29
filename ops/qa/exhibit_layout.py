"""Build and publish multi-region Xibo layouts from exhibit timeline.yaml."""

from __future__ import annotations

import logging
from pathlib import Path
from typing import Any, Optional, Protocol

from pathutil import resolve_manifest_path

LOG = logging.getLogger("xibo_qa.exhibit_layout")

REPO_ROOT = Path(__file__).resolve().parents[2]
EXHIBITS_DIR = REPO_ROOT / "exhibits"

# layered-stills-loop region geometry
LAYERED_STILLS_REGIONS: dict[str, dict[str, int]] = {
    "background": {"left": 0, "top": 0, "width": 1920, "height": 1080, "zIndex": 0},
    "midground": {"left": 0, "top": 0, "width": 1920, "height": 1080, "zIndex": 1},
    "text": {"left": 160, "top": 720, "width": 1600, "height": 280, "zIndex": 2},
    "accent": {"left": 1580, "top": 40, "width": 280, "height": 280, "zIndex": 3},
}

# glance-and-match region geometry (Zone A / B art+copy / C)
# Hero is split so the habitat wash fills the pane (no letterboxing) while the
# ID still sits in a lower frame. Art and copy are separated by a clear gap;
# copy sits on an opaque scrim so pane art never shows through the bullets.
GLANCE_AND_MATCH_REGIONS: dict[str, dict[str, int]] = {
    "insights-bg": {"left": 800, "top": 0, "width": 1120, "height": 1080, "zIndex": 0},
    "hero-bg": {"left": 0, "top": 0, "width": 800, "height": 1080, "zIndex": 1},
    "hero-still": {"left": 40, "top": 300, "width": 720, "height": 740, "zIndex": 2},
    "hero-labels": {"left": 24, "top": 24, "width": 752, "height": 260, "zIndex": 3},
    "insights-art": {"left": 840, "top": 32, "width": 1040, "height": 440, "zIndex": 2},
    # Copy ends well above the ticker so the two text bands are not adjacent.
    "insights-copy": {"left": 840, "top": 500, "width": 1040, "height": 280, "zIndex": 3},
    "ticker": {"left": 800, "top": 940, "width": 1120, "height": 140, "zIndex": 4},
}

HTML_INTERACTIVE_REGIONS: dict[str, dict[str, int]] = {
    "html": {"left": 0, "top": 0, "width": 1920, "height": 1080, "zIndex": 0},
}

REEF_PUZZLE_INTERACTIVE_REGIONS: dict[str, dict[str, int]] = {
    "puzzle-board": {"left": 0, "top": 0, "width": 1920, "height": 1080, "zIndex": 0},
    "pic-coral": {"left": 120, "top": 130, "width": 380, "height": 380, "zIndex": 2},
    "pic-seagrass": {"left": 540, "top": 130, "width": 380, "height": 380, "zIndex": 2},
    "pic-mangrove": {"left": 960, "top": 130, "width": 380, "height": 380, "zIndex": 2},
    "pic-reef-life": {"left": 1380, "top": 130, "width": 380, "height": 380, "zIndex": 2},
    "label-coral": {"left": 120, "top": 520, "width": 380, "height": 72, "zIndex": 3},
    "label-seagrass": {"left": 540, "top": 520, "width": 380, "height": 72, "zIndex": 3},
    "label-mangrove": {"left": 960, "top": 520, "width": 380, "height": 72, "zIndex": 3},
    "label-reef-life": {"left": 1380, "top": 520, "width": 380, "height": 72, "zIndex": 3},
    "puzzle-title": {"left": 32, "top": 16, "width": 1200, "height": 100, "zIndex": 4},
    "puzzle-progress": {"left": 1580, "top": 24, "width": 300, "height": 72, "zIndex": 4},
    "btn-word-1": {"left": 120, "top": 640, "width": 380, "height": 120, "zIndex": 5},
    "btn-word-2": {"left": 540, "top": 640, "width": 380, "height": 120, "zIndex": 5},
    "btn-word-3": {"left": 960, "top": 640, "width": 380, "height": 120, "zIndex": 5},
    "btn-word-4": {"left": 1380, "top": 640, "width": 380, "height": 120, "zIndex": 5},
    "puzzle-hint": {"left": 120, "top": 800, "width": 1680, "height": 220, "zIndex": 4},
    "drop-coral": {"left": 120, "top": 130, "width": 380, "height": 380, "zIndex": 6},
    "drop-seagrass": {"left": 540, "top": 130, "width": 380, "height": 380, "zIndex": 6},
    "drop-mangrove": {"left": 960, "top": 130, "width": 380, "height": 380, "zIndex": 6},
    "drop-reef-life": {"left": 1380, "top": 130, "width": 380, "height": 380, "zIndex": 6},
}

REEF_PUZZLE_REGION_KEYS = frozenset(REEF_PUZZLE_INTERACTIVE_REGIONS)

# Optional Glance & Match overlays (ops touch demos). Native Interactive Button
# plus a sibling playlist that Next Widget advances on tap (no HTML package).
TOUCH_TOGGLE_REGION: dict[str, int] = {
    "left": 40,
    "top": 320,
    "width": 720,
    "height": 280,
    "zIndex": 5,
}
TOUCH_INFO_REGION: dict[str, int] = {
    "left": 40,
    "top": 620,
    "width": 720,
    "height": 240,
    "zIndex": 5,
}

# Fixed ticker band color (region background). Do not paint this on marquee HTML.
TICKER_BAND_BG = "#0A2A3A"
DEFAULT_GLANCE_HOLD_SECONDS = 3600


def layout_hold_seconds(timeline: dict[str, Any]) -> int:
    """CMS layout duration: hold static regions while insight cycles repeat."""
    cycle = max(1, int(timeline.get("durationSeconds") or 90))
    explicit = timeline.get("layoutHoldSeconds")
    if explicit is not None:
        return max(cycle, int(explicit))
    template = str(timeline.get("template") or "").strip()
    loop = timeline.get("loop")
    loop_on = loop is True or str(loop).strip().lower() in {
        "true",
        "1",
        "yes",
        "continuous",
    }
    if template == "glance-and-match" and loop_on:
        return max(cycle, DEFAULT_GLANCE_HOLD_SECONDS)
    return cycle


def _with_optional_touch_toggle(
    geometry: dict[str, dict[str, int]],
    region_names: set[str],
) -> dict[str, dict[str, int]]:
    if "touch-toggle" not in region_names and "touch-info" not in region_names:
        return geometry
    out = dict(geometry)
    if "touch-toggle" in region_names:
        out["touch-toggle"] = dict(TOUCH_TOGGLE_REGION)
    if "touch-info" in region_names:
        out["touch-info"] = dict(TOUCH_INFO_REGION)
    return out


def region_geometry_for_timeline(timeline: dict[str, Any]) -> dict[str, dict[str, int]]:
    """Pick CMS region geometry from timeline template / region names."""
    template = str(timeline.get("template") or "").strip()
    regions = timeline.get("regions") or {}
    region_names = set(regions.keys()) if isinstance(regions, dict) else set()
    glance_keys = {
        "hero",
        "hero-bg",
        "hero-still",
        "hero-labels",
        "insights",
        "insights-bg",
        "insights-art",
        "insights-copy",
        "ticker",
    }
    if template == "reef-puzzle-interactive" or region_names & REEF_PUZZLE_REGION_KEYS:
        return {
            k: v
            for k, v in REEF_PUZZLE_INTERACTIVE_REGIONS.items()
            if k in region_names
        }
    if template == "glance-and-match" or region_names & glance_keys:
        if "hero-bg" in region_names or "hero-still" in region_names:
            return _with_optional_touch_toggle(GLANCE_AND_MATCH_REGIONS, region_names)
        # Prefer split art/copy geometry; fall back to legacy single insights pane.
        if "insights-art" in region_names or "insights-copy" in region_names:
            # Legacy single hero region + split insights
            return _with_optional_touch_toggle(
                {
                    "insights-bg": GLANCE_AND_MATCH_REGIONS["insights-bg"],
                    "hero": {"left": 0, "top": 0, "width": 800, "height": 1080, "zIndex": 1},
                    "insights-art": GLANCE_AND_MATCH_REGIONS["insights-art"],
                    "insights-copy": GLANCE_AND_MATCH_REGIONS["insights-copy"],
                    "ticker": GLANCE_AND_MATCH_REGIONS["ticker"],
                },
                region_names,
            )
        legacy = {
            "hero": {"left": 0, "top": 0, "width": 800, "height": 1080, "zIndex": 1},
            "insights": {
                "left": 800,
                "top": 0,
                "width": 1120,
                "height": 900,
                "zIndex": 1,
            },
            "ticker": GLANCE_AND_MATCH_REGIONS["ticker"],
        }
        if "insights-bg" in region_names:
            legacy = {"insights-bg": GLANCE_AND_MATCH_REGIONS["insights-bg"], **legacy}
        return _with_optional_touch_toggle(legacy, region_names)
    if template == "html-interactive" or region_names == {"html"}:
        return HTML_INTERACTIVE_REGIONS
    return LAYERED_STILLS_REGIONS


class PipelineError(RuntimeError):
    """Fatal layout publish failure."""


class XiboLayoutClient(Protocol):
    def upload_media(self, file_path: Path, name: Optional[str] = None) -> int: ...

    def create_layout(self, name: str, width: int = 1920, height: int = 1080) -> dict[str, Any]: ...

    def resolve_draft_layout(self, published_layout_id: int) -> dict[str, Any]: ...

    def get_layout(
        self,
        *,
        layout_id: Optional[int] = None,
        parent_id: Optional[int] = None,
    ) -> Optional[dict[str, Any]]: ...

    def clear_regions(self, draft_layout_id: int) -> None: ...

    def edit_layout(
        self,
        layout_id: int,
        *,
        name: Optional[str] = None,
        duration: Optional[int] = None,
    ) -> dict[str, Any]: ...

    def add_region(
        self,
        layout_id: int,
        *,
        width: int = 1920,
        height: int = 1080,
        top: int = 0,
        left: int = 0,
        name: Optional[str] = None,
        z_index: Optional[int] = None,
    ) -> dict[str, Any]: ...

    def edit_region(
        self,
        region_id: int,
        *,
        width: Optional[int] = None,
        height: Optional[int] = None,
        top: Optional[int] = None,
        left: Optional[int] = None,
        z_index: Optional[int] = None,
        background_color: Optional[str] = None,
    ) -> dict[str, Any]: ...

    def _playlist_id_from_region(self, region: dict[str, Any]) -> Optional[int]: ...

    def _region_id(self, region: dict[str, Any]) -> Optional[int]: ...

    def assign_media_to_playlist(
        self,
        playlist_id: int,
        media_id: int,
        *,
        duration: int,
    ) -> Any: ...

    def add_spacer_widget(self, playlist_id: int, duration: int) -> int: ...

    def add_interactive_button_widget(
        self,
        playlist_id: int,
        label: str,
        duration: int,
    ) -> int: ...

    def add_layout_action(
        self,
        *,
        layout_id: int,
        action_type: str,
        target: str,
        trigger_type: str = "touch",
        source: str = "widget",
        source_id: Optional[int] = None,
        target_id: Optional[int] = None,
        widget_id: Optional[int] = None,
        layout_code: Optional[str] = None,
        trigger_code: Optional[str] = None,
    ) -> dict[str, Any]: ...

    def add_text_widget(
        self,
        playlist_id: int,
        text: str,
        duration: int,
        *,
        effect: str = "none",
    ) -> int: ...

    def publish_layout(self, layout_id: int) -> dict[str, Any]: ...


def load_yaml(path: Path) -> dict[str, Any]:
    try:
        import yaml
    except ImportError as exc:
        raise PipelineError(
            "PyYAML is required: pip install -r ops/qa/requirements.txt"
        ) from exc
    with path.open(encoding="utf-8") as fh:
        data = yaml.safe_load(fh)
    if not isinstance(data, dict):
        raise PipelineError(f"YAML root must be a mapping: {path}")
    return data


def timeline_path_for(slug: str) -> Path:
    return EXHIBITS_DIR / slug / "layouts" / "timeline.yaml"


def _local_paths_for_asset(exhibit_dir: Path, asset: dict[str, Any]) -> list[Path]:
    candidates: list[Path] = []
    uri = str(asset.get("uri") or "").strip()
    if uri:
        candidates.append(resolve_manifest_path(uri, root=REPO_ROOT))
    filename = str(asset.get("filename") or "").strip()
    if filename:
        candidates.append(exhibit_dir / "media" / "assets" / filename)
    preview = str(asset.get("preview") or "").strip()
    if preview:
        candidates.append(exhibit_dir / "media" / "previews" / preview)
    return candidates


def resolve_asset_upload_path(
    exhibit_dir: Path,
    asset: dict[str, Any],
    *,
    widget_type: str,
) -> Path:
    """Resolve a local file to upload. HTML packages prefer ``.zip`` (uploaded as ``.htz``)."""
    filename = str(asset.get("filename") or "").strip()
    uri = str(asset.get("uri") or "").strip()
    candidates: list[Path] = []

    if widget_type == "html-package":
        # Prefer zip/htz package; CMS upload renames zip → htz.
        for ext in (".zip", ".htz"):
            if filename.endswith(".zip") or filename.endswith(".htz"):
                stem = Path(filename).stem
                candidates.append(exhibit_dir / "media" / "assets" / f"{stem}{ext}")
            elif filename:
                stem = Path(filename).stem
                candidates.append(exhibit_dir / "media" / "assets" / f"{stem}{ext}")
        if uri:
            resolved = resolve_manifest_path(uri, root=REPO_ROOT)
            candidates.append(resolved)
            if resolved.suffix.lower() in {".zip", ".htz", ".html"}:
                candidates.append(resolved.with_suffix(".zip"))
                candidates.append(resolved.with_suffix(".htz"))
        asset_id = str(asset.get("id") or "").strip()
        if asset_id:
            candidates.append(exhibit_dir / "media" / "assets" / f"{asset_id}.zip")
            candidates.append(exhibit_dir / "media" / "assets" / f"{asset_id}.htz")
    else:
        candidates.extend(_local_paths_for_asset(exhibit_dir, asset))

    seen: set[str] = set()
    for path in candidates:
        key = str(path)
        if key in seen:
            continue
        seen.add(key)
        if path.is_file():
            return path

    raise PipelineError(
        f"No local upload file for asset id={asset.get('id')!r} type={widget_type} "
        f"(looked under {exhibit_dir / 'media' / 'assets'})"
    )


def collect_timeline_widgets(timeline: dict[str, Any]) -> list[tuple[str, dict[str, Any]]]:
    regions = timeline.get("regions") or {}
    out: list[tuple[str, dict[str, Any]]] = []
    if not isinstance(regions, dict):
        return out
    for region_name, region in regions.items():
        if not isinstance(region, dict):
            continue
        for widget in region.get("widgets") or []:
            if isinstance(widget, dict):
                out.append((str(region_name), widget))
    return out


def prepare_timeline_for_qa(
    timeline: dict[str, Any],
    *,
    image_only: bool = False,
    skip_html_packages: bool = False,
) -> dict[str, Any]:
    """Filter timeline for headless player QA (bisect / WebKit quarantine).

    - ``image_only``: single background region with the first image widget only
      (isolates RegionImpl paint from text/HTML/multi-region).
    - ``skip_html_packages``: drop ``html-package`` widgets so image+text still
      validate under Xvfb when WebKitGTK segfaults.
    """
    import copy

    filtered = copy.deepcopy(timeline)
    regions = filtered.get("regions")
    if not isinstance(regions, dict):
        return filtered

    if image_only:
        first_image: Optional[dict[str, Any]] = None
        # Prefer full-bleed / hero stills before smaller card icons.
        search_order = (
            "background",
            "hero-bg",
            "hero",
            "hero-still",
            "insights-art",
            "insights",
            "midground",
            "accent",
            "text",
            "insights-copy",
            "ticker",
        )
        for region_name in search_order:
            region = regions.get(region_name)
            if not isinstance(region, dict):
                continue
            for widget in region.get("widgets") or []:
                if not isinstance(widget, dict):
                    continue
                wtype = str(widget.get("type") or "").strip()
                if wtype in {"image", ""} and widget.get("asset"):
                    first_image = dict(widget)
                    first_image["type"] = "image"
                    first_image["startSeconds"] = 0
                    break
            if first_image is not None:
                break
        if first_image is None:
            raise PipelineError("QA image_only layout needs at least one image widget")
        duration = int(filtered.get("durationSeconds") or 90)
        first_image["durationSeconds"] = duration
        # image_only always uses a full-canvas background region.
        filtered["template"] = "layered-stills-loop"
        filtered["regions"] = {
            "background": {
                "widgets": [first_image],
            }
        }
        LOG.info(
            "QA image_only layout: asset=%s duration=%ss",
            first_image.get("asset"),
            duration,
        )
        return filtered

    if skip_html_packages:
        dropped = 0
        for region_name, region in list(regions.items()):
            if not isinstance(region, dict):
                continue
            widgets = region.get("widgets") or []
            kept = [
                w
                for w in widgets
                if isinstance(w, dict) and str(w.get("type") or "").strip() != "html-package"
            ]
            dropped += len(widgets) - len(kept)
            if kept:
                region["widgets"] = kept
            else:
                del regions[region_name]
        if dropped:
            LOG.info("QA skip_html_packages: dropped %s html-package widget(s)", dropped)
    return filtered


def upload_timeline_assets(
    client: XiboLayoutClient,
    *,
    slug: str,
    timeline: dict[str, Any],
) -> dict[str, int]:
    exhibit_dir = EXHIBITS_DIR / slug
    manifest = load_yaml(exhibit_dir / "media" / "manifest.yaml")
    assets_by_id: dict[str, dict[str, Any]] = {}
    for asset in manifest.get("assets") or []:
        if isinstance(asset, dict) and asset.get("id"):
            assets_by_id[str(asset["id"])] = asset

    media_ids: dict[str, int] = {}
    for _region, widget in collect_timeline_widgets(timeline):
        wtype = str(widget.get("type") or "").strip()
        if wtype in {"text", "interactive-button", "spacer"}:
            continue
        asset_id = str(widget.get("asset") or "").strip()
        if not asset_id or asset_id in media_ids:
            continue
        asset = assets_by_id.get(asset_id)
        if asset is None:
            raise PipelineError(f"timeline references unknown asset id={asset_id!r}")
        path = resolve_asset_upload_path(exhibit_dir, asset, widget_type=wtype or "image")
        media_ids[asset_id] = client.upload_media(path, name=f"{slug}-{asset_id}")
    LOG.info("Uploaded %s timeline assets for exhibit=%s", len(media_ids), slug)
    return media_ids


def _widget_window(widget: dict[str, Any]) -> tuple[float, float]:
    start = float(widget.get("startSeconds") or 0)
    duration = float(widget.get("durationSeconds") or 0)
    return start, start + max(duration, 0)


def assign_overlap_tracks(widgets: list[dict[str, Any]]) -> list[list[dict[str, Any]]]:
    """Greedy interval coloring: concurrent widgets go on separate tracks."""
    ordered = sorted(widgets, key=lambda w: float(w.get("startSeconds") or 0))
    tracks: list[list[dict[str, Any]]] = []
    track_ends: list[float] = []
    for widget in ordered:
        start, end = _widget_window(widget)
        placed = False
        for idx, track_end in enumerate(track_ends):
            if start >= track_end - 1e-6:
                tracks[idx].append(widget)
                track_ends[idx] = end
                placed = True
                break
        if not placed:
            tracks.append([widget])
            track_ends.append(end)
    return tracks


def fill_playlist_from_widgets(
    client: XiboLayoutClient,
    playlist_id: int,
    widgets: list[dict[str, Any]],
    *,
    media_ids: dict[str, int],
    layout_duration: int,
) -> list[dict[str, Any]]:
    """Map absolute-timed widgets onto a sequential Xibo playlist.

    Single-widget playlists stretch to ``layout_duration``. Multi-widget
    (cycling) playlists are not trailing-padded so Xibo can repeat them for
    the layout hold without a black reload every insight cycle.

    Returns one entry per authored timeline widget with the CMS ``widget_id``.
    """
    ordered = sorted(widgets, key=lambda w: float(w.get("startSeconds") or 0))
    single = len(ordered) == 1
    cursor = 0.0
    created: list[dict[str, Any]] = []
    for widget in ordered:
        start = float(widget.get("startSeconds") or 0)
        duration = max(1, int(round(float(widget.get("durationSeconds") or 1))))
        if single:
            duration = max(duration, int(layout_duration))
        gap = int(round(start - cursor))
        if gap >= 1:
            client.add_spacer_widget(playlist_id, gap)
            cursor += gap

        wtype = str(widget.get("type") or "").strip()
        widget_id: Optional[int] = None
        if wtype == "text":
            copy = str(widget.get("copy") or "").strip()
            effect = str(widget.get("effect") or "none").strip() or "none"
            widget_id = client.add_text_widget(playlist_id, copy, duration, effect=effect)
        elif wtype == "interactive-button":
            label = str(widget.get("label") or widget.get("copy") or "Button").strip()
            widget_id = client.add_interactive_button_widget(playlist_id, label, duration)
        elif wtype == "spacer":
            widget_id = client.add_spacer_widget(playlist_id, duration)
        elif wtype == "html-package":
            asset_id = str(widget.get("asset") or "").strip()
            media_id = media_ids.get(asset_id)
            if media_id is None:
                raise PipelineError(f"No uploaded media for asset {asset_id!r}")
            client.assign_media_to_playlist(playlist_id, media_id, duration=duration)
        elif wtype in {"image", ""}:
            asset_id = str(widget.get("asset") or "").strip()
            media_id = media_ids.get(asset_id)
            if media_id is None:
                raise PipelineError(f"No uploaded media for asset {asset_id!r}")
            client.assign_media_to_playlist(playlist_id, media_id, duration=duration)
        else:
            raise PipelineError(f"Unsupported timeline widget type: {wtype!r}")
        actions_out: list[dict[str, Any]] = []
        raw_actions = widget.get("actions")
        if isinstance(raw_actions, list):
            actions_out = [a for a in raw_actions if isinstance(a, dict)]
        elif isinstance(widget.get("action"), dict):
            actions_out = [widget["action"]]
        created.append(
            {
                "id": widget.get("id"),
                "type": wtype,
                "widget_id": widget_id,
                "action": widget.get("action"),
                "actions": actions_out,
            }
        )
        cursor = max(cursor, start) + duration

    if not single:
        return created
    trailing = int(round(layout_duration - cursor))
    if trailing >= 1:
        client.add_spacer_widget(playlist_id, trailing)
    return created


def publish_exhibit_layout(
    client: XiboLayoutClient,
    *,
    exhibit_slug: str,
    layout_name: str,
    image_only: bool = False,
    skip_html_packages: bool = False,
) -> dict[str, Any]:
    """Build multi-region layout from timeline.yaml, publish, return metadata."""
    path = timeline_path_for(exhibit_slug)
    if not path.is_file():
        raise PipelineError(f"Missing timeline for exhibit publish: {path}")

    timeline = prepare_timeline_for_qa(
        load_yaml(path),
        image_only=image_only,
        skip_html_packages=skip_html_packages,
    )
    cycle_seconds = max(1, int(timeline.get("durationSeconds") or 90))
    layout_duration = layout_hold_seconds(timeline)
    media_ids = upload_timeline_assets(client, slug=exhibit_slug, timeline=timeline)

    layout = client.create_layout(layout_name)
    published_layout_id = int(layout.get("layoutId") or layout.get("layoutid"))
    campaign_id = int(layout.get("campaignId") or layout.get("campaignid") or published_layout_id)

    draft = client.resolve_draft_layout(published_layout_id)
    draft_layout_id = int(draft.get("layoutId") or draft.get("layoutid") or 0)
    client.clear_regions(draft_layout_id)

    try:
        client.edit_layout(draft_layout_id, duration=layout_duration)
    except Exception as exc:  # noqa: BLE001 — client raises PipelineError subclass
        LOG.warning("Could not set draft layout duration (%s); continuing", exc)

    regions_spec = timeline.get("regions") or {}
    if not isinstance(regions_spec, dict):
        raise PipelineError("timeline.regions must be a mapping")

    region_playlists: dict[str, int] = {}
    region_ids: dict[str, int] = {}
    cms_widget_ids: dict[tuple[str, str], int] = {}
    pending_actions: list[dict[str, Any]] = []

    def ensure_region(name: str, geometry: dict[str, int]) -> int:
        if name in region_playlists:
            return region_playlists[name]
        created = client.add_region(
            draft_layout_id,
            width=geometry["width"],
            height=geometry["height"],
            top=geometry["top"],
            left=geometry["left"],
            name=name,
            z_index=geometry.get("zIndex"),
        )
        refreshed = client.get_layout(layout_id=draft_layout_id) or {}
        playlist_id: Optional[int] = client._playlist_id_from_region(created)
        region_row: Optional[dict[str, Any]] = created if isinstance(created, dict) else None
        if not playlist_id:
            for region in refreshed.get("regions") or []:
                if str(region.get("name") or "") == name:
                    playlist_id = client._playlist_id_from_region(region)
                    region_row = region
                    break
        if not playlist_id:
            for region in refreshed.get("regions") or []:
                rid = client._playlist_id_from_region(region)
                if rid and rid not in region_playlists.values():
                    playlist_id = rid
                    region_row = region
                    break
        if not playlist_id:
            raise PipelineError(f"Could not resolve playlistId for region {name!r}")
        region_id = client._region_id(region_row or created)
        if name == "ticker" or name.startswith("ticker-"):
            if region_id is not None:
                try:
                    client.edit_region(region_id, background_color=TICKER_BAND_BG)
                except Exception as exc:  # noqa: BLE001
                    LOG.warning(
                        "Could not set ticker region background (%s); continuing", exc
                    )
        region_playlists[name] = playlist_id
        if region_id is not None:
            region_ids[name] = region_id
        LOG.info("Region %s -> playlistId=%s regionId=%s", name, playlist_id, region_id)
        return playlist_id

    geometry_map = region_geometry_for_timeline(timeline)
    LOG.info(
        "Publishing template regions=%s",
        list(geometry_map),
    )
    for region_name, base_geometry in geometry_map.items():
        region = regions_spec.get(region_name)
        if not isinstance(region, dict):
            continue
        widgets = [w for w in (region.get("widgets") or []) if isinstance(w, dict)]
        if not widgets:
            continue

        # Concurrent widgets (hero stack, insight icon+text, ticker scrim+copy)
        # need separate Xibo regions/playlists — same greedy tracks as midground.
        tracks = assign_overlap_tracks(widgets)
        for track_idx, track_widgets in enumerate(tracks):
            if track_idx == 0:
                rname = region_name
                geom = dict(base_geometry)
            else:
                rname = f"{region_name}-overlay-{track_idx}"
                geom = dict(base_geometry)
                geom["zIndex"] = int(base_geometry.get("zIndex") or 0) + track_idx
            playlist_id = ensure_region(rname, geom)
            created_widgets = fill_playlist_from_widgets(
                client,
                playlist_id,
                track_widgets,
                media_ids=media_ids,
                layout_duration=layout_duration,
            )
            for created in created_widgets:
                timeline_key = str(created.get("id") or "").strip()
                widget_id = created.get("widget_id")
                if timeline_key and widget_id:
                    cms_widget_ids[(rname, timeline_key)] = int(widget_id)
                action_list = created.get("actions")
                if not isinstance(action_list, list) or not action_list:
                    single = created.get("action")
                    action_list = [single] if isinstance(single, dict) else []
                for action in action_list:
                    if not isinstance(action, dict):
                        continue
                    pending_actions.append(
                        {
                            "source_widget_id": created.get("widget_id"),
                            "timeline_id": created.get("id"),
                            "action": action,
                        }
                    )

    for pending in pending_actions:
        source_widget_id = pending.get("source_widget_id")
        action = pending.get("action") or {}
        if not isinstance(action, dict) or not source_widget_id:
            LOG.warning(
                "Skipping interactive action for timeline widget %s (missing widget id)",
                pending.get("timeline_id"),
            )
            continue
        action_type = str(action.get("type") or "next").strip() or "next"
        trigger = str(action.get("trigger") or "touch").strip() or "touch"
        target_region = str(action.get("targetRegion") or "").strip()
        target_region_id = region_ids.get(target_region) if target_region else None
        if target_region and target_region_id is None:
            raise PipelineError(
                f"interactive action targetRegion {target_region!r} was not created"
            )
        target_widget_key = str(action.get("targetWidget") or "").strip()
        resolved_widget_id = action.get("widgetId")
        if action_type.lower() == "navwidget":
            if not target_region or not target_widget_key:
                raise PipelineError(
                    "navWidget action requires targetRegion and targetWidget "
                    f"(from widget {pending.get('timeline_id')!r})"
                )
            lookup = cms_widget_ids.get((target_region, target_widget_key))
            if lookup is None:
                for (rname, tkey), wid in cms_widget_ids.items():
                    if tkey == target_widget_key and (
                        rname == target_region
                        or rname.startswith(f"{target_region}-overlay-")
                    ):
                        lookup = wid
                        break
            if lookup is None:
                raise PipelineError(
                    f"navWidget target {target_region!r}/{target_widget_key!r} "
                    f"has no CMS widget id"
                )
            resolved_widget_id = lookup
        try:
            client.add_layout_action(
                layout_id=draft_layout_id,
                action_type=action_type,
                target="region" if target_region_id is not None else "screen",
                target_id=target_region_id,
                source="widget",
                source_id=int(source_widget_id),
                trigger_type=trigger,
                widget_id=resolved_widget_id,
                layout_code=action.get("layoutCode"),
            )
            LOG.info(
                "Added %s action from widget %s -> %s",
                action_type,
                source_widget_id,
                target_region or "screen",
            )
        except Exception as exc:  # noqa: BLE001
            LOG.warning(
                "Could not add interactive action for widget %s (%s); continuing",
                pending.get("timeline_id"),
                exc,
            )

    parent_id = int(draft.get("parentId") or published_layout_id)
    published = client.publish_layout(parent_id)
    # Publish retires the draft; the stable published id remains the parent.
    final_layout_id = parent_id
    published_layout = client.get_layout(layout_id=final_layout_id) or {}
    published_campaign = published.get("campaignId") or published.get("campaignid")
    if published_campaign not in (None, "", 0, "0"):
        campaign_id = int(published_campaign)
    else:
        campaign_id = int(
            published_layout.get("campaignId")
            or published_layout.get("campaignid")
            or campaign_id
        )

    LOG.info(
        "Published exhibit layout parentId=%s campaignId=%s hold=%ss cycle=%ss regions=%s",
        final_layout_id,
        campaign_id,
        layout_duration,
        cycle_seconds,
        list(region_playlists),
    )
    return {
        "layout_id": final_layout_id,
        "campaign_id": campaign_id,
        "draft_layout_id": draft_layout_id,
        "media_ids": media_ids,
        "layout_duration": layout_duration,
        "cycle_seconds": cycle_seconds,
        "timeline_path": str(path),
        "regions": list(region_playlists),
        "image_only": image_only,
        "skip_html_packages": skip_html_packages,
    }
