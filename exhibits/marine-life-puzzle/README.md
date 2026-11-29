# Marine Life Puzzle — Belize Barrier Reef

Education kiosk package for the **Marine Life Puzzle**: an oversized floor or
table puzzle of the Belize Barrier Reef. Each physical piece represents a
habitat or species group; this screen teaches what every piece does in the
living reef so assembly becomes an ecosystem story, not just a picture.

Pair the Glance & Match panel beside the puzzle table. Zone A stays static with
a four-piece reef map; Zone B cycles the same four "puzzle pieces" as insight
cards; Zone C carries a reef-protection CTA.

## Learning goals

- Visitors can name the four major puzzle habitats on the Belize Barrier Reef.
- Visitors can explain one way coral, seagrass, mangroves, or reef animals help each other.
- Visitors can state one action that keeps reef pieces healthy (sunscreen, trash, anchors).

## Physical puzzle (facility install)

| Piece (suggested) | Kiosk card | Ecosystem role |
| --- | --- | --- |
| Coral reef section | Coral Reef | Structure, shelter, builders |
| Seagrass meadow | Seagrass Beds | Manatee food, fish nurseries |
| Mangrove shoreline | Mangrove Shore | Storm buffer, sediment filter |
| Reef animals (fish, ray, turtle) | Reef Life | Predators, grazers, cleaners |

Facilitators can pause the paging cards while a group places each matching piece.

## Audience

General public; copy tuned for about **8-year-old** reading level.

## Package layout

| Path | Purpose |
| --- | --- |
| [`copy/en.md`](copy/en.md) | Hero metrics, 4 insight cards, ticker CTA |
| [`layouts/README.md`](layouts/README.md) | Zone geometry + CMS build notes |
| [`layouts/timeline.yaml`](layouts/timeline.yaml) | Widget timeline (second marks) |
| [`media/manifest.yaml`](media/manifest.yaml) | Library asset index |
| [`media/ASSETS.md`](media/ASSETS.md) | Media asset checklist |
| [`schedule/intent.yaml`](schedule/intent.yaml) | Display group / daypart intent |

## Call to action

Choose reef-safe sunscreen and keep trash out of Belize's reef.

## Sources

- Replace with curated scientific and institutional citations before `review`.
  (Belize Barrier Reef Reserve System; Mesoamerican Reef; *Trichechus manatus*;
  seagrass–mangrove–coral connectivity.)

## Notes for authors

- Images under **2 MB** live in `media/assets/`; record hashes in `manifest.yaml`.
- Typography: **Source Sans 3** + **Fraunces** per `framework/branding/tokens.json`.
- Build in CMS from template `glance-and-match`.
- Zone A must stay **100% static** for tank-side / puzzle-side glance match.