# Layout recipe: Marine Life Puzzle — Belize Barrier Reef

**Template:** `framework/layout-templates/glance-and-match`  
**Layout duration:** 24 seconds (4 × 6s insight cards; loop continuously)  
**Resolution:** 1920×1080 landscape  
**Constraint:** Zone A is permanently static. No video modules on Zone A.

## Regions

| Region id | Zone | Size / position | z-order | Purpose |
| --- | --- | --- | --- | --- |
| `insights-bg` | B/C | 1120×1080 @ 800,0 | 0 | Right-pane reef-teal wash |
| `hero-bg` | A | 800×1080 @ 0,0 | 1 | Portrait reef wash (fills pane) |
| `hero-still` | A | 720×740 @ 40,300 | 2 | Transparent four-piece reef map |
| `hero-labels` | A | 752×260 @ 24,24 | 3 | Puzzle title + metrics |
| `insights-art` | B | 1040×440 @ 840,32 | 2 | Paging puzzle-piece graphics |
| `insights-copy` | B | 1040×280 @ 840,500 | 3 | Card bullets; band color in text widget |
| `ticker` | C | 1120×140 @ 800,940 | 4 | One CTA; native `marqueeLeft` |

Build in Xibo CMS using Library media tagged `exhibit:marine-life-puzzle`.

## Insight card overview

| Card | Window | Title | Art asset |
| --- | --- | --- | --- |
| 1 | 0–6s | Coral Reef | `graphic-piece-coral` |
| 2 | 6–12s | Seagrass Beds | `graphic-piece-seagrass` |
| 3 | 12–18s | Mangrove Shore | `graphic-piece-mangrove` |
| 4 | 18–24s | Reef Life | `graphic-piece-reef-life` |

## Facilitator pairing

When the physical puzzle is in use, sync card advances with piece placement
(manual card timing in CMS or paused layout is acceptable for facilitated sessions).

## Motion guidelines

- Zone A: **no transitions** — still for the full layout hold.
- Zone B art/copy: **Fade** together every **6 seconds**.
- Zone C: Xibo native **marqueeLeft** (`effect: tickerScroll` in timeline).
- Band color painted **inside** text widgets — no scrim images behind copy.

## Deliverables

1. **Media asset checklist** — [`../media/ASSETS.md`](../media/ASSETS.md)
2. **Widget timeline script** — [`timeline.yaml`](timeline.yaml)