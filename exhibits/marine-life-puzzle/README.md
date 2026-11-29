# Marine Life Puzzle — picture / word match

**Native full-screen touch** kiosk game: four Belize reef habitat **photos** on
top, four **word buttons** shuffled below. Visitors choose the word that matches
each picture; the label appears under the **correct** photo (self-check).

## How it works

| Photos (fixed order) | Word buttons (shuffled) |
| --- | --- |
| Coral, seagrass, mangrove, reef life | Mangrove, Coral, Reef Life, Seagrass |

Each Interactive Button runs **Next Widget** on the matching `label-*` playlist
(`?` then the habitat name).

## Template

`reef-puzzle-interactive` — geometry in `tools/xibo_layout.py`.

## Local preview

```bash
python ops/qa/ci_timeline_preview.py --exhibit marine-life-puzzle
```

Click word buttons in Chromium to simulate label reveals.