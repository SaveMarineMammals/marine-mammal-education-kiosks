# Media — Marine Life Puzzle (html-interactive)

All assets under `media/assets/` are **under 2 MB** and committed to Git.

| Asset id | File | Role |
| --- | --- | --- |
| `puzzle-app` | `puzzle-app.zip` (CMS) · `puzzle-app.html` (source) | HTML package for Xibo |
| `bg-board-full` | `bg-board-full.jpg` | Reef map background (1920x1080) |
| `graphic-piece-coral-placed` | `graphic-piece-coral-placed.png` | Coral puzzle piece |
| `graphic-piece-seagrass-placed` | `graphic-piece-seagrass-placed.png` | Seagrass piece |
| `graphic-piece-mangrove-placed` | `graphic-piece-mangrove-placed.png` | Mangrove piece |
| `graphic-piece-reef-life-placed` | `graphic-piece-reef-life-placed.png` | Reef animals piece |

Rebuild the CMS zip after editing `puzzle-app.html`:

```bash
python tools/html_package.py
```

The zip bundles `index.html` plus board/piece images. Xibo rejects bare `.html`
Library files on playlists (`genericfile`); sync uploads the `.zip` as an HTZ package.