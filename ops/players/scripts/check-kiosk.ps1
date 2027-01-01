<#
.SYNOPSIS
  Check a kiosk Pi over SSH after first boot. Exits 0 only if every check passes.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File ops\players\scripts\check-kiosk.ps1 -Target 10.1.10.50 -ExpectedHostname kiosk-lobby-01

  Needs the private key that matches the KIOSK_SSH_PUBKEY repository secret.
  Linux version: check-kiosk.sh. Keep the checks and options in step.
  Runbook: ops/runbooks/install-player-windows.md
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidatePattern('^[A-Za-z0-9][A-Za-z0-9.:-]*$')][string]$Target,
    [Parameter(Mandatory = $true)][ValidatePattern('^kiosk-[a-z0-9-]+-[0-9]{2,3}$')][string]$ExpectedHostname,
    [ValidatePattern('^[a-z_][a-z0-9_-]*$')][string]$User = 'mmek',
    [string]$IdentityFile,
    [ValidatePattern('^[A-Za-z0-9.-]+$')][string]$CmsHost = 'server.kiosks.local.belize.savemarinemammals.com',
    [int]$WaitMinutes = 10
)

$ErrorActionPreference = 'Stop'

function Test-SshPort {
    $client = New-Object Net.Sockets.TcpClient
    try { return ($client.ConnectAsync($Target, 22).Wait(3000) -and $client.Connected) }
    catch { return $false }
    finally { $client.Close() }
}

function Test-TailscaleAddress([string]$Address) {
    # 100.64.0.0/10
    return ($Address -match '^100\.([0-9]+)\.[0-9]+\.[0-9]+$' -and [int]$Matches[1] -ge 64 -and [int]$Matches[1] -le 127)
}

# No double quotes here: Windows PowerShell 5.1 strips them from native arguments.
$remote = @(
    'echo hostname=$(hostname)'
    'echo marker=$(test -f /var/lib/mmek/first-boot-complete && echo yes || echo no)'
    'echo arexibo=$(systemctl is-active arexibo.service)'
    'echo display=$(systemctl is-active mmek-kiosk-display.service)'
    'echo tailscale=$(tailscale ip -4 2>/dev/null)'
    "set -- `$(getent hosts $CmsHost); echo cms=`$1"
    'echo cmskey=$(journalctl -u arexibo.service -b --no-pager 2>/dev/null | grep -F -e match -e authorized | tail -n 1 | grep -F -q match && echo rejected || echo ok)'
    'recipe=$(tr -d ''\r\n'' </etc/mmek/image-recipe-version 2>/dev/null || true)'
    'echo recipe=$recipe'
    'base=${recipe%%-*}'
    'quiet=skip'
    'case $base in 1.0.1[4-9]|1.0.[2-9][0-9]|1.[1-9]*|[2-9]*) quiet=no; if grep -Eq systemd\\.show_status=0 /proc/cmdline 2>/dev/null; then quiet=yes; elif grep -q ^ShowStatus=no /etc/systemd/system.conf.d/10-mmek-quiet-console.conf 2>/dev/null; then quiet=yes; fi ;; esac'
    'echo quiet=$quiet'
) -join '; '

$sshArgs = @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-o', 'StrictHostKeyChecking=accept-new')
if ($IdentityFile) { $sshArgs += @('-i', $IdentityFile) }
$sshArgs += @("$User@$Target", $remote)

$deadline = (Get-Date).AddMinutes($WaitMinutes)
$checks = $null
Write-Host "Checking $User@$Target (waiting up to $WaitMinutes minutes for first boot)"
while ($true) {
    if (Test-SshPort) {
        $output = & ssh @sshArgs
        if ($LASTEXITCODE -eq 255) {
            Write-Host 'SSH reached the Pi but could not sign in (see the error above).' -ForegroundColor Red
            Write-Host "  Permission denied: use the key matching KIOSK_SSH_PUBKEY, with -IdentityFile if needed."
            Write-Host "  Host key changed after a reflash: run  ssh-keygen -R $Target  and try again."
            exit 1
        }
        $v = @{}
        foreach ($line in $output) { if ($line -match '^([a-z]+)=(.*)$') { $v[$Matches[1]] = $Matches[2].Trim() } }
        $checks = @(
            @('Hostname', ($v.hostname -ceq $ExpectedHostname), $v.hostname),
            @('First boot finished', ($v.marker -eq 'yes'), $v.marker),
            @('Player (arexibo.service)', ($v.arexibo -eq 'active'), $v.arexibo),
            @('Display (mmek-kiosk-display.service)', ($v.display -eq 'active'), $v.display),
            @('Tailscale address', (Test-TailscaleAddress $v.tailscale), $v.tailscale),
            @('CMS name resolves over Tailscale', (Test-TailscaleAddress $v.cms), $v.cms),
            @('CMS server key accepted', ($v.cmskey -eq 'ok'), $(if ($v.cmskey -eq 'rejected') { 'rejected; use the CMS key from Xibo Settings' } else { $v.cmskey }))
        )
        if ($v.quiet -and $v.quiet -ne 'skip') {
            $checks += ,@('Console status silenced', ($v.quiet -eq 'yes'), $v.quiet)
        }
        if (-not ($checks | Where-Object { -not $_[1] })) { break }
    }
    if ((Get-Date) -ge $deadline) { break }
    Start-Sleep -Seconds 10
}

if (-not $checks) {
    Write-Host "FAIL  $Target did not answer on SSH port 22. Check power, Wi-Fi and the IP address." -ForegroundColor Red
    exit 1
}
$failed = 0
foreach ($c in $checks) {
    if ($c[1]) { Write-Host "PASS  $($c[0]): $($c[2])" -ForegroundColor Green }
    else { $failed++; Write-Host "FAIL  $($c[0]): $(if ($c[2]) { $c[2] } else { '(empty)' })" -ForegroundColor Red }
}
if ($failed) { Write-Host "$failed check(s) failed."; exit 1 }
Write-Host 'All checks passed. Confirm playback on the screen and in CMS.'
exit 0
