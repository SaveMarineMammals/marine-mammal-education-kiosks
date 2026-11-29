# Marine Life Puzzle

## Why you might see a black screen

**Facility preview / Arexibo players do not render HTML widgets.** If the layout
uses `html-interactive` / `puzzle-word-drag`, the screen stays black.

**Fix:** use the default **`timeline.yaml`** (native `reef-puzzle-interactive`)
and re-run CMS preview sync.

## Default: native touch (Arexibo / CMS preview)

Four habitat photos and shuffled word buttons.

**Tap a word** — the label appears under the correct habitat photo.

**Drag** works in the Chromium timeline preview (local QA) only; Arexibo allows
one touch action per button, so kiosk play is tap-to-match.

## Drag (Chromium preview or HTML player only)

- **Local QA:** `python ops/qa/ci_timeline_preview.py --exhibit marine-life-puzzle`
  then open the generated `index.html` — **touch-drag** words onto photos (hover
  preview + drop label), or tap word then tap photo.
- **Xibo HTML package:** swap in `layouts/timeline-html-drag.yaml` as
  `timeline.yaml` and sync to a player that supports Embedded HTML (not Arexibo).

## Habitat photos

Coral, seagrass, and mangrove use real JPEGs in `media/assets/`.