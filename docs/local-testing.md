# Local testing

How to verify this monorepo on a developer machine **without** needing Raspberry Pis or a full production CMS. Full TV playback still requires Xibo CMS + a physical player (see the end of this doc).

## Prerequisites

- **Python 3.10+** on your PATH (preview server and exhibit CLI tools)
- Git with **Git LFS** (`git lfs install`, then `git lfs pull` after clone) so
  exhibit media under `exhibits/*/media/assets/` is real binaries — CI checkouts
  use `lfs: true` for the same reason

From the repo root:

```powershell
cd C:\Users\jeff\Projects\marine-mammal-education-kiosks
```

## 1. Install tool dependencies

```powershell
python -m pip install -r tools/requirements.txt
```

This installs PyYAML and jsonschema for the exhibit/catalog tools. The preview server uses only the Python standard library.

## 2. Preview branding and layout templates

Serve from the **repo root** (not from `framework/preview/`):

```powershell
python tools/serve_preview.py
```

Open [http://localhost:4173/framework/preview/](http://localhost:4173/framework/preview/)

You should see token swatches, a type specimen, and three 1920×1080 template stages (scaled). Status should report that tokens loaded. Details: [framework/preview/README.md](../framework/preview/README.md).

This is a design aid only — final playback validation still needs Xibo.

## 3. Run the tooling smoke tests (Tier 1 contract)

Same commands GitHub Actions runs on every PR (`Exhibit contract`):

```powershell
python -m pip install -r tools/requirements.txt
python tools/validate_exhibits.py
python tools/catalog.py --check
```

Kiosk first-boot setup (no Pi required; Git Bash or WSL on Windows):

```bash
bash ops/players/image/tests/test_mmek_wifi_setup.sh
bash ops/players/image/tests/test_mmek_layout_watchdog.sh
bash ops/players/image/tests/test_mmek_console_artifacts.sh
```

GitHub Actions runs the same suite on pull requests that touch the player image
or setup docs (`Kiosk setup test`).

Optional packaging / sync dry-runs:

```powershell
python tools/sync_media.py --exhibit humpback-migration --dry-run
python tools/sync_cms.py --all-published --dry-run --skip-lock
python tools/package_exhibit.py --exhibit humpback-migration
```

Live CMS sync needs `XIBO_*` env vars and a reachable CMS (facility host or lab).
See [ops/runbooks/cms-content-sync.md](../ops/runbooks/cms-content-sync.md).

### Expected results

| Command | Success looks like |
| --- | --- |
| `validate_exhibits.py` | `OK: N exhibit(s) passed contract validation` |
| `catalog.py --check` | `OK: catalog matches N exhibit(s)` |
| `sync_media.py --dry-run` | Lists planned Library uploads; ends with `Dry run only; no uploads performed.` |
| `sync_cms.py --all-published --dry-run` | `OK: no published exhibits to sync` or per-slug dry-run lines |
| `package_exhibit.py` | Writes `dist/humpback-migration-checklist.txt` (under gitignored `dist/`) |

`validate_exhibits.py` enforces JSON Schema, media policy (no ≥2 MB / video in Git,
manifest sha256/bytes), Glance & Match region ids, CMS-safe timeline copy, and a
lightweight secret-pattern scan.

Validate a single exhibit:

```powershell
python tools/validate_exhibits.py --exhibit humpback-migration
```

## 4. Structure / contract smoke test

Confirm the exhibit contract catches mistakes:

1. Copy `exhibits/humpback-migration` to `exhibits/sea-otter-kelp`.
2. Update `id`, `slug`, and `title` in `exhibit.yaml`.
3. Set `exhibit:` in `media/manifest.yaml` to `sea-otter-kelp`.
4. Register it in the catalog:

   ```powershell
   python tools/catalog.py --write
   ```

   Or edit `exhibits/_catalog.yaml` by hand.
5. Re-run:

   ```powershell
   python tools/validate_exhibits.py
   python tools/catalog.py --check
   ```

6. Intentionally break a slug (folder name ≠ `exhibit.yaml` `slug`) and confirm validation fails, then fix it.

When finished experimenting, either keep the new exhibit as a real draft or delete the folder and run `python tools/catalog.py --write` again.

## 5. Media workflow (local files)

**Images and sound under 2 MB** may be committed under `exhibits/<slug>/media/assets/`. Only large files (≥ 2 MB) and video use the external media store.

In-repo example:

1. Place a small PNG under `exhibits/humpback-migration/media/assets/`.
2. Compute a SHA-256 and record it in `media/manifest.yaml` with a repo-relative `uri`.

Large-file example:

1. Place a test file under `media/humpback-migration/masters/` (gitignored).
2. Compute a SHA-256 and record it in `exhibits/humpback-migration/media/manifest.yaml` with a store `uri` (use a placeholder until a real media store exists).
3. Confirm `validate_exhibits.py` still passes for store URIs (it verifies on-disk hashes for repo-relative assets only).

Live upload needs `XIBO_CMS_URL` / `XIBO_CLIENT_ID` / `XIBO_CLIENT_SECRET` and a
reachable CMS. Prefer `python tools/sync_cms.py --all-published` on the CMS host
([cms-content-sync.md](../ops/runbooks/cms-content-sync.md)); media-only path is
`sync_media.py` without `--dry-run`. Manual fallback:
[ops/cms/media-sync.md](../ops/cms/media-sync.md).

## 6. Timeline preview smoke (Tier 2)

When you change layouts or media, run the same Chromium still-capture CI uses
(`Timeline preview` workflow — no CMS/Docker):

```powershell
python -m pip install -r ops/qa/requirements.txt
python -m playwright install chromium
python ops/qa/ci_timeline_preview.py --exhibit asian-small-clawed-otters
```

Artifacts land under `ops/qa/artifacts/timeline-preview-ci/` (`still.png` +
`qa-report.json`). The job asserts non-empty timeline regions and a non-black frame.

## 7. What this does *not* test yet

| Piece | Needs |
| --- | --- |
| Live media/layout sync to facility CMS | Host deploy + OAuth app ([cms-content-sync.md](../ops/runbooks/cms-content-sync.md)); exhibits must be `status: published` |
| Live Xibo player capture | Docker + [ops/qa/](../ops/qa/) (`run_qa_pipeline.py`) or the `qa-player` GitHub label / workflow |
| Actual kiosk playback | Xibo CMS + Arexibo on a Pi (or official Xibo Linux Player on an x86 Linux VM); see [facility-physical-setup.md](facility-physical-setup.md) |
| Schedule binding | Operator-owned in CMS UI (`mmek-<slug>` campaigns); not automated |

## 8. Ephemeral CMS + headless player visual QA (Tier 3)

Automated integration test without a physical Pi — see **[ops/qa/](../ops/qa/)**.
This is **not** a required PR check (cost + flake). Run locally, via
**Actions → QA player capture** (optional **record_video** for MP4; default is
a PNG still under fast CI), or by adding the `qa-player` label to a PR:

```powershell
cd ops\qa
copy config.env.example config.env
python -m pip install -r requirements.txt
python run_qa_pipeline.py -v
# or: python run_qa_pipeline.py -v --exhibit humpback-migration --duration 30
```

This boots an isolated Docker Compose stack (CMS web, MySQL, **XMR Message Relay**,
headless player on Xvfb 1920×1080), seeds CMS XMR addresses for the compose
network, publishes a multi-region layout from `layouts/timeline.yaml` via OAuth2,
and records the **Xibo Linux Player** framebuffer.

Use `--preview-only` (or `QA_USE_TIMELINE_PREVIEW=1`) for the Chromium timeline
preview escape hatch. Artifacts land in `ops/qa/artifacts/`; the stack and
volumes are removed on exit unless you pass `--keep-stack`.

## 9. Next: production CMS + Pi integration test

When you are ready to test real kiosk playback:

1. Stand up **Xibo CMS Open Source Edition** (Docker is typical; see [ops/cms/README.md](../ops/cms/README.md)).
2. Copy `.env.example` to `.env` and fill CMS URL / API credentials (never commit `.env`).
3. Upload a small test video to Library folder `exhibits/humpback-migration` with tag `exhibit:humpback-migration`.
4. Build a layout from [framework/layout-templates/full-bleed-video](../framework/layout-templates/full-bleed-video/).
5. Enroll a test display (Pi or supported Linux player) per [ops/players/README.md](../ops/players/README.md).
6. Schedule the layout to a **display group** (e.g. `lobby`) and confirm playback, then optionally follow [ops/runbooks/offline-cache.md](../ops/runbooks/offline-cache.md).

## Related docs

- [Architecture](architecture.md)
- [Facility physical setup](facility-physical-setup.md)
- [Exhibit authoring](exhibit-authoring.md)
- [Layout preview](../framework/preview/README.md)
- [Publish runbook](../ops/runbooks/publish-exhibit.md)
- [Content checklist](../framework/standards/content-checklist.md)
