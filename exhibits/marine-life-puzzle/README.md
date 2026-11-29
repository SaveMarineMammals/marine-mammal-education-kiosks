# Marine Life Puzzle

## Why you might see a black screen

**Facility preview / Arexibo players do not render HTML widgets.** If the layout
uses `html-interactive` / `puzzle-word-drag`, the screen stays black.

**Fix:** use the default **`timeline.yaml`** (native `reef-puzzle-interactive`)
and re-run CMS preview sync.

## Default: native tap (Arexibo / CMS preview)

Four habitat photos and shuffled word buttons. **Tap a word** — the label
appears under the **correct** photo for self-check.

## Drag (Chromium preview or HTML player only)

- **Local QA:** `python ops/qa/ci_timeline_preview.py --exhibit marine-life-puzzle`
  then open the generated `index.html` — **drag** words onto photos (hover
  preview + drop label).
- **Xibo HTML package:** swap in `layouts/timeline-html-drag.yaml` as
  `timeline.yaml` and sync to a player that supports Embedded HTML (not Arexibo).

## Habitat photos

Coral, seagrass, and mangrove use real JPEGs in `media/assets/`.