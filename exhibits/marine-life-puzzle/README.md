# Marine Life Puzzle — Belize Barrier Reef

**Full-screen interactive puzzle** on the kiosk display. Visitors drag four habitat
pieces onto a Belize Barrier Reef map; each snap reveals plain-language facts about
that piece’s role in the ecosystem. There is no physical puzzle — the entire
experience runs in one HTML region at 1920x1080.

## Player requirement

This exhibit uses the **`html-interactive`** template (offline `puzzle-app.html`).
It needs an **HTML-capable Xibo touch player**. Facility **Arexibo** tank-side
players that blank HTML widgets are **not** supported for this layout; schedule
it on USB-touch education kiosks (or QA Chromium preview) until a native port exists.

## Learning goals

- Place all four reef habitats on the map (coral, seagrass, mangrove, reef animals).
- Name one job each habitat performs for the wider ecosystem.
- Recall one reef-safe visitor action (sunscreen, litter).

## Interaction

| Piece | Habitat | Fact theme |
| --- | --- | --- |
| Coral | Reef structure | Builders, shelter, reef backbone |
| Seagrass | Shallow meadow | Manatee food, fish nursery |
| Mangrove | Coastal fringe | Sediment filter, storm buffer |
| Reef life | Open reef | Grazers and predators in balance |

**Reset** clears placement for the next visitor. **Win** screen appears when 4/4 are placed.

## Local preview

```bash
python -m pip install -r ops/qa/requirements.txt
python -m playwright install chromium
python ops/qa/ci_timeline_preview.py --exhibit marine-life-puzzle
# Open ops/qa/artifacts/timeline-preview-ci/marine-life-puzzle/html/index.html
# or serve that folder: python -m http.server 8765
```

## Package layout

| Path | Purpose |
| --- | --- |
| [`media/assets/puzzle-app.html`](media/assets/puzzle-app.html) | Drag-and-drop app |
| [`layouts/timeline.yaml`](layouts/timeline.yaml) | Single `html` region widget |
| [`copy/en.md`](copy/en.md) | Authoring reference |
| [`schedule/intent.yaml`](schedule/intent.yaml) | Long-hold / idle timeout intent |

## Call to action

Choose reef-safe sunscreen and keep trash out of Belize's reef (win screen + author notes).