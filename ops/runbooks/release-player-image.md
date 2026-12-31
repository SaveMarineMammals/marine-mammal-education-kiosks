# Runbook: publish a permanent player image release

Turn a tested player image into an approved `player-image-v*` GitHub Release.

| Where the image lives | How long it lasts | Use for |
| --- | --- | --- |
| Actions artifact (soak build) | Deleted after **30 days** | Test kiosks |
| GitHub Release (`player-image-v*` tag) | **No expiry**; stays until someone deletes it | Production kiosks |

Pushing a `player-image-v*` tag is the only step that creates a release. The
[Player image workflow](../../.github/workflows/player-image.yml) does the rest.

Run the commands from the repo root, signed in with `gh auth login`. They work in
PowerShell and Linux shells unless both versions are shown.

## 1. Before you tag

- [ ] A soak build has run on a **real Pi**: it registered with CMS, played content,
      and survived a reboot. Install it with
      [`install-player.md`](install-player.md).
- [ ] The soak build came from `main`.
- [ ] The version is new. List the ones already used:

  ```powershell
  git fetch origin --tags
  git tag --list "player-image-v*"
  ```

- [ ] Sign-in works as expected on the soak Pi:
  - `ssh -o PubkeyAuthentication=no mmek@<pi-lan-ip>` is refused with
    `Permission denied`, without asking for a password.
  - After signing in with the key, `sudo -l` accepts the `mmek` password and lists
    `timestamp_timeout=30`.
- [ ] Both sign-in secrets are set. Check the names with `gh secret list`.
  - `KIOSK_SSH_PUBKEY` is the public key allowed to sign in over SSH. The release build
    fails without it.
  - `KIOSK_USER_PASSWORD` is the `mmek` password for `sudo` and keyboard sign-in. Make
    it **long and unique**, and save it in the team password manager **before** you set
    it. GitHub cannot show it again.

How the key and password are used:
[Signing in to a kiosk](../players/README.md#signing-in-to-a-kiosk).

> **Release images are public because this repository is public.** They contain no CMS
> or Tailscale keys, but they do contain the hashed password of the `mmek` account.
> A weak password could be cracked from the download.

## 2. Tag the commit you tested

Use the commit the soak build was made from, not whatever `main` is today. Replace the
run ID and version with yours.

Windows (PowerShell):

```powershell
gh run list --workflow=player-image.yml --status success --limit 5

$runId = "<soak-run-id>"
$tag   = "player-image-v1.0.6"

$sha = gh run view $runId --json headSha --jq .headSha
git merge-base --is-ancestor $sha origin/main; $LASTEXITCODE   # must print 0
git tag -a $tag $sha -m "Approved kiosk player image $tag"
git push origin $tag
```

Linux:

```bash
gh run list --workflow=player-image.yml --status success --limit 5

runId="<soak-run-id>"
tag="player-image-v1.0.6"

sha=$(gh run view "$runId" --json headSha --jq .headSha)
git merge-base --is-ancestor "$sha" origin/main; echo $?   # must print 0
git tag -a "$tag" "$sha" -m "Approved kiosk player image $tag"
git push origin "$tag"
```

The version normally matches [`ops/players/image/VERSION`](../players/image/VERSION) at
that commit. To release a different version, update that file on `main`, soak again,
then tag.

## 3. Confirm it published

The build took about 10 minutes in recent runs.

```powershell
gh run list --workflow=player-image.yml --limit 1
gh run watch <run-id> --exit-status
gh release view $tag
```

The release must list all three files:

- `image_<date>-mmek-kiosk-<version>.img.xz`
- `sha256sums.txt`
- `build-info.txt`

## 4. Test the release on one Pi

**The tag builds a new image. It does not promote the soak file.** Debian packages may
have changed since the soak, so install the release on one Pi and check it before
flashing the rest.

Windows, in **Terminal (Admin)**:

```powershell
powershell -ExecutionPolicy Bypass -File ops\players\scripts\prepare-kiosk-card.ps1 -ReleaseTag player-image-v1.0.6
```

Linux:

```bash
bash ops/players/scripts/prepare-kiosk-card.sh --release-tag player-image-v1.0.6
```

Once a release exists, the card script offers the newest one by default.

## 5. Keep it permanent

- **Never delete a release that a kiosk uses.** You need it to rebuild that kiosk.
- **Never move or reuse a tag.** Fix a bad release by publishing the next version, then
  edit the bad release's notes to say which version replaces it.

Only `main` is protected by default. To block changes to release tags as well:

1. Open **Settings > Rules > Rulesets** in GitHub.
2. Choose **New ruleset > New tag ruleset**. Name it `Protect player image tags`.
3. Set **Enforcement status** to **Active**.
4. Under **Target tags**, add the pattern `player-image-v*`.
5. Select **Restrict updates** and **Restrict deletions**. Leave **Restrict creations**
   off, or new releases will be blocked.
6. Click **Create**.

This protects the tag. An administrator can still delete the release and its files.

## If the build fails

| Symptom | Fix |
| --- | --- |
| `KIOSK_SSH_PUBKEY is required` | Add the secret, then `gh run rerun <run-id>` |
| Arexibo download or hash error | Check [`arexibo.manifest.yaml`](../players/image/vendor/arexibo.manifest.yaml) and its `deps-arexibo-*` release |
| Network or package mirror error | `gh run rerun <run-id> --failed` |
| The recipe itself is broken | Fix it on `main`, soak again, and tag the **next** version |

A failed build creates no release, so kiosks are not affected.

## Related

- [`install-player.md`](install-player.md): flash a release onto a card
- [`../players/image/README.md`](../players/image/README.md): what is in the image
- [`reflash-kiosk.md`](reflash-kiosk.md): reflash an existing Pi and keep its name
- [`replace-pi.md`](replace-pi.md): replace a failed Pi
