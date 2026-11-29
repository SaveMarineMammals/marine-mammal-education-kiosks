# Marine Life Puzzle — Belize Barrier Reef

**Full-screen native touch puzzle** on the kiosk display. Visitors tap habitat
buttons to place coral, seagrass, mangrove, and reef-life pieces on the map;
each tap reveals the piece and a short fact band. **No HTML packages** — only
Xibo Interactive Button, image, and text widgets (Arexibo-safe).

## Interaction model

| Button | Slot region | Fact region |
| --- | --- | --- |
| Place Coral Reef | `slot-coral` | `fact-coral` |
| Place Seagrass | `slot-seagrass` | `fact-seagrass` |
| Place Mangrove | `slot-mangrove` | `fact-mangrove` |
| Place Reef Life | `slot-reef-life` | `fact-reef-life` |

Each button fires **two** Next Widget actions (slot playlist + fact playlist).

## Template

`reef-puzzle-interactive` — see
[`framework/layout-templates/reef-puzzle-interactive/`](../../framework/layout-templates/reef-puzzle-interactive/README.md)
and geometry in `tools/xibo_layout.py`.

## Local preview

```bash
python ops/qa/ci_timeline_preview.py --exhibit marine-life-puzzle
```

In the Chromium preview, click tray buttons to simulate native Next Widget advances.

## CMS preview sync

```bash
python tools/sync_cms.py --preview --exhibit marine-life-puzzle --dry-run
```