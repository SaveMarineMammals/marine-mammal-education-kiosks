# Marine Life Puzzle — picture / word match

## Drag mode (default timeline)

`layouts/timeline.yaml` — full-screen **HTML touch package** (`puzzle-word-drag`):

- Drag a word chip onto a habitat photo
- **While dragging over** a photo, the word previews on the picture
- **On drop**, the label locks on that photo
- Requires an **HTML-capable** Xibo touch player (CMS preview lab)

```bash
python tools/html_package.py \
  --html exhibits/marine-life-puzzle/media/assets/puzzle-word-drag.html
python tools/sync_cms.py --preview --exhibit marine-life-puzzle
```

## Tap mode (Arexibo / native)

Facility **Arexibo** players do not render HTML widgets. Swap in the native layout:

`layouts/timeline-native-tap.yaml` — copy to `timeline.yaml` before CMS sync, or
schedule the native layout on the player.

Same four photos; tap a shuffled word to reveal the label under the correct image.

## Local preview

```bash
python ops/qa/ci_timeline_preview.py --exhibit marine-life-puzzle
```