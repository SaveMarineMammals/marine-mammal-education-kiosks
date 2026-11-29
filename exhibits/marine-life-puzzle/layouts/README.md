# Layout: Marine Life Puzzle (html-interactive)

**Template:** `html-interactive`  
**Canvas:** 1920x1080 landscape, single region  
**Hold:** 3600s layout duration (puzzle self-paced; reset in-app)

## Regions

| Region | Size / position | Content |
| --- | --- | --- |
| `html` | 1920x1080 @ 0,0 | `puzzle-app.html` HTML package |

No Glance & Match zones. Geometry is defined in `tools/xibo_layout.py` as
`HTML_INTERACTIVE_REGIONS`.

## CMS

- Library folder: `exhibits/marine-life-puzzle`
- Upload `puzzle-app.html` plus sibling images referenced by relative paths
- Layout name: `mmek-marine-life-puzzle`

## Deliverables

- [`timeline.yaml`](timeline.yaml)
- [`../media/manifest.yaml`](../media/manifest.yaml)