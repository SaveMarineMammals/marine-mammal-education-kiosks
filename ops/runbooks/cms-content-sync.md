# Runbook: CMS content sync (Git main → Xibo)

Keep **Library media** and **stable layouts** on the facility Xibo CMS aligned
with Git `main`. **Schedules stay local** — operators decide which exhibits are
active by binding campaigns in the CMS UI.

## What syncs

| Synced | Not synced |
| --- | --- |
| Media for `status: published` exhibits | Draft / review / retired content |
| Layout named `mmek-<slug>` (update in place) | Schedules, display groups, XMR actions |

Stable layout names preserve `campaignId` so existing schedules keep working
when content refreshes.

## One-time host setup

Prerequisites: Xibo CMS already running ([install-cms-host.md](install-cms-host.md)).

1. In CMS → **Applications**, create a **Client Credentials** application.
   Record client id/secret. On **Sharing**, grant **Full access** (scope `all`).

   Xibo 4.4’s `design` scope covers `/library`, `/layout`, `/playlist`, and
   `/resolution` only. Layout sync also calls `POST /api/region/{id}` and
   `DELETE /api/region/{id}`, and those routes are only allowed by `all`.
   A `design`-only client returns
   `403 Access to this route is denied for this scope`. The sharing form can
   look unchanged after save — confirm `all` is stored (Applications → the
   client → Sharing, or `oauth_client_scopes`) before the next sync.
2. Create a GitHub Actions **runner registration token** for this repo
   (Settings → Actions → Runners → New self-hosted runner).
3. On the CMS host, from a checkout of this repo (or after cloning once):

   ```bash
   sudo ./ops/cms/scripts/deploy-cms-sync.sh \
     --repo-url git@github.com:ORG/marine-mammal-education-kiosks.git \
     --runner-token <REGISTRATION_TOKEN> \
     --cms-url http://127.0.0.1:8080
   ```

4. Edit `/etc/mmek/cms-sync.env` (not a copy under `/opt/mmek/`) with
   `XIBO_CLIENT_ID` / `XIBO_CLIENT_SECRET` (and `MEDIA_STORE_URI` if large
   masters live on a NAS/S3 mount). After TLS + **Force HTTPS**, ensure
   `XIBO_CMS_TLS_HOST` matches the CMS hostname (deploy and
   `enable-cms-tls.sh` set it from `/etc/caddy/Caddyfile`). Without that
   host, Library uploads can 308-redirect and historically wrote **0-byte**
   files; sync now buffers/rewinds uploads and refuses empty Library items,
   but the TLS host should still be set. The deploy script keeps this file
   `root:mmek-runner` mode `640`.
5. Re-run deploy to enable the timer and smoke OAuth:

   ```bash
   sudo /opt/mmek/repo/ops/cms/scripts/deploy-cms-sync.sh --skip-runner
   ```

6. Optional first live sync:

   ```bash
   sudo /opt/mmek/repo/ops/cms/scripts/deploy-cms-sync.sh --skip-runner --live-sync
   ```

The deploy script installs:

- Repo at `/opt/mmek/repo` (tracks `main` + Git LFS)
- Python venv at `/opt/mmek/venv`
- Env file `/etc/mmek/cms-sync.env`
- systemd `mmek-cms-sync.timer` (daily ~05:30 local safety net)
- Self-hosted Actions runner labeled `mmek-cms`, running as system user `mmek-runner`
  (`config.sh` refuses to register when the installer is root)

## Ongoing triggers

| Trigger | Mechanism |
| --- | --- |
| Merge to `main` (exhibits/framework/tools) | Workflow [`.github/workflows/cms-sync.yml`](../../.github/workflows/cms-sync.yml) on the self-hosted runner |
| Daily | Same workflow cron **and** `mmek-cms-sync.timer` |
| Manual | Actions → **CMS content sync** → Run workflow, or `sudo systemctl start mmek-cms-sync.service` |

Both paths call `tools/sync_cms.py --all-published` (with flock so they cannot overlap).

## After an exhibit is published

1. Set `exhibit.yaml` `status: published`, merge to `main`.
2. Wait for **CMS content sync** (or start the systemd unit).
3. In CMS, schedule campaign **`mmek-<slug>`** onto the intended display groups
   (see exhibit `schedule/intent.yaml` for human intent only).
4. Spot-check a physical player.

## Branch preview (before merge)

Use this to judge pixel-perfect output on a **lab/preview Pi** without touching
live lobby layouts. Preview sync never writes `mmek-<slug>` and never edits
schedules.

### One-time CMS setup

1. Create a display group named **`preview`** (or equivalent).
2. Enroll one spare/lab Pi into that group (or temporarily move a kiosk off lobby).
3. After the first successful preview sync, in CMS schedule campaign
   **`mmek-preview`** onto the **preview** display group only — never onto lobby
   groups. The same schedule keeps working for later preview runs.

### Manual dispatch

1. Push the PR branch with exhibit changes (`status` may stay `draft` / `review`).
2. Actions → **CMS preview sync** → **Use workflow from** your PR branch (not
   `main` for exhibits that are not merged yet) → set `exhibit` → Run
   (optional `dry_run`). Alternatively run from `main` and set **`git_ref`** to
   the PR branch name.
3. Confirm on the preview Pi. Each live run:
   - Upserts layout **`mmek-preview`** in place (same campaign)
   - Uploads Library media under `exhibits-preview/<slug>/` as
     `preview-<slug>-<asset-id>` tagged `mmek:preview`
   - Deletes orphan Library items tagged `mmek:preview` that this run does not use
4. Merge to `main` when satisfied. Production sync updates `mmek-<slug>` as usual.
   The preview slot is unchanged until the next preview dispatch replaces it.

Host equivalent:

```bash
sudo -E bash -c 'set -a; source /etc/mmek/cms-sync.env; set +a; \
  /opt/mmek/venv/bin/python /opt/mmek/repo/tools/sync_cms.py \
    --preview --exhibit <slug>'
```

Workflow: [`.github/workflows/cms-preview.yml`](../../.github/workflows/cms-preview.yml).

## Operator commands

```bash
# Dry-run on the host
sudo -E bash -c 'set -a; source /etc/mmek/cms-sync.env; set +a; \
  /opt/mmek/venv/bin/python /opt/mmek/repo/tools/sync_cms.py --all-published --dry-run'

# Live reconcile (also pulls main when using the wrapper)
sudo /opt/mmek/repo/ops/cms/scripts/run-cms-sync.sh

# Timer status
systemctl status mmek-cms-sync.timer
journalctl -u mmek-cms-sync.service -n 100 --no-pager
```

## Boundary reminder

`tools/xibo_client.py` deliberately has **no schedule APIs**. Do not extend
production sync to edit schedules without an explicit ops decision.
