#!/usr/bin/env bash
# Prepare a kiosk microSD card on Linux: prompt, download, verify, scan for LF-only kiosk files, flash, configure, eject.
# Windows version: prepare-kiosk-card.ps1. Keep the prompts, order and options in step.
# Runbook: ops/runbooks/install-player-linux.md
set -euo pipefail
export LC_ALL=C

usage() {
  cat <<'EOF'
Run as your normal user, without sudo, and answer the prompts:

  bash ops/players/scripts/prepare-kiosk-card.sh [options]

  --dry-run               Do everything except write to the card (does not use sudo)
  --config-only           Rewrite kiosk.conf on a flashed, never-booted card
  --release-tag <tag>     Use an approved release, such as player-image-v1.0.5
  --soak-run-id <id>      Use a test build from a Player image workflow run
  --location <name>       Skip the location prompt
  --unit <number>         Skip the unit prompt
  --display-group <name>  Skip the display group prompt
  --cms-url <url>         Skip the CMS URL prompt
  --alert-url <url>       Set up failure alerts with this URL
  --skip-alerts           Do not set up failure alerts
  --image-dir <path>      Where images are kept (default: ~/Downloads/mmek-images)
  --disk <device>         Card to use, such as /dev/sdb
  --confirm-erase <text>  Must equal "ERASE <device>"
  --no-eject              Leave the card in the reader
  --help                  Show this help

All questions are asked before the card is erased. Keys are held in memory and written
only to the card. Keys cannot be passed as options; for unattended use, set CMS_KEY,
TS_AUTHKEY and (with --alert-url) ALERT_INGEST_TOKEN in the environment.
Optional TAILSCALE_API_KEY lets the script look up an existing tailnet machine.
Without it, the script uses the local Tailscale app if that app is installed.
EOF
}

DEFAULT_CMS_URL='https://server.kiosks.local.belize.savemarinemammals.com'
MIN_CARD_BYTES=8589934592
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
GENERATOR="${REPO_ROOT}/ops/players/image/generate_kiosk_config.py"
TAILSCALE_HELPER="${REPO_ROOT}/ops/players/scripts/tailscale_devices.py"
CMS_KEY_HELPER="${REPO_ROOT}/ops/players/scripts/verify_cms_key.py"

LOCATION='' UNIT='' DISPLAY_GROUP='' CMS_URL='' ALERT_URL='' SKIP_ALERTS=0
TAILSCALE_API_KEY_SAVED=''
RELEASE_TAG='' SOAK_RUN_ID='' IMAGE_DIR="${HOME}/Downloads/mmek-images"
DISK='' CONFIRM_ERASE='' CONFIG_ONLY=0 DRY_RUN=0 NO_EJECT=0
IMAGE='' IMAGE_NAME='' IMAGE_KIND='' KIOSK_NAME='' FINGERPRINT='' MOUNT_DIR='' BOOT_PART=''
declare -A SECRETS=()
SUDO=()
HELPER_PIDS=()

step() { printf '\n==> %s\n' "$*"; }
die() { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }
as_root() { "${SUDO[@]}" "$@"; }

# shellcheck disable=SC2317  # called by trap
cleanup() {
  local pid
  if [[ -n "${MOUNT_DIR}" ]]; then
    if mountpoint -q "${MOUNT_DIR}"; then as_root umount "${MOUNT_DIR}" || true; fi
    rmdir "${MOUNT_DIR}" 2>/dev/null || true
  fi
  for pid in "${HELPER_PIDS[@]}"; do kill "${pid}" 2>/dev/null || true; done
  SECRETS=()
  TAILSCALE_API_KEY_SAVED=''
  unset TAILSCALE_API_KEY || true
}

parse_args() {
  while (($#)); do
    case "$1" in
      --dry-run) DRY_RUN=1 ;;
      --config-only) CONFIG_ONLY=1 ;;
      --skip-alerts) SKIP_ALERTS=1 ;;
      --no-eject) NO_EJECT=1 ;;
      --help | -h) usage; exit 0 ;;
      --release-tag | --soak-run-id | --location | --unit | --display-group | --cms-url | \
        --alert-url | --image-dir | --disk | --confirm-erase)
        [[ $# -ge 2 && -n "$2" ]] || die "$1 needs a value. See --help."
        case "$1" in
          --release-tag) RELEASE_TAG=$2 ;;
          --soak-run-id) SOAK_RUN_ID=$2 ;;
          --location) LOCATION=$2 ;;
          --unit) UNIT=$2 ;;
          --display-group) DISPLAY_GROUP=$2 ;;
          --cms-url) CMS_URL=$2 ;;
          --alert-url) ALERT_URL=$2 ;;
          --image-dir) IMAGE_DIR=$2 ;;
          --disk) DISK=$2 ;;
          --confirm-erase) CONFIRM_ERASE=$2 ;;
        esac
        shift
        ;;
      *) die "Unknown option '$1'. See --help." ;;
    esac
    shift
  done
  if ((CONFIG_ONLY && DRY_RUN)); then die 'Use either --config-only or --dry-run, not both.'; fi
}

# --- Tools -------------------------------------------------------------------

check_tools() {
  local tool missing=()
  local needed=(python3 lsblk findmnt mountpoint)
  if ((!CONFIG_ONLY)); then needed+=(gh xz sha256sum debugfs); fi
  if ((!DRY_RUN)); then needed+=(flock dd cmp awk); fi
  for tool in "${needed[@]}"; do
    command -v "${tool}" >/dev/null && continue
    [[ "${tool}" == debugfs && -x /usr/sbin/debugfs ]] && continue
    missing+=("${tool}")
  done
  if ((${#missing[@]})); then
    die "Missing tools: ${missing[*]}. See 'Install the tools' in ops/runbooks/install-player-linux.md."
  fi
  python3 -c 'import sys; sys.exit(sys.version_info < (3, 10))' || die 'Python 3.10 or newer is required.'
  if ((!CONFIG_ONLY)); then
    gh auth status >/dev/null 2>&1 || die 'GitHub CLI is not signed in. Run: gh auth login'
  fi
}

get_root() {
  if ((EUID == 0)); then
    [[ -z "${SUDO_USER:-}" ]] || die 'Run this as your normal user, without sudo. It asks for sudo itself.'
    return
  fi
  command -v sudo >/dev/null || die 'sudo is required to write to the card.'
  echo 'Writing to the card needs administrator rights, so sudo may ask for your password.'
  sudo -v || die 'sudo was refused.'
  SUDO=(sudo)
  # Keep sudo valid so there are no more questions once the write starts.
  (while sleep 50 && kill -0 $$ 2>/dev/null; do sudo -n -v || exit; done) </dev/null >/dev/null 2>&1 &
  HELPER_PIDS+=($!)
}

keep_awake() {
  command -v systemd-inhibit >/dev/null || return 0
  systemd-inhibit --what=idle:sleep --who='prepare-kiosk-card' --why='Writing a kiosk card' \
    tail --pid=$$ -f /dev/null </dev/null >/dev/null 2>&1 &
  HELPER_PIDS+=($!)
}

# --- Prompts -----------------------------------------------------------------

# read_setting <variable> <label> <given> <default> <pattern> <hint>
read_setting() {
  local variable=$1 label=$2 given=$3 default=$4 pattern=$5 hint=$6 value
  if [[ -n "${given}" ]]; then
    [[ "${given}" =~ ${pattern} ]] || die "${label} '${given}' is not valid. ${hint}"
    printf -v "${variable}" '%s' "${given}"
    return
  fi
  while true; do
    read -r -p "${label}${default:+ [${default}]}: " value || die 'Input ended early. Nothing was written.'
    value=${value:-${default}}
    if [[ "${value}" =~ ${pattern} ]]; then
      printf -v "${variable}" '%s' "${value}"
      return
    fi
    echo "  Not valid. ${hint}"
  done
}

secret_problem() {
  local value=$1 pattern=$2 hint=$3 printable='^[!-~]+$'
  if [[ -z "${value}" ]]; then
    echo 'Nothing was entered.'
  elif [[ ! "${value}" =~ ${printable} ]]; then
    echo 'It contains a space or control character. Paste it again.'
  elif [[ ! "${value}" =~ ${pattern} ]]; then
    echo "${hint}"
  fi
}

# read_secret <name> <label> <pattern> <hint>
read_secret() {
  local name=$1 label=$2 pattern=$3 hint=$4 value problem
  if [[ -n "${!name:-}" ]]; then
    value=${!name}
    unset "${name}"
    problem=$(secret_problem "${value}" "${pattern}" "${hint}")
    [[ -z "${problem}" ]] || die "${name} from the environment is not valid. ${problem}"
    echo "${label}: using ${name} from the environment"
    SECRETS[${name}]=${value}
    return
  fi
  while true; do
    read -r -s -p "${label} (hidden): " value || die 'Input ended early. Nothing was written.'
    echo
    problem=$(secret_problem "${value}" "${pattern}" "${hint}")
    if [[ -z "${problem}" ]]; then
      echo "  Received ${#value} characters."
      SECRETS[${name}]=${value}
      return
    fi
    echo "  ${problem}"
  done
}

# --- Config generator --------------------------------------------------------

# Runs in a subshell, so the keys reach only the generator's environment.
run_generator() (
  args=(--location "${LOCATION}" --unit "${UNIT}" --display-group "${DISPLAY_GROUP}" --cms-url "${CMS_URL}")
  if [[ -n "${ALERT_URL}" ]]; then args+=(--alert-lambda-url "${ALERT_URL}"); fi
  for name in "${!SECRETS[@]}"; do export "${name}=${SECRETS[${name}]}"; done
  exec python3 "${GENERATOR}" "${args[@]}" "$@"
)

tailscale_fallback() {
  echo "If ${KIOSK_NAME} is still in Tailscale, remove it in the admin console before first boot."
  echo "Otherwise the new node may join as ${KIOSK_NAME}-1."
}

confirm_cms_key() {
  local from_env=$1 json status detail
  while true; do
    json=$(CMS_KEY="${SECRETS[CMS_KEY]}" python3 "${CMS_KEY_HELPER}" --cms-url "${CMS_URL}" 2>/dev/null) || true
    status=$(python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("status") or "")' <<<"${json}" 2>/dev/null || true)
    detail=$(python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("detail") or "")' <<<"${json}" 2>/dev/null || true)
    if [[ "${status}" == ok ]]; then
      echo 'CMS key: accepted by the CMS'
      return 0
    fi
    if [[ "${status}" == unreachable ]]; then
      echo "CMS key: not checked. ${detail:-CMS could not be reached.}"
      echo 'The card will still be written. If the display never appears in CMS, flash again with the CMS key from Xibo Settings.'
      return 0
    fi
    if ((from_env)); then
      die "CMS_KEY from the environment was rejected. ${detail:-CMS rejected the server key.}"
    fi
    echo "  ${detail:-CMS rejected the server key. Use the CMS key from Xibo Settings, not the kiosk password.}"
    unset 'SECRETS[CMS_KEY]'
    read_secret CMS_KEY 'CMS key from Xibo Settings' '.' ''
  done
}

# Best-effort: never fail flashing if Tailscale cannot be queried.
offer_tailscale_reuse() {
  local json available count source line answer api_key delete_json unattended=0
  if [[ -n "${CONFIRM_ERASE}" ]]; then unattended=1; fi

  json=$(TAILSCALE_API_KEY="${TAILSCALE_API_KEY_SAVED}" python3 "${TAILSCALE_HELPER}" lookup --hostname "${KIOSK_NAME}" 2>/dev/null) ||
    json='{"available":false,"matches":[]}'
  available=$(python3 -c 'import json,sys; d=json.load(sys.stdin); print("yes" if d.get("available") else "no")' <<<"${json}")
  count=$(python3 -c 'import json,sys; d=json.load(sys.stdin); print(len(d.get("matches") or []))' <<<"${json}")
  source=$(python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("source") or "none")' <<<"${json}")

  if [[ "${available}" != yes ]]; then
    echo "Tailscale name check skipped. This PC could not see the tailnet."
    return 0
  fi
  if [[ "${count}" == 0 ]]; then
    echo "No existing Tailscale machine named ${KIOSK_NAME}."
    return 0
  fi

  echo "Tailscale already has a machine for ${KIOSK_NAME} (via ${source}):"
  while IFS= read -r line; do
    [[ -n "${line}" ]] && echo "  ${line}"
  done < <(python3 -c '
import json, sys
d = json.load(sys.stdin)
for m in d.get("matches") or []:
    tags = ",".join(m.get("tags") or []) or "(no tags)"
    seen = m.get("lastSeen") or "unknown"
    print("%s  last seen %s  tags %s" % (m.get("hostname") or m.get("name"), seen, tags))
' <<<"${json}")

  if ((DRY_RUN)); then
    echo "Dry run will not remove the existing Tailscale machine."
    tailscale_fallback
    return 0
  fi
  if ((unattended)); then
    echo "Unattended run will not remove the existing Tailscale machine."
    tailscale_fallback
    return 0
  fi

  read_setting answer 'Remove the existing Tailscale machine so this flash can reuse the name? (yes/no)' '' \
    'no' '^([Yy]|[Yy][Ee][Ss]|[Nn]|[Nn][Oo])$' 'Answer yes or no.'
  if [[ "${answer}" != [Yy]* ]]; then
    tailscale_fallback
    return 0
  fi

  api_key="${TAILSCALE_API_KEY_SAVED}"
  if [[ -z "${api_key}" ]]; then
    echo 'Removing a Tailscale machine needs a Tailscale API key (tskey-api-...).'
    read -r -s -p 'Tailscale API key (hidden, Enter to skip): ' api_key || true
    echo
  fi
  if [[ -z "${api_key}" ]]; then
    echo 'No API key entered. The existing Tailscale machine was left in place.'
    tailscale_fallback
    return 0
  fi
  if [[ ! "${api_key}" =~ ^tskey-api- ]]; then
    echo 'That value is not a Tailscale API key. The existing machine was left in place.'
    tailscale_fallback
    return 0
  fi

  delete_json=$(TAILSCALE_API_KEY="${api_key}" python3 "${TAILSCALE_HELPER}" delete --hostname "${KIOSK_NAME}" 2>/dev/null) ||
    delete_json='{"ok":false}'
  api_key=''
  TAILSCALE_API_KEY_SAVED=''
  if python3 -c 'import json,sys; d=json.load(sys.stdin); raise SystemExit(0 if d.get("ok") else 1)' <<<"${delete_json}"; then
    echo "Removed the existing Tailscale machine for ${KIOSK_NAME}."
    return 0
  fi
  echo 'Could not remove the existing Tailscale machine.'
  tailscale_fallback
}

# --- Image -------------------------------------------------------------------

select_image() {
  local newest answer='' found
  if [[ -n "${RELEASE_TAG}" && -n "${SOAK_RUN_ID}" ]]; then
    die 'Use either --release-tag or --soak-run-id, not both.'
  fi
  if [[ -z "${RELEASE_TAG}${SOAK_RUN_ID}" ]]; then
    newest=$(gh api 'repos/{owner}/{repo}/releases?per_page=100' --jq \
      '[.[] | select((.tag_name | startswith("player-image-v")) and (.draft | not) and (.prerelease | not))][0].tag_name // empty') ||
      die 'Could not list GitHub releases.'
    if [[ -n "${newest}" ]]; then
      read_setting answer 'Image: Enter for the approved release, or a soak run ID (test kiosks only)' '' \
        "${newest}" '^(player-image-v[0-9A-Za-z.+-]+|[0-9]+)$' 'Enter a player-image-v tag or a numeric run ID.'
    else
      echo 'No approved player-image-v release exists yet, so only a soak (test) build can be used.'
      echo 'Find a run ID with: gh run list --workflow=player-image.yml --status success'
      read_setting answer 'Soak run ID (test kiosks only)' '' '' '^[0-9]+$' 'Enter the numeric run ID.'
    fi
    if [[ "${answer}" =~ ^[0-9]+$ ]]; then SOAK_RUN_ID=${answer}; else RELEASE_TAG=${answer}; fi
  fi

  if [[ -n "${RELEASE_TAG}" ]]; then
    [[ "${RELEASE_TAG}" =~ ^player-image-v[0-9A-Za-z.+-]+$ ]] || die "'${RELEASE_TAG}' is not a player-image-v tag."
    IMAGE_NAME=${RELEASE_TAG}
    IMAGE_KIND='approved release'
    return
  fi
  [[ "${SOAK_RUN_ID}" =~ ^[0-9]+$ ]] || die 'The soak run ID must be numeric.'
  found=$(gh api "repos/{owner}/{repo}/actions/runs/${SOAK_RUN_ID}/artifacts" --jq \
    '[.artifacts[] | select(.name | test("^mmek-kiosk-[0-9A-Za-z.+-]+$"))][0] // empty | "\(.name) \(.expired)"') ||
    die "Could not read artifacts for run ${SOAK_RUN_ID}."
  [[ -n "${found}" ]] || die "Run ${SOAK_RUN_ID} has no mmek-kiosk image."
  [[ "${found}" == *' false' ]] ||
    die "The image from run ${SOAK_RUN_ID} has expired. Run the Player image workflow again."
  IMAGE_NAME=${found% *}
  IMAGE_KIND='SOAK BUILD - test kiosks only'
}

# Sets IMAGE and succeeds only when every file listed in sha256sums.txt matches.
verify_image() {
  local dir=$1 line expected file actual image=''
  local entry='^([0-9a-fA-F]{64})[[:space:]]+\*?([^/\\:]+)$'
  [[ -f "${dir}/sha256sums.txt" ]] || return 1
  while IFS= read -r line || [[ -n "${line}" ]]; do
    line=${line%$'\r'}
    [[ -n "${line}" ]] || continue
    [[ "${line}" =~ ${entry} ]] || return 1
    expected=${BASH_REMATCH[1],,}
    file="${dir}/${BASH_REMATCH[2]}"
    [[ -f "${file}" ]] || return 1
    actual=$(sha256sum <"${file}") || return 1
    if [[ "${actual%% *}" != "${expected}" ]]; then
      echo "  Hash mismatch: ${file##*/}"
      return 1
    fi
    if [[ "${file}" == *.img.xz ]]; then image=${file}; fi
  done <"${dir}/sha256sums.txt"
  [[ -n "${image}" ]] || return 1
  IMAGE=${image}
}

get_image() {
  local dir="${IMAGE_DIR}/${IMAGE_NAME}"
  if verify_image "${dir}"; then
    echo "Using the verified copy already in ${dir}"
    return
  fi
  rm -rf -- "${dir}"
  mkdir -p -- "${dir}"
  echo "Downloading about 1 GB to ${dir}"
  if [[ -n "${RELEASE_TAG}" ]]; then
    gh release download "${RELEASE_TAG}" --dir "${dir}"
  else
    gh run download "${SOAK_RUN_ID}" --name "${IMAGE_NAME}" --dir "${dir}"
  fi || die 'The image download failed. Check the network and run the script again.'
  verify_image "${dir}" ||
    die "The downloaded image does not match sha256sums.txt. Delete ${dir} and try again."
}

assert_image_lf() {
  python3 "${REPO_ROOT}/ops/players/scripts/check_kiosk_image_lf.py" "${IMAGE}" ||
    die 'The image has CRLF kiosk files, or the LF scan could not read it. Do not flash this image. Wait for a rebuild from LF sources.'
}

# --- Disk --------------------------------------------------------------------

disk_field() {
  local value
  value=$(lsblk -dbno "$1" "$2" 2>/dev/null) || true
  read -r value <<<"${value}" || true
  echo "${value}"
}

disk_mounts() {
  local node
  {
    lsblk -nro MOUNTPOINT "$1"
    while IFS= read -r node; do
      findmnt -nro TARGET -S "${node}" || true
    done < <(lsblk -nrpo NAME "$1")
  } | sed '/^$/d' | sort -u
}

# True for USB card readers and sticks, and for SD cards in built-in readers. USB hard
# drives, internal eMMC, and any disk mounted outside the usual media folders are refused.
is_card() {
  local disk=$1 name=${1##*/} size mount
  [[ "$(disk_field TYPE "${disk}")" == disk ]] || return 1
  size=$(disk_field SIZE "${disk}")
  [[ "${size}" =~ ^[0-9]+$ ]] && ((size >= MIN_CARD_BYTES)) || return 1
  if [[ "${name}" == mmcblk* ]]; then
    [[ "$(cat "/sys/block/${name}/device/type" 2>/dev/null)" == SD ]] || return 1
  else
    [[ "$(disk_field TRAN "${disk}")" == usb && "$(disk_field RM "${disk}")" == 1 ]] || return 1
  fi
  while IFS= read -r mount; do
    case "${mount}" in
      /media/* | /run/media/* | /mnt | /mnt/*) ;;
      *) return 1 ;;
    esac
  done < <(disk_mounts "${disk}")
}

list_cards() {
  local disk
  while IFS= read -r disk; do
    if is_card "${disk}"; then echo "${disk}"; fi
  done < <(lsblk -dnrpo NAME)
}

disk_label() {
  local model mounts
  model=$(disk_field MODEL "$1")
  mounts=$(disk_mounts "$1" | paste -sd ' ' -)
  printf '%s, %d GB, mounted at %s' "${model:-Unnamed card}" \
    "$(($(disk_field SIZE "$1") / 1073741824))" "${mounts:-(none)}"
}

disk_fingerprint() {
  local field
  for field in NAME SIZE MODEL SERIAL TRAN PTUUID; do printf '%s|' "$(disk_field "${field}" "$1")"; done
  # Changes whenever media or a device is swapped (Linux 5.15+).
  cat "/sys/block/${1##*/}/diskseq" 2>/dev/null || true
}

select_disk() {
  local cards=() card answer
  mapfile -t cards < <(list_cards)
  if [[ -n "${DISK}" ]]; then
    [[ "${DISK}" == /dev/* ]] || DISK="/dev/${DISK}"
    for card in "${cards[@]}"; do [[ "${card}" != "${DISK}" ]] || return 0; done
    die "${DISK} is not a removable card of 8 GB or more. Refusing to use it."
  fi
  if ((!${#cards[@]})); then
    if grep -qi microsoft /proc/version; then
      die 'WSL cannot see card readers. Use the Windows runbook: ops/runbooks/install-player-windows.md'
    fi
    die 'No removable card of 8 GB or more was found. Insert the microSD card and run the script again.'
  fi
  printf '\nRemovable cards:\n'
  for card in "${cards[@]}"; do echo "  ${card}: $(disk_label "${card}")"; done
  while true; do
    read -r -p 'Disk: ' answer || die 'Input ended early. Nothing was written.'
    [[ "${answer}" == /dev/* ]] || answer="/dev/${answer}"
    for card in "${cards[@]}"; do
      if [[ "${card}" == "${answer}" ]]; then DISK=${card}; return; fi
    done
    echo '  Choose a disk from the list, such as /dev/sdb.'
  done
}

unmount_disk() {
  local node
  while IFS= read -r node; do
    while findmnt -nro TARGET -S "${node}" >/dev/null; do
      as_root umount "${node}" || return 1
    done
  done < <(lsblk -nrpo NAME "${DISK}")
}

write_card() {
  local size i
  if ! is_card "${DISK}" || [[ "$(disk_fingerprint "${DISK}")" != "${FINGERPRINT}" ]]; then
    die 'The selected disk changed after you confirmed it. Nothing was written. Run the script again.'
  fi
  size=$(xz --robot --list "${IMAGE}" | awk '$1 == "totals" { print $5 }')
  [[ "${size}" =~ ^[0-9]+$ ]] || die 'Could not read the image size. Nothing was written.'
  ((size <= $(disk_field SIZE "${DISK}"))) || die 'The image is larger than this card. Nothing was written.'
  unmount_disk || die 'The card is in use. Close any windows showing it and run the script again.'

  # The lock stops the desktop mounting the card between the write and the check.
  # shellcheck disable=SC2016  # expanded by the inner shell
  as_root flock -x -w 30 "${DISK}" bash -c '
    set -euo pipefail
    image=$1 disk=$2 size=$3
    echo "Writing"
    xz -dc -- "${image}" | dd of="${disk}" bs=4M iflag=fullblock oflag=direct conv=fsync status=progress
    echo "Verifying"
    blockdev --flushbufs "${disk}"
    dd if="${disk}" bs=4M iflag=direct,count_bytes count="${size}" status=progress |
      cmp - <(xz -dc -- "${image}")
  ' _ "${IMAGE}" "${DISK}" "${size}" ||
    die 'Writing or verifying failed. Do not use this card until a write succeeds.'

  for ((i = 0; i < 10; i++)); do
    if as_root blockdev --rereadpt "${DISK}" 2>/dev/null; then break; fi
    sleep 1
  done
}

# Mounts the FAT boot partition privately, so only this user can read the keys.
mount_boot() {
  local part deadline=$((SECONDS + 60))
  MOUNT_DIR=$(mktemp -d)
  while ((SECONDS < deadline)); do
    if command -v udevadm >/dev/null; then udevadm settle --timeout=10 || true; fi
    if unmount_disk; then
      while IFS= read -r part; do
        [[ "$(as_root blkid -p -s TYPE -o value "${part}" 2>/dev/null)" == vfat ]] || continue
        as_root mount -t vfat -o "uid=$(id -u),gid=$(id -g),umask=077,nosuid,nodev,noexec" \
          "${part}" "${MOUNT_DIR}" || continue
        if [[ -f "${MOUNT_DIR}/config.txt" && -f "${MOUNT_DIR}/cmdline.txt" ]]; then
          BOOT_PART=${part}
          return
        fi
        as_root umount "${MOUNT_DIR}"
      done < <(lsblk -nrpo NAME,TYPE "${DISK}" | awk '$2 == "part" { print $1 }')
    fi
    sleep 2
  done
  die "No Raspberry Pi boot partition (with config.txt) was found on ${DISK}. Reinsert the card, then run again with --config-only."
}

write_conf() {
  local path="${MOUNT_DIR}/kiosk.conf" line name
  local -A found=() expected=()
  if [[ -f "${path}" ]] && grep -qF 'Consumed by first-boot-kiosk' "${path}"; then
    die 'This card has already completed first boot, so a new kiosk.conf would be ignored. Flash it again without --config-only.'
  fi
  run_generator --conf-only "${path}" >/dev/null ||
    die 'kiosk.conf could not be written. Run again with --config-only.'
  sync "${path}"

  if grep -q $'\r' "${path}"; then die 'kiosk.conf has Windows line endings. Do not boot this card.'; fi
  while IFS= read -r line; do
    if [[ "${line}" == ?*=* ]]; then found[${line%%=*}]=${line#*=}; fi
  done <"${path}"
  expected=([HOSTNAME]=${KIOSK_NAME} [CMS_URL]=${CMS_URL} [DISPLAY_GROUP]=${DISPLAY_GROUP})
  for name in "${!SECRETS[@]}"; do expected[${name}]=${SECRETS[${name}]}; done
  if [[ -n "${ALERT_URL}" ]]; then expected[ALERT_LAMBDA_URL]=${ALERT_URL}; fi
  for name in "${!expected[@]}"; do
    [[ "${found[${name}]:-}" == "${expected[${name}]}" ]] ||
      die "kiosk.conf on the card has a wrong or missing ${name}. Run again with --config-only."
  done
  echo "Wrote and checked kiosk.conf on ${BOOT_PART} (${#expected[@]} settings, keys not shown)"
}

release_card() {
  sync
  as_root umount "${MOUNT_DIR}" || die 'The card could not be unmounted. Shut down the PC before removing it.'
  rmdir "${MOUNT_DIR}"
  MOUNT_DIR=''
  if ((NO_EJECT)); then
    echo 'Card not ejected (--no-eject).'
    return
  fi
  step 'Ejecting'
  if ! unmount_disk; then
    echo "The card is still in use. Close any windows showing it, then run: sudo umount ${DISK}*"
  elif command -v eject >/dev/null && as_root eject "${DISK}" 2>/dev/null; then
    echo 'Card ejected. You can remove it now.'
  else
    echo 'Card unmounted. You can remove it now.'
  fi
}

# --- Main --------------------------------------------------------------------

main() {
  local slug='^[a-z0-9]+(-[a-z0-9]+)*$' alerts='' phrase validated
  local slug_hint='Use lowercase letters, numbers and hyphens, such as lobby or classroom-a.'

  TAILSCALE_API_KEY_SAVED="${TAILSCALE_API_KEY:-}"
  export -n CMS_KEY TS_AUTHKEY ALERT_INGEST_TOKEN TAILSCALE_API_KEY # keep keys away from gh, sudo and dd
  parse_args "$@"
  trap cleanup EXIT
  trap 'exit 130' INT TERM
  cd "${REPO_ROOT}"

  step 'Checking tools'
  check_tools
  if ((!DRY_RUN)); then get_root; fi
  keep_awake
  echo 'OK'

  step 'Settings (press Enter to accept a [default])'
  if ((!CONFIG_ONLY)); then select_image; fi
  read_setting LOCATION 'Location' "${LOCATION}" '' "${slug}" "${slug_hint}"
  read_setting UNIT 'Unit number' "${UNIT}" '' '^[0-9]{1,3}$' 'Enter a number such as 01.'
  read_setting DISPLAY_GROUP 'Display group' "${DISPLAY_GROUP}" "${LOCATION}" "${slug}" "${slug_hint}"
  read_setting CMS_URL 'CMS URL' "${CMS_URL}" "${DEFAULT_CMS_URL}" '^https?://[A-Za-z0-9.:/_-]+$' \
    'Enter a full https:// address.'
  while [[ "${CMS_URL}" == */ ]]; do CMS_URL=${CMS_URL%/}; done
  cms_key_from_env=0
  [[ -n "${CMS_KEY:-}" ]] && cms_key_from_env=1
  read_secret CMS_KEY 'CMS key from Xibo Settings' '.' ''
  confirm_cms_key "${cms_key_from_env}"
  read_secret TS_AUTHKEY 'Tailscale player key' '^tskey-auth-' \
    'It must start with tskey-auth- (a tag:mmek-players auth key).'
  if [[ -n "${ALERT_URL}" ]]; then
    read_setting ALERT_URL 'Alert URL' "${ALERT_URL}" '' '^https://[^[:space:]]+$' 'It must start with https://'
  elif ((!SKIP_ALERTS)); then
    read_setting alerts 'Set up failure alerts? (yes/no)' '' 'no' '^([Yy]|[Yy][Ee][Ss]|[Nn]|[Nn][Oo])$' \
      'Answer yes or no.'
    if [[ "${alerts}" == [Yy]* ]]; then
      read_setting ALERT_URL 'Alert URL' '' '' '^https://[^[:space:]]+$' \
        'Enter the https:// admin-alert Function URL.'
    fi
  fi
  if [[ -n "${ALERT_URL}" ]]; then read_secret ALERT_INGEST_TOKEN 'Alert token' '.' ''; fi

  validated=$(run_generator --validate-only) ||
    die 'The config generator rejected these settings (see the error above).'
  KIOSK_NAME=${validated#ok }
  step "Checking Tailscale for ${KIOSK_NAME}"
  offer_tailscale_reuse
  select_disk
  FINGERPRINT=$(disk_fingerprint "${DISK}")

  step 'Summary'
  if ((CONFIG_ONLY)); then
    echo 'Image:         unchanged (--config-only)'
  else
    echo "Image:         ${IMAGE_NAME} (${IMAGE_KIND})"
  fi
  echo "Hostname:      ${KIOSK_NAME}"
  echo "Display group: ${DISPLAY_GROUP}"
  echo "CMS URL:       ${CMS_URL}"
  echo "Alerts:        $([[ -n "${ALERT_URL}" ]] && echo yes || echo no)"
  echo "Disk:          ${DISK}: $(disk_label "${DISK}")"

  if ((!CONFIG_ONLY)); then
    phrase="ERASE ${DISK}"
    if [[ -z "${CONFIRM_ERASE}" ]]; then
      printf '\nEverything on %s will be permanently erased.\n' "${DISK}"
      read -r -p "Type ${phrase} to continue: " CONFIRM_ERASE || true
    fi
    [[ "${CONFIRM_ERASE}" == "${phrase}" ]] || die "Not confirmed (expected '${phrase}'). Nothing was written."

    step 'Downloading and verifying the image'
    get_image
    echo "Verified ${IMAGE##*/}"

    step 'Scanning the image for LF-only kiosk files'
    assert_image_lf

    if ((DRY_RUN)); then
      step "Dry run complete. Nothing was written to ${DISK}."
      return
    fi

    step "Writing and verifying ${DISK} (do not remove the card)"
    write_card
    printf '\nImage written and verified.\n'
  fi

  step 'Writing kiosk.conf to the card'
  mount_boot
  write_conf
  release_card

  step "Done: ${KIOSK_NAME}"
  echo 'The card holds the keys in plain text until first boot. Treat it like a password.'
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
