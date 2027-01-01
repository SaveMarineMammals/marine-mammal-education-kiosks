<#
.SYNOPSIS
  Prepare a kiosk microSD card on Windows 11: prompt, download, verify, scan for LF-only kiosk files, flash, configure, eject.

.DESCRIPTION
  Run from Terminal (Admin) with no parameters and answer the prompts:

    powershell -ExecutionPolicy Bypass -File ops\players\scripts\prepare-kiosk-card.ps1

  All questions are asked before the card is erased. Secrets are held in memory and
  written only to the card. Secrets cannot be passed as parameters; for unattended
  use, set CMS_KEY, TS_AUTHKEY and (with -AlertUrl) ALERT_INGEST_TOKEN in the environment.
  Optional TAILSCALE_API_KEY lets the script look up an existing tailnet machine.
  Without it, the script uses the local Tailscale app if that app is installed.

  Linux version: prepare-kiosk-card.sh. Keep the prompts, order and options in step.
  Runbook: ops/runbooks/install-player-windows.md
#>
[CmdletBinding()]
param(
    [string]$Location,
    [string]$Unit,
    [string]$DisplayGroup,
    [string]$CmsUrl,
    [string]$AlertUrl,
    [switch]$SkipAlerts,
    [string]$ReleaseTag,                 # approved release, e.g. player-image-v1.0.5
    [string]$SoakRunId,                  # test build from a Player image workflow run
    [string]$ImageDir = (Join-Path $env:USERPROFILE 'Downloads\mmek-images'),
    [int]$DiskNumber = -1,
    [string]$ConfirmErase,               # must equal "ERASE <disk number>"
    [switch]$ConfigOnly,                 # rewrite kiosk.conf on a flashed, never-booted card
    [switch]$DryRun,                     # do everything except write to the card
    [switch]$NoEject
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$DefaultCmsUrl = 'https://server.kiosks.local.belize.savemarinemammals.com'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
$Generator = Join-Path $RepoRoot 'ops\players\image\generate_kiosk_config.py'
$TailscaleHelper = Join-Path $PSScriptRoot 'tailscale_devices.py'
$CmsKeyHelper = Join-Path $PSScriptRoot 'verify_cms_key.py'
$script:Secrets = @{}

function Write-Step([string]$Message) { Write-Host "`n==> $Message" -ForegroundColor Cyan }

function Test-Admin {
    $p = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# --- Tools -----------------------------------------------------------------

function Find-Python {
    foreach ($candidate in @(@('python'), @('py', '-3'))) {
        if (-not (Get-Command $candidate[0] -ErrorAction SilentlyContinue)) { continue }
        $prefix = @($candidate | Select-Object -Skip 1)
        $ok = & $candidate[0] @prefix -c 'import sys; print(sys.version_info >= (3, 10))'
        if ($LASTEXITCODE -eq 0 -and "$ok".Trim() -eq 'True') { return , $candidate }
    }
    throw 'Python 3.10 or newer was not found. Run: winget install --id Python.Python.3.12 --exact   then open a new terminal.'
}

function Find-Imager {
    foreach ($path in @(
            (Join-Path $env:ProgramFiles 'Raspberry Pi Ltd\Imager\rpi-imager.exe'),
            (Join-Path ${env:ProgramFiles(x86)} 'Raspberry Pi Ltd\Imager\rpi-imager.exe'),
            (Join-Path ${env:ProgramFiles(x86)} 'Raspberry Pi Imager\rpi-imager.exe'))) {
        if (Test-Path -LiteralPath $path) { return $path }
    }
    throw 'Raspberry Pi Imager was not found. Run: winget install --id RaspberryPiFoundation.RaspberryPiImager --exact'
}

function Assert-GitHubCli {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        throw 'GitHub CLI was not found. Run: winget install --id GitHub.cli --exact   then open a new terminal.'
    }
    & gh auth status | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'GitHub CLI is not signed in. Run: gh auth login' }
}

function ConvertTo-WslPath([string]$Path) {
    $full = [IO.Path]::GetFullPath($Path)
    $out = & wsl -e wslpath -a $full
    if ($LASTEXITCODE -ne 0 -or -not "$out".Trim()) {
        throw "WSL could not read $full. Install Ubuntu in WSL, then run the script again."
    }
    return "$out".Trim()
}

function Assert-WslImageScan {
    if (-not (Get-Command wsl -ErrorAction SilentlyContinue)) {
        throw 'WSL was not found. Install WSL with Ubuntu so the script can scan the downloaded image for LF-only kiosk files. The card reader stays on Windows.'
    }
    & wsl -e python3 -c 'import lzma, sys; sys.exit(sys.version_info < (3, 10))' | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw 'WSL is installed but Python 3.10 or newer is not available there. Install Ubuntu in WSL, then run: wsl -e sudo apt install -y python3 e2fsprogs'
    }
    & wsl -e bash -lc 'command -v debugfs >/dev/null || test -x /usr/sbin/debugfs' | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw 'WSL is missing debugfs. Run: wsl -e sudo apt install -y e2fsprogs'
    }
}

function Assert-ImageLf([string]$Image) {
    $scanner = Join-Path $PSScriptRoot 'check_kiosk_image_lf.py'
    $wslScanner = ConvertTo-WslPath $scanner
    $wslImage = ConvertTo-WslPath $Image
    & wsl -e python3 $wslScanner $wslImage
    if ($LASTEXITCODE -ne 0) {
        throw 'The image has CRLF kiosk files, or the LF scan could not read it. Do not flash this image. Wait for a rebuild from LF sources.'
    }
}

# --- Prompts ---------------------------------------------------------------

function Read-Setting([string]$Label, [string]$Given, [string]$Default, [string]$Pattern, [string]$Hint) {
    if ($Given) {
        if ($Given -cnotmatch $Pattern) { throw "$Label '$Given' is not valid. $Hint" }
        return $Given
    }
    $prompt = $Label
    if ($Default) { $prompt = "$Label [$Default]" }
    while ($true) {
        $value = "$(Read-Host $prompt)".Trim()
        if (-not $value) { $value = $Default }
        if ($value -cmatch $Pattern) { return $value }
        Write-Host "  Not valid. $Hint" -ForegroundColor Yellow
    }
}

function Get-SecretProblem([string]$Value, [string]$Pattern, [string]$Hint) {
    if (-not $Value) { return 'Nothing was entered.' }
    if ($Value -cnotmatch '^[\x21-\x7E]+$') {
        return 'It contains a space or control character. If Ctrl+V did not paste, right-click to paste instead.'
    }
    if ($Value -cnotmatch $Pattern) { return $Hint }
    return ''
}

function Read-Secret([string]$Name, [string]$Label, [string]$Pattern, [string]$Hint) {
    $fromEnv = [Environment]::GetEnvironmentVariable($Name, 'Process')
    if ($fromEnv) {
        # Move it out of the environment so gh and Imager do not inherit it.
        [Environment]::SetEnvironmentVariable($Name, $null, 'Process')
        $fromEnv = $fromEnv.Trim()
        $problem = Get-SecretProblem $fromEnv $Pattern $Hint
        if ($problem) { throw "$Name from the environment is not valid. $problem" }
        Write-Host "${Label}: using $Name from the environment"
        $script:Secrets[$Name] = $fromEnv
        return
    }
    while ($true) {
        $secure = Read-Host "$Label (hidden)" -AsSecureString
        $value = (New-Object Net.NetworkCredential('', $secure)).Password.Trim()
        $problem = Get-SecretProblem $value $Pattern $Hint
        if (-not $problem) {
            Write-Host "  Received $($value.Length) characters."
            $script:Secrets[$Name] = $value
            return
        }
        Write-Host "  $problem" -ForegroundColor Yellow
    }
}

# --- Config generator ------------------------------------------------------

function Invoke-Python([string[]]$PythonArgs) {
    $prefix = @($script:Python | Select-Object -Skip 1)
    & $script:Python[0] @prefix @PythonArgs
}

function Write-TailscaleFallback {
    Write-Host "If $($script:KioskName) is still in Tailscale, remove it in the admin console before first boot."
    Write-Host "Otherwise the new node may join as $($script:KioskName)-1."
}

function Invoke-TailscaleHelper([string[]]$HelperArgs) {
    $out = Invoke-Python (@($TailscaleHelper) + $HelperArgs)
    if ($LASTEXITCODE -ne 0 -and -not "$out".Trim()) { return $null }
    try { return ("$out" | ConvertFrom-Json) } catch { return $null }
}

function Invoke-CmsKeyCheck {
    $previous = [Environment]::GetEnvironmentVariable('CMS_KEY', 'Process')
    [Environment]::SetEnvironmentVariable('CMS_KEY', $script:Secrets['CMS_KEY'], 'Process')
    try {
        $out = Invoke-Python @($CmsKeyHelper, '--cms-url', $script:CmsUrl)
        $code = $LASTEXITCODE
    }
    finally {
        [Environment]::SetEnvironmentVariable('CMS_KEY', $previous, 'Process')
    }
    $parsed = $null
    try { $parsed = ("$out" | ConvertFrom-Json) } catch { $parsed = $null }
    return @{ Code = $code; Result = $parsed }
}

function Confirm-CmsKey([bool]$FromEnv) {
    while ($true) {
        $check = Invoke-CmsKeyCheck
        $status = if ($check.Result) { [string]$check.Result.status } else { '' }
        $detail = if ($check.Result -and $check.Result.detail) { [string]$check.Result.detail } else { 'CMS key check failed.' }
        if ($status -eq 'ok') {
            Write-Host 'CMS key: accepted by the CMS'
            return
        }
        if ($status -eq 'unreachable') {
            Write-Host "CMS key: not checked. $detail" -ForegroundColor Yellow
            Write-Host 'The card will still be written. If the display never appears in CMS, flash again with the CMS key from Xibo Settings.'
            return
        }
        if ($FromEnv) { throw "CMS_KEY from the environment was rejected. $detail" }
        Write-Host "  $detail" -ForegroundColor Yellow
        $script:Secrets.Remove('CMS_KEY')
        Read-Secret 'CMS_KEY' 'CMS key from Xibo Settings' '.' ''
    }
}

# Best-effort: never fail flashing if Tailscale cannot be queried.
function Offer-TailscaleReuse {
    $unattended = [bool]$ConfirmErase
    $lookup = Invoke-TailscaleHelper @('lookup', '--hostname', $script:KioskName)
    if (-not $lookup -or -not $lookup.available) {
        Write-Host 'Tailscale name check skipped. This PC could not see the tailnet.'
        return
    }
    $found = @()
    if ($null -ne $lookup.matches) { $found = @($lookup.matches) }
    if ($found.Count -eq 0) {
        Write-Host "No existing Tailscale machine named $($script:KioskName)."
        return
    }

    Write-Host "Tailscale already has a machine for $($script:KioskName) (via $($lookup.source)):"
    foreach ($match in $found) {
        $tags = if ($match.tags) { ($match.tags -join ',') } else { '(no tags)' }
        $seen = if ($match.lastSeen) { $match.lastSeen } else { 'unknown' }
        $label = if ($match.hostname) { $match.hostname } else { $match.name }
        Write-Host "  $label  last seen $seen  tags $tags"
    }

    if ($DryRun) {
        Write-Host 'Dry run will not remove the existing Tailscale machine.'
        Write-TailscaleFallback
        return
    }
    if ($unattended) {
        Write-Host 'Unattended run will not remove the existing Tailscale machine.'
        Write-TailscaleFallback
        return
    }

    $answer = Read-Setting 'Remove the existing Tailscale machine so this flash can reuse the name? (yes/no)' '' `
        'no' '^(?i:y|yes|n|no)$' 'Answer yes or no.'
    if ($answer -notmatch '^y') {
        Write-TailscaleFallback
        return
    }

    $apiKey = [Environment]::GetEnvironmentVariable('TAILSCALE_API_KEY', 'Process')
    if (-not $apiKey) {
        Write-Host 'Removing a Tailscale machine needs a Tailscale API key (tskey-api-...).'
        $secure = Read-Host 'Tailscale API key (hidden, Enter to skip)' -AsSecureString
        $apiKey = (New-Object Net.NetworkCredential('', $secure)).Password.Trim()
    }
    if (-not $apiKey) {
        Write-Host 'No API key entered. The existing Tailscale machine was left in place.'
        Write-TailscaleFallback
        return
    }
    if ($apiKey -cnotmatch '^tskey-api-') {
        Write-Host 'That value is not a Tailscale API key. The existing machine was left in place.'
        Write-TailscaleFallback
        return
    }

    try {
        [Environment]::SetEnvironmentVariable('TAILSCALE_API_KEY', $apiKey, 'Process')
        $deleted = Invoke-TailscaleHelper @('delete', '--hostname', $script:KioskName)
    }
    finally {
        $apiKey = $null
        [Environment]::SetEnvironmentVariable('TAILSCALE_API_KEY', $null, 'Process')
    }
    if ($deleted -and $deleted.ok) {
        Write-Host "Removed the existing Tailscale machine for $($script:KioskName)."
        return
    }
    Write-Host 'Could not remove the existing Tailscale machine.'
    Write-TailscaleFallback
}

function Invoke-Generator([string[]]$OutputArgs) {
    $prefix = @($script:Python | Select-Object -Skip 1)
    $genArgs = @($Generator, '--location', $script:Location, '--unit', $script:Unit,
        '--display-group', $script:DisplayGroup, '--cms-url', $script:CmsUrl)
    if ($script:AlertUrl) { $genArgs += @('--alert-lambda-url', $script:AlertUrl) }
    $genArgs += $OutputArgs
    try {
        foreach ($name in $script:Secrets.Keys) {
            [Environment]::SetEnvironmentVariable($name, $script:Secrets[$name], 'Process')
        }
        $out = & $script:Python[0] @prefix @genArgs
        if ($LASTEXITCODE -ne 0) { throw 'The config generator rejected these settings (see the error above).' }
        return "$out"
    }
    finally {
        foreach ($name in @($script:Secrets.Keys)) {
            [Environment]::SetEnvironmentVariable($name, $null, 'Process')
        }
    }
}

# --- Image -----------------------------------------------------------------

function Select-Image {
    if ($script:ReleaseTag -and $script:SoakRunId) { throw 'Use either -ReleaseTag or -SoakRunId, not both.' }
    if (-not $script:ReleaseTag -and -not $script:SoakRunId) {
        $json = & gh release list --limit 100 --json 'tagName,isDraft,isPrerelease'
        if ($LASTEXITCODE -ne 0) { throw 'Could not list GitHub releases.' }
        $releases = "$json" | ConvertFrom-Json
        $newest = $releases | Where-Object {
            $_.tagName -match '^player-image-v' -and -not $_.isDraft -and -not $_.isPrerelease
        } | Select-Object -First 1
        if ($newest) {
            $answer = Read-Setting 'Image: Enter for the approved release, or a soak run ID (test kiosks only)' '' `
                $newest.tagName '^(player-image-v[0-9A-Za-z.+-]+|[0-9]+)$' 'Enter a player-image-v tag or a numeric run ID.'
        }
        else {
            Write-Host 'No approved player-image-v release exists yet, so only a soak (test) build can be used.' -ForegroundColor Yellow
            Write-Host 'Find a run ID with: gh run list --workflow=player-image.yml --status success'
            $answer = Read-Setting 'Soak run ID (test kiosks only)' '' '' '^[0-9]+$' 'Enter the numeric run ID.'
        }
        if ($answer -match '^[0-9]+$') { $script:SoakRunId = $answer } else { $script:ReleaseTag = $answer }
    }

    if ($script:ReleaseTag) {
        if ($script:ReleaseTag -cnotmatch '^player-image-v[0-9A-Za-z.+-]+$') { throw "'$($script:ReleaseTag)' is not a player-image-v tag." }
        return @{ Kind = 'approved release'; Name = $script:ReleaseTag }
    }
    if ($script:SoakRunId -notmatch '^[0-9]+$') { throw 'The soak run ID must be numeric.' }
    $json = & gh api "repos/{owner}/{repo}/actions/runs/$($script:SoakRunId)/artifacts"
    if ($LASTEXITCODE -ne 0) { throw "Could not read artifacts for run $($script:SoakRunId)." }
    $artifact = ("$json" | ConvertFrom-Json).artifacts | Where-Object { $_.name -match '^mmek-kiosk-[0-9A-Za-z.+-]+$' } | Select-Object -First 1
    if (-not $artifact) { throw "Run $($script:SoakRunId) has no mmek-kiosk image." }
    if ($artifact.expired) { throw "The image from run $($script:SoakRunId) has expired. Run the Player image workflow again." }
    return @{ Kind = 'SOAK BUILD - test kiosks only'; Name = $artifact.name }
}

# Returns the image path when every file listed in sha256sums.txt matches, otherwise $null.
function Get-VerifiedImage([string]$Dir) {
    $sums = Join-Path $Dir 'sha256sums.txt'
    if (-not (Test-Path -LiteralPath $sums)) { return $null }
    $image = $null
    foreach ($line in Get-Content -LiteralPath $sums) {
        if (-not $line.Trim()) { continue }
        if ($line -notmatch '^([0-9a-fA-F]{64})\s+\*?([^\\/:]+)$') { return $null }
        $expected = $Matches[1]
        $file = Join-Path $Dir $Matches[2].Trim()
        if (-not (Test-Path -LiteralPath $file)) { return $null }
        if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $expected) {
            Write-Host "  Hash mismatch: $(Split-Path -Leaf $file)" -ForegroundColor Yellow
            return $null
        }
        if ($file -like '*.img.xz') { $image = $file }
    }
    return $image
}

function Get-Image($Choice) {
    $dir = Join-Path $ImageDir $Choice.Name
    $image = Get-VerifiedImage $dir
    if ($image) { Write-Host "Using the verified copy already in $dir"; return $image }

    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Write-Host "Downloading about 1 GB to $dir"
    if ($script:ReleaseTag) { & gh release download $script:ReleaseTag --dir $dir | Out-Host }
    else { & gh run download $script:SoakRunId --name $Choice.Name --dir $dir | Out-Host }
    if ($LASTEXITCODE -ne 0) { throw 'The image download failed. Check the network and run the script again.' }

    $image = Get-VerifiedImage $dir
    if (-not $image) { throw "The downloaded image does not match sha256sums.txt. Delete $dir and try again." }
    return $image
}

# --- Disk ------------------------------------------------------------------

function Get-CardDisks {
    # Capability 7 = "supports removable media": card readers and sticks, not USB hard drives.
    $removable = @(Get-CimInstance Win32_DiskDrive | Where-Object { $_.Capabilities -contains 7 } | ForEach-Object { [int]$_.Index })
    return @(Get-Disk | Where-Object {
            "$($_.BusType)" -in @('USB', 'SD', 'MMC') -and $removable -contains [int]$_.Number -and
            -not $_.IsBoot -and -not $_.IsSystem -and $_.Size -ge 8GB
        })
}

function Get-DiskLetters([int]$Number) {
    $letters = @(Get-Partition -DiskNumber $Number -ErrorAction SilentlyContinue |
            Where-Object { [int][char]$_.DriveLetter -ne 0 } | ForEach-Object { "$($_.DriveLetter):" })
    if ($letters) { return ($letters -join ' ') }
    return '(none)'
}

function Get-DiskLabel($Disk) {
    return '{0}, {1:N0} GB, {2}, drive letters {3}' -f $Disk.FriendlyName.Trim(), ($Disk.Size / 1GB), $Disk.BusType, (Get-DiskLetters $Disk.Number)
}

# The serial number is left out: many card readers report junk.
function Get-DiskFingerprint($Disk) {
    return @($Disk.Number, $Disk.FriendlyName, $Disk.Size, $Disk.BusType, $Disk.PartitionStyle, $Disk.Signature, $Disk.Guid) -join '|'
}

function Select-CardDisk {
    $disks = Get-CardDisks
    if ($script:DiskNumber -ge 0) {
        $match = $disks | Where-Object { $_.Number -eq $script:DiskNumber }
        if (-not $match) { throw "Disk $($script:DiskNumber) is not a removable card of 8 GB or more. Refusing to use it." }
        return $match
    }
    if (-not $disks) { throw 'No removable card of 8 GB or more was found. Insert the microSD card and run the script again.' }
    Write-Host "`nRemovable cards:"
    foreach ($d in $disks) { Write-Host "  Disk $($d.Number): $(Get-DiskLabel $d)" }
    while ($true) {
        $answer = "$(Read-Host 'Disk number')".Trim()
        $match = $disks | Where-Object { "$($_.Number)" -eq $answer }
        if ($match) { return $match }
        Write-Host '  Choose a disk number from the list.' -ForegroundColor Yellow
    }
}

function Write-Card([string]$Imager, [string]$Image, $Disk) {
    $current = Get-CardDisks | Where-Object { $_.Number -eq $Disk.Number }
    if (-not $current -or (Get-DiskFingerprint $current) -ne (Get-DiskFingerprint $Disk)) {
        throw 'The selected disk changed after you confirmed it. Nothing was written. Run the script again.'
    }
    $imagerArgs = "--cli --disable-eject `"$Image`" \\.\PhysicalDrive$($Disk.Number)"
    $p = Start-Process -FilePath $Imager -ArgumentList $imagerArgs -Wait -PassThru -NoNewWindow
    if ($p.ExitCode -ne 0) {
        throw "Raspberry Pi Imager failed (exit code $($p.ExitCode)). Do not use this card until a write succeeds."
    }
}

# Finds the FAT boot partition and returns its root, such as E:\
function Get-BootRoot([int]$Number) {
    $deadline = (Get-Date).AddSeconds(60)
    do {
        Update-HostStorageCache
        foreach ($part in @(Get-Partition -DiskNumber $Number -ErrorAction SilentlyContinue)) {
            if ([int][char]$part.DriveLetter -eq 0) {
                if ("$($part.Type)" -notlike 'FAT*') { continue }
                try { $part | Add-PartitionAccessPath -AssignDriveLetter } catch { continue }
                $part = Get-Partition -DiskNumber $Number -PartitionNumber $part.PartitionNumber
                if ([int][char]$part.DriveLetter -eq 0) { continue }
            }
            $root = "$($part.DriveLetter):\"
            if ((Test-Path -LiteralPath "${root}config.txt") -and (Test-Path -LiteralPath "${root}cmdline.txt")) { return $root }
        }
        Start-Sleep -Seconds 2
    } while ((Get-Date) -lt $deadline)
    throw "No Raspberry Pi boot partition (with config.txt) was found on disk $Number. Reinsert the card, then run again with -ConfigOnly."
}

function Write-KioskConf([string]$Root) {
    $path = "${Root}kiosk.conf"
    if ((Test-Path -LiteralPath $path) -and (Select-String -LiteralPath $path -SimpleMatch 'Consumed by first-boot-kiosk' -Quiet)) {
        throw 'This card has already completed first boot, so a new kiosk.conf would be ignored. Flash it again without -ConfigOnly.'
    }
    Invoke-Generator @('--conf-only', $path) | Out-Null

    $bytes = [IO.File]::ReadAllBytes($path)
    if ($bytes -contains 13) { throw 'kiosk.conf has Windows line endings. Do not boot this card.' }
    $found = @{}
    foreach ($line in [Text.Encoding]::UTF8.GetString($bytes).Split("`n")) {
        $i = $line.IndexOf('=')
        if ($i -gt 0) { $found[$line.Substring(0, $i)] = $line.Substring($i + 1) }
    }
    $expected = @{ HOSTNAME = $script:KioskName; CMS_URL = $script:CmsUrl; DISPLAY_GROUP = $script:DisplayGroup }
    foreach ($name in $script:Secrets.Keys) { $expected[$name] = $script:Secrets[$name] }
    if ($script:AlertUrl) { $expected['ALERT_LAMBDA_URL'] = $script:AlertUrl }
    foreach ($name in $expected.Keys) {
        if ($found[$name] -cne $expected[$name]) { throw "kiosk.conf on the card has a wrong or missing $name. Run again with -ConfigOnly." }
    }
    Write-VolumeCache -DriveLetter $Root[0]
    Write-Host "Wrote and checked $path ($($expected.Count) settings, keys not shown)"
}

function Dismount-Card([string]$Root) {
    $drive = $Root.Substring(0, 2)
    Add-Type -Namespace MmekCard -Name Volume -MemberDefinition @'
[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool DeviceIoControl(Microsoft.Win32.SafeHandles.SafeFileHandle device, uint code, IntPtr inBuffer, uint inSize, IntPtr outBuffer, uint outSize, out uint returned, IntPtr overlapped);
'@
    $lock = 0x90018; $dismount = 0x90020; $eject = 0x2D4808   # FSCTL_LOCK_VOLUME, FSCTL_DISMOUNT_VOLUME, IOCTL_STORAGE_EJECT_MEDIA
    $ejected = $false
    $returned = [uint32]0
    $zero = [IntPtr]::Zero
    # Read/write access, shared read/write, open existing.
    $handle = [MmekCard.Volume]::CreateFile("\\.\$drive", [uint32]3221225472, 3, $zero, 3, 0, $zero)
    if (-not $handle.IsInvalid) {
        try {
            # The lock fails while another program is using the card, so retry briefly.
            for ($i = 0; $i -lt 20; $i++) {
                if ([MmekCard.Volume]::DeviceIoControl($handle, $lock, $zero, 0, $zero, 0, [ref]$returned, $zero)) {
                    $ejected = [MmekCard.Volume]::DeviceIoControl($handle, $dismount, $zero, 0, $zero, 0, [ref]$returned, $zero) -and
                        [MmekCard.Volume]::DeviceIoControl($handle, $eject, $zero, 0, $zero, 0, [ref]$returned, $zero)
                    break
                }
                Start-Sleep -Milliseconds 500
            }
        }
        finally { $handle.Close() }
    }
    if ($ejected) { Write-Host 'Card ejected. You can remove it now.'; return }
    Write-Host "Windows did not eject $drive. Use Safely Remove Hardware in the taskbar before removing the card." -ForegroundColor Yellow
}

# --- Main ------------------------------------------------------------------

$exitCode = 0
Push-Location $RepoRoot
try {
    if ($ConfigOnly -and $DryRun) { throw 'Use either -ConfigOnly or -DryRun, not both.' }
    if (-not $DryRun -and -not (Test-Admin)) {
        throw 'Administrator rights are required. Right-click Start, choose Terminal (Admin), and run the command again.'
    }
    # Stop Windows sleeping mid-write; ends with this process.
    Add-Type -Namespace MmekCard -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);'
    [void][MmekCard.Power]::SetThreadExecutionState([uint32]2147483649)

    Write-Step 'Checking tools'
    $script:Python = Find-Python
    if (-not $ConfigOnly) {
        $imager = Find-Imager
        Assert-GitHubCli
        Assert-WslImageScan
    }
    Write-Host 'OK'

    Write-Step 'Settings (press Enter to accept a [default])'
    if (-not $ConfigOnly) { $choice = Select-Image }
    $slug = '^[a-z0-9]+(-[a-z0-9]+)*$'
    $slugHint = 'Use lowercase letters, numbers and hyphens, such as lobby or classroom-a.'
    $script:Location = Read-Setting 'Location' $Location '' $slug $slugHint
    $script:Unit = Read-Setting 'Unit number' $Unit '' '^[0-9]{1,3}$' 'Enter a number such as 01.'
    $script:DisplayGroup = Read-Setting 'Display group' $DisplayGroup $script:Location $slug $slugHint
    $script:CmsUrl = (Read-Setting 'CMS URL' $CmsUrl $DefaultCmsUrl '^https?://[A-Za-z0-9.:/_-]+$' 'Enter a full https:// address.').TrimEnd('/')
    $cmsKeyFromEnv = [bool][Environment]::GetEnvironmentVariable('CMS_KEY', 'Process')
    Read-Secret 'CMS_KEY' 'CMS key from Xibo Settings' '.' ''
    Confirm-CmsKey $cmsKeyFromEnv
    Read-Secret 'TS_AUTHKEY' 'Tailscale player key' '^tskey-auth-' 'It must start with tskey-auth- (a tag:mmek-players auth key).'
    if (-not $AlertUrl -and -not $SkipAlerts) {
        $wantAlerts = Read-Setting 'Set up failure alerts? (yes/no)' '' 'no' '^(?i:y|yes|n|no)$' 'Answer yes or no.'
        if ($wantAlerts -match '^y') {
            $script:AlertUrl = Read-Setting 'Alert URL' '' '' '^https://\S+$' 'Enter the https:// admin-alert Function URL.'
        }
    }
    elseif ($AlertUrl) { $script:AlertUrl = Read-Setting 'Alert URL' $AlertUrl '' '^https://\S+$' 'It must start with https://' }
    if ($script:AlertUrl) { Read-Secret 'ALERT_INGEST_TOKEN' 'Alert token' '.' '' }

    $script:KioskName = (Invoke-Generator @('--validate-only')) -replace '^ok\s+', ''
    Write-Step "Checking Tailscale for $($script:KioskName)"
    Offer-TailscaleReuse
    $disk = Select-CardDisk

    Write-Step 'Summary'
    if ($ConfigOnly) { Write-Host 'Image:         unchanged (-ConfigOnly)' }
    else { Write-Host "Image:         $($choice.Name) ($($choice.Kind))" }
    Write-Host "Hostname:      $($script:KioskName)"
    Write-Host "Display group: $($script:DisplayGroup)"
    Write-Host "CMS URL:       $($script:CmsUrl)"
    Write-Host "Alerts:        $(if ($script:AlertUrl) { 'yes' } else { 'no' })"
    Write-Host "Disk $($disk.Number):        $(Get-DiskLabel $disk)"

    if (-not $ConfigOnly) {
        $phrase = "ERASE $($disk.Number)"
        if (-not $ConfirmErase) {
            Write-Host "`nEverything on disk $($disk.Number) will be permanently erased." -ForegroundColor Yellow
            $ConfirmErase = "$(Read-Host "Type $phrase to continue")".Trim()
        }
        if ($ConfirmErase -cne $phrase) { throw "Not confirmed (expected '$phrase'). Nothing was written." }

        Write-Step 'Downloading and verifying the image'
        $image = Get-Image $choice
        Write-Host "Verified $(Split-Path -Leaf $image)"

        Write-Step 'Scanning the image for LF-only kiosk files'
        Assert-ImageLf $image

        if ($DryRun) {
            Write-Step "Dry run complete. Nothing was written to disk $($disk.Number)."
            return
        }

        Write-Step "Writing and verifying disk $($disk.Number) (do not remove the card)"
        Write-Host 'If Windows offers to format a disk, click Cancel.'
        Write-Card $imager $image $disk
        Write-Host "`nImage written and verified."
    }

    Write-Step 'Writing kiosk.conf to the card'
    $root = Get-BootRoot $disk.Number
    Write-KioskConf $root

    if ($NoEject) { Write-Host 'Card left mounted (-NoEject).' }
    else { Write-Step 'Ejecting'; Dismount-Card $root }

    Write-Step "Done: $($script:KioskName)"
    Write-Host 'The card holds the keys in plain text until first boot. Treat it like a password.'
}
catch {
    Write-Host "`nSTOPPED: $($_.Exception.Message)" -ForegroundColor Red
    $exitCode = 1
}
finally {
    foreach ($name in 'CMS_KEY', 'TS_AUTHKEY', 'ALERT_INGEST_TOKEN', 'TAILSCALE_API_KEY') {
        [Environment]::SetEnvironmentVariable($name, $null, 'Process')
    }
    $script:Secrets.Clear()
    Pop-Location
}
exit $exitCode
