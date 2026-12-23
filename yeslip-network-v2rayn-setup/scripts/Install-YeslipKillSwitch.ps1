#Requires -Version 5.1
<#
.SYNOPSIS
    Install compliant Windows Defender Firewall Kill Switch for v2rayN (sing-box TUN + xray).
.DESCRIPTION
    Uses native profile-level DefaultOutboundAction=Block plus explicit Allow rules (ZERO explicit
    Block rules, so Windows DHCP-Out is never overridden).
    Defaults to IPv4-only proxy/TUN enforcement (matching the standing IPv4-only v2rayN policy):
      - sing-box.exe, xray.exe, and singbox_tun Allow rules are scoped to IPv4 only
      - TUN IPv6 address rule (fdfe:dcba:9876::/126) is omitted unless -AllowIPv6 is passed
      - Public IPv6 (2000::/3) has NO Allow rule and is blocked by DefaultOutboundAction=Block
      - Link-local/ULA LAN v6 (fe80::/10, fc00::/7), DHCP v4/v6, and core ICMPv6 remain allowed
        for local router / Tailscale / Wi-Fi stability with zero public IPv6 leakage.
.PARAMETER Mode
    SplitCN (default): allows domestic CN IPv4 CIDRs and CN DNS directly when TUN is down,
                       while blocking all foreign IPv4 and ALL public IPv6 outside TUN.
    Strict:            blocks ALL public IPv4 (foreign & domestic) and ALL public IPv6 outside
                       TUN / sing-box / xray; keeps DHCP, LAN, Loopback (and optional Tailscale).
.PARAMETER AllowIPv6
    Re-enable IPv6 in sing-box/xray/TUN firewall rules (and DualStack when combined with -SyncV2rayN).
    Omitted by default (IPv4-only policy).
.PARAMETER SyncV2rayN
    Also run Set-v2rayN-IPv4Mode.ps1 (IPv4Only by default, or DualStack with -AllowIPv6) and restart
    v2rayN cleanly during installation so v2rayN and Kill Switch stay 100% aligned in one click.
.PARAMETER NoTailscale
    Do not create outbound Allow rules for Tailscale.
.PARAMETER SetTunMtu
    Optional standalone MTU update (1280..1500) when -SyncV2rayN is not used.
.PARAMETER Elevate
    If not running as Administrator, prompt for UAC elevation via Start-Process -Verb RunAs.
#>
[CmdletBinding()]
param(
    [ValidateSet('SplitCN', 'Strict')]
    [string]$Mode = 'SplitCN',
    [switch]$AllowIPv6,
    [switch]$SyncV2rayN,
    [switch]$NoTailscale,
    [int]$SetTunMtu = 0,
    [string]$V2rayNDir = 'D:\Toolbox\v2rayN-windows-64',
    [string]$CnIpsPath = 'D:\VPS\logs\cn.ips',
    [string]$LogPath = 'D:\VPS\logs\killswitch-install.log',
    [string]$StatusFile = 'D:\VPS\logs\killswitch-last-result.json',
    [int]$TunWaitSeconds = 45,
    [switch]$Elevate
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new()
$RuleGroup = 'Yeslip-KillSwitch'
$LegacyTaskName = 'Yeslip-KillSwitch-Watchdog'
$LegacyProfiles = @('Domain', 'Private', 'Public')
$IPv4All = @('1.0.0.0-126.255.255.255', '127.0.0.0/8', '128.0.0.0-223.255.255.255')

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Write-Log {
    param([string]$Message)
    $parent = Split-Path -Parent $LogPath
    if ($parent -and -not (Test-Path $parent)) {
        New-Item -Path $parent -ItemType Directory -Force | Out-Null
    }
    $stackTag = if ($AllowIPv6) { 'DualStack' } else { 'IPv4Only' }
    $line = '{0} [Install/{1}/{2}] {3}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Mode, $stackTag, $Message
    Add-Content -Path $LogPath -Value $line -Encoding UTF8
    Write-Output $line
}

function Save-Result {
    param([System.Collections.IDictionary]$Data)
    try {
        $parent = Split-Path -Parent $StatusFile
        if ($parent -and -not (Test-Path $parent)) {
            New-Item -Path $parent -ItemType Directory -Force | Out-Null
        }
        $json = $Data | ConvertTo-Json -Depth 6
        [System.IO.File]::WriteAllText($StatusFile, $json, [System.Text.UTF8Encoding]::new($false))
    } catch {
        Write-Warning ("Failed to write status file: " + $_.Exception.Message)
    }
}

if (-not (Test-IsAdmin)) {
    if ($Elevate) {
        $argList = @(
            '-NoProfile',
            '-ExecutionPolicy', 'Bypass',
            '-File', ('"{0}"' -f $PSCommandPath),
            '-Mode', $Mode,
            '-V2rayNDir', ('"{0}"' -f $V2rayNDir),
            '-CnIpsPath', ('"{0}"' -f $CnIpsPath),
            '-LogPath', ('"{0}"' -f $LogPath),
            '-StatusFile', ('"{0}"' -f $StatusFile),
            '-TunWaitSeconds', $TunWaitSeconds
        )
        if ($AllowIPv6) { $argList += '-AllowIPv6' }
        if ($SyncV2rayN) { $argList += '-SyncV2rayN' }
        if ($NoTailscale) { $argList += '-NoTailscale' }
        if ($SetTunMtu -gt 0) { $argList += @('-SetTunMtu', $SetTunMtu) }
        $proc = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList ($argList -join ' ') -Wait -PassThru
        exit $proc.ExitCode
    }
    Write-Error 'Administrator privileges required. Re-run from an elevated PowerShell or pass -Elevate.'
    exit 1
}

if ($SetTunMtu -ne 0 -and ($SetTunMtu -lt 1280 -or $SetTunMtu -gt 1500)) {
    throw "SetTunMtu ($SetTunMtu) must be 0 (skip) or between 1280 and 1500."
}

$singBoxExe = Join-Path $V2rayNDir 'bin\sing_box\sing-box.exe'
$xrayExe = Join-Path $V2rayNDir 'bin\xray\xray.exe'
$v2rayNExe = Join-Path $V2rayNDir 'v2rayN.exe'
$guiConfigPath = Join-Path $V2rayNDir 'guiConfigs\guiNConfig.json'
$tailscaledExe = 'C:\Program Files\Tailscale\tailscaled.exe'
$v2rayModeScript = Join-Path $PSScriptRoot 'Set-v2rayN-IPv4Mode.ps1'

$result = [ordered]@{
    timestamp        = (Get-Date -Format 'o')
    success          = $false
    mode             = $Mode
    ipPolicy         = if ($AllowIPv6) { 'DualStack' } else { 'IPv4Only' }
    syncV2rayN       = [bool]$SyncV2rayN
    includeTailscale = (-not $NoTailscale)
    backupPath       = $null
    mtuRequested     = $SetTunMtu
    mtuApplied       = $null
    tunAdapterUp     = $false
    tunNlMtuV4       = $null
    tunNlMtuV6       = $null
    allowRuleCount   = 0
    blockRuleCount   = 0
    cnChunkCount     = 0
    cnCidrCount      = 0
    profiles         = @()
    error            = $null
}

$profilesFlipped = $false

try {
    Write-Log '=== Starting compliant Kill Switch installation ==='

    if (-not (Test-Path $singBoxExe)) { throw "Missing sing-box binary: $singBoxExe" }
    if (-not (Test-Path $xrayExe)) { throw "Missing xray binary: $xrayExe" }

    $cnCidrs = @()
    if ($Mode -eq 'SplitCN') {
        if (-not (Test-Path $CnIpsPath)) { throw "Missing CN IP list: $CnIpsPath" }
        $cnCidrs = @(Get-Content -Path $CnIpsPath -Encoding UTF8 | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\d{1,3}(\.\d{1,3}){3}/\d{1,2}$' })
        if ($cnCidrs.Count -lt 1000) {
            throw "CN IP list looks incomplete ($($cnCidrs.Count) entries): $CnIpsPath"
        }
        $result.cnCidrCount = $cnCidrs.Count
        Write-Log "Validated CN CIDR list: $($cnCidrs.Count) entries"
    }

    # 1. Export fresh firewall backup
    $backupDir = Split-Path -Parent $LogPath
    if ($backupDir -and -not (Test-Path $backupDir)) {
        New-Item -Path $backupDir -ItemType Directory -Force | Out-Null
    }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $backupPath = Join-Path $backupDir "firewall-backup-$stamp.wfw"
    $exportOut = & netsh.exe advfirewall export $backupPath 2>&1
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $backupPath)) {
        throw "Firewall export failed: $($exportOut -join ' ')"
    }
    $result.backupPath = $backupPath
    Write-Log "Firewall backup saved: $backupPath"

    # 2. Stop and unregister legacy watchdog task & lingering PowerShell loops
    $legacyTask = Get-ScheduledTask -TaskName $LegacyTaskName -ErrorAction SilentlyContinue
    if ($legacyTask) {
        if ($legacyTask.State -eq 'Running') {
            Stop-ScheduledTask -TaskName $LegacyTaskName -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 500
        }
        Unregister-ScheduledTask -TaskName $LegacyTaskName -Confirm:$false
        Write-Log "Removed legacy scheduled task: $LegacyTaskName"
    } else {
        Write-Log "Legacy scheduled task not found (already removed): $LegacyTaskName"
    }

    $watchProcs = Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -match 'Watch-YeslipKillSwitch\.ps1' }
    foreach ($wp in $watchProcs) {
        Stop-Process -Id $wp.ProcessId -Force -ErrorAction SilentlyContinue
        Write-Log "Terminated legacy watchdog process PID=$($wp.ProcessId)"
    }

    # 3. Remove previous Yeslip KS* rules (including any legacy Block or old DualStack rules)
    $oldRules = @(Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'Yeslip KS*' -or $_.Group -eq $RuleGroup })
    if ($oldRules.Count -gt 0) {
        $oldRules | Remove-NetFirewallRule
        Write-Log "Removed $($oldRules.Count) previous Yeslip KS firewall rule(s)"
    }

    # Temporarily unlock profiles while staging new rules & restarting v2rayN
    Set-NetFirewallProfile -Profile $LegacyProfiles -DefaultOutboundAction NotConfigured
    Write-Log 'Reset DefaultOutboundAction=NotConfigured during rule staging'

    # 4. Sync v2rayN IPv4Only/DualStack config & restart cleanly (if -SyncV2rayN)
    if ($SyncV2rayN) {
        if (-not (Test-Path $v2rayModeScript)) {
            throw "Missing v2rayN sync script: $v2rayModeScript"
        }
        $v2Mode = if ($AllowIPv6) { 'DualStack' } else { 'IPv4Only' }
        Write-Log "Syncing v2rayN configuration via Set-v2rayN-IPv4Mode.ps1 -Mode $v2Mode"
        & $v2rayModeScript -Mode $v2Mode -V2rayNDir $V2rayNDir -LogPath $LogPath -TunWaitSeconds $TunWaitSeconds
        if ($LASTEXITCODE -ne 0) {
            throw "Set-v2rayN-IPv4Mode.ps1 failed with exit code $LASTEXITCODE"
        }
    } elseif ($SetTunMtu -gt 0) {
        if (-not (Test-Path $guiConfigPath)) { throw "Missing guiNConfig.json: $guiConfigPath" }
        $rawCfg = [System.IO.File]::ReadAllText($guiConfigPath, [System.Text.UTF8Encoding]::new($false))
        $curObj = $rawCfg | ConvertFrom-Json
        $curMtu = [int]$curObj.TunModeItem.Mtu
        if ($curMtu -ne $SetTunMtu) {
            Write-Log "Updating TunModeItem.Mtu: $curMtu -> $SetTunMtu"
            $cfgBak = "$guiConfigPath.before-mtu-$stamp.bak"
            Copy-Item -Path $guiConfigPath -Destination $cfgBak -Force
            Write-Log "Backed up guiNConfig.json: $cfgBak"

            foreach ($pn in @('v2rayN', 'sing-box', 'xray')) {
                Get-Process -Name $pn -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            }
            $stopDeadline = (Get-Date).AddSeconds(10)
            while ((Get-Date) -lt $stopDeadline) {
                if (@(Get-Process -Name 'v2rayN', 'sing-box', 'xray' -ErrorAction SilentlyContinue).Count -eq 0) { break }
                Start-Sleep -Milliseconds 300
            }
            Start-Sleep -Milliseconds 600

            $rawCfg = [System.IO.File]::ReadAllText($guiConfigPath, [System.Text.UTF8Encoding]::new($false))
            $rx = [regex]::new('(?s)("TunModeItem"\s*:\s*\{[^}]*?"Mtu"\s*:\s*)\d+')
            if ($rx.Matches($rawCfg).Count -ne 1) {
                throw "Expected exactly 1 TunModeItem.Mtu match in guiNConfig.json"
            }
            $newRaw = $rx.Replace($rawCfg, ('${1}' + $SetTunMtu), 1)
            $verifyObj = $newRaw | ConvertFrom-Json
            if ([int]$verifyObj.TunModeItem.Mtu -ne $SetTunMtu) {
                throw "Post-patch verification failed: TunModeItem.Mtu=$($verifyObj.TunModeItem.Mtu)"
            }
            [System.IO.File]::WriteAllText($guiConfigPath, $newRaw, [System.Text.UTF8Encoding]::new($false))
            Write-Log "Patched guiNConfig.json TunModeItem.Mtu=$SetTunMtu"

            if (Test-Path $v2rayNExe) {
                Start-Process -FilePath $v2rayNExe -WorkingDirectory $V2rayNDir
                Write-Log 'Relaunched v2rayN.exe (elevated), waiting for singbox_tun...'
                $deadline = (Get-Date).AddSeconds($TunWaitSeconds)
                while ((Get-Date) -lt $deadline) {
                    if (Get-NetAdapter -Name 'singbox_tun' -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up') {
                        Start-Sleep -Seconds 2
                        break
                    }
                    Start-Sleep -Seconds 1
                }
            }
        }
        $result.mtuApplied = $SetTunMtu
    }

    # 5. Create compliant explicit ALLOW rules (ZERO explicit Block rules!)
    function Add-AllowRule {
        param(
            [string]$DisplayName,
            [hashtable]$Extra,
            [string]$Description = 'Managed by Yeslip Kill Switch (explicit Allow under DefaultOutboundAction=Block)'
        )
        $params = @{
            DisplayName = $DisplayName
            Group       = $RuleGroup
            Description = $Description
            Direction   = 'Outbound'
            Action      = 'Allow'
            Enabled     = 'True'
            Profile     = 'Any'
        }
        foreach ($k in $Extra.Keys) { $params[$k] = $Extra[$k] }
        New-NetFirewallRule @params | Out-Null
        Write-Log "Rule OK: $DisplayName"
    }

    # Core proxy binaries: IPv4-only by default; DualStack (Any) only if -AllowIPv6 is explicitly passed.
    if ($AllowIPv6) {
        Add-AllowRule 'Yeslip KS Allow sing-box' @{ Protocol = 'Any'; Program = $singBoxExe }
        Add-AllowRule 'Yeslip KS Allow xray'     @{ Protocol = 'Any'; Program = $xrayExe }
    } else {
        Add-AllowRule 'Yeslip KS Allow sing-box' @{ Protocol = 'Any'; Program = $singBoxExe; RemoteAddress = $IPv4All }
        Add-AllowRule 'Yeslip KS Allow xray'     @{ Protocol = 'Any'; Program = $xrayExe;     RemoteAddress = $IPv4All }
    }

    # TUN interface (by local TUN address so it survives Wintun adapter recreation, plus InterfaceAlias if currently Up)
    Add-AllowRule 'Yeslip KS Allow TUN Addr v4' @{ Protocol = 'Any'; LocalAddress = '172.18.0.0/30'; RemoteAddress = $IPv4All }
    if ($AllowIPv6) {
        Add-AllowRule 'Yeslip KS Allow TUN Addr v6' @{ Protocol = 'Any'; LocalAddress = 'fdfe:dcba:9876::/126' }
    }
    $tunAd = Get-NetAdapter -Name 'singbox_tun' -ErrorAction SilentlyContinue
    if ($tunAd) {
        if ($AllowIPv6) {
            Add-AllowRule 'Yeslip KS Allow TUN Adapter' @{ Protocol = 'Any'; InterfaceAlias = 'singbox_tun' }
        } else {
            Add-AllowRule 'Yeslip KS Allow TUN Adapter' @{ Protocol = 'Any'; InterfaceAlias = 'singbox_tun'; RemoteAddress = $IPv4All }
        }
    } else {
        Write-Log 'WARN: singbox_tun adapter not present at rule creation; TUN Addr rule still covers it'
    }

    # Loopback IPC (Windows Firewall natively exempts IPv6 ::1 and rejects ::1 in -RemoteAddress)
    Add-AllowRule 'Yeslip KS Allow Loopback v4' @{ Protocol = 'Any'; RemoteAddress = '127.0.0.0/8' }

    # DHCP v4 & v6 on ANY physical adapter (prevents hotspot 1-hour 0x79 renewal failures; zero public leakage)
    Add-AllowRule 'Yeslip KS Allow DHCP v4' @{ Protocol = 'UDP'; LocalPort = '68'; RemotePort = '67' }
    Add-AllowRule 'Yeslip KS Allow DHCP v6' @{ Protocol = 'UDP'; LocalPort = '546'; RemotePort = '547' }

    # Essential local ICMPv6 (Packet Too Big=2, RS=133, RA=134, NS=135, NA=136, MLDv2=143)
    try {
        Add-AllowRule 'Yeslip KS Allow ICMPv6 Core' @{ Protocol = 'ICMPv6'; IcmpType = @('2', '133', '134', '135', '136', '143') }
    } catch {
        Write-Log "ICMPv6 array fallback: $($_.Exception.Message)"
        foreach ($t in @('2', '133', '134', '135', '136', '143')) {
            try {
                Add-AllowRule "Yeslip KS Allow ICMPv6 Type $t" @{ Protocol = 'ICMPv6'; IcmpType = $t }
            } catch {
                Write-Log "WARN: ICMPv6 Type $t skipped: $($_.Exception.Message)"
            }
        }
    }

    # LAN / Link-Local / ULA (strictly NO public IPv6 2000::/3!)
    Add-AllowRule 'Yeslip KS Allow LAN v4' @{
        Protocol      = 'Any'
        RemoteAddress = @('10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '169.254.0.0/16')
    }
    try {
        Add-AllowRule 'Yeslip KS Allow Multicast v4' @{ Protocol = 'Any'; RemoteAddress = '224.0.0.0/4' }
    } catch {
        Write-Log "WARN: Multicast v4 rule skipped: $($_.Exception.Message)"
    }
    try {
        Add-AllowRule 'Yeslip KS Allow Broadcast v4' @{ Protocol = 'Any'; RemoteAddress = '255.255.255.255' }
    } catch {
        Write-Log "WARN: Broadcast v4 rule skipped: $($_.Exception.Message)"
    }
    Add-AllowRule 'Yeslip KS Allow LAN v6' @{
        Protocol      = 'Any'
        RemoteAddress = @('fe80::/10', 'fc00::/7')
    }

    # Optional Tailscale mesh compatibility
    if (-not $NoTailscale) {
        if (Test-Path $tailscaledExe) {
            Add-AllowRule 'Yeslip KS Allow Tailscale' @{ Protocol = 'Any'; Program = $tailscaledExe }
        }
        Add-AllowRule 'Yeslip KS Allow Tailscale CGNAT' @{ Protocol = 'Any'; RemoteAddress = '100.64.0.0/10' }
        if (Get-NetAdapter -Name 'Tailscale' -ErrorAction SilentlyContinue) {
            Add-AllowRule 'Yeslip KS Allow Tailscale Adapter' @{ Protocol = 'Any'; InterfaceAlias = 'Tailscale' }
        }
    }

    # Optional SplitCN mode: domestic IPv4 CIDRs & domestic public DNS UDP/53 on ANY adapter (IPv4 only!)
    $chunkCount = 0
    if ($Mode -eq 'SplitCN') {
        Add-AllowRule 'Yeslip KS Allow CN DNS v4' @{
            Protocol      = 'UDP'
            RemotePort    = '53'
            RemoteAddress = @('119.29.29.29', '223.5.5.5', '223.6.6.6', '180.76.76.76', '114.114.114.114')
        }
        $chunkSize = 500
        for ($i = 0; $i -lt $cnCidrs.Count; $i += $chunkSize) {
            $chunkCount++
            $end = [Math]::Min($i + $chunkSize - 1, $cnCidrs.Count - 1)
            $part = $cnCidrs[$i..$end]
            Add-AllowRule ('Yeslip KS Allow CN {0:D2}' -f $chunkCount) @{
                Protocol      = 'Any'
                RemoteAddress = $part
            }
        }
        $result.cnChunkCount = $chunkCount
    }

    # 6. Pre-flight safety assertion BEFORE flipping DefaultOutboundAction=Block
    $required = @(
        'Yeslip KS Allow sing-box',
        'Yeslip KS Allow xray',
        'Yeslip KS Allow TUN Addr v4',
        'Yeslip KS Allow Loopback v4',
        'Yeslip KS Allow DHCP v4',
        'Yeslip KS Allow DHCP v6',
        'Yeslip KS Allow LAN v4',
        'Yeslip KS Allow LAN v6'
    )
    if ($AllowIPv6) { $required += 'Yeslip KS Allow TUN Addr v6' }

    $installed = @(Get-NetFirewallRule -Group $RuleGroup -ErrorAction Stop)
    $installedNames = @($installed | Where-Object { $_.Enabled -eq 'True' -and $_.Action -eq 'Allow' } | ForEach-Object { $_.DisplayName })
    $missing = @($required | Where-Object { $_ -notin $installedNames })
    if ($missing.Count -gt 0) {
        throw ("Aborting DefaultOutboundAction=Block; missing required rules: " + ($missing -join ', '))
    }
    $badBlocks = @(Get-NetFirewallRule -DisplayName 'Yeslip KS*' -ErrorAction SilentlyContinue | Where-Object { $_.Action -eq 'Block' })
    if ($badBlocks.Count -gt 0) {
        throw 'Aborting: unexpected explicit Block rule found under Yeslip KS*'
    }

    $result.allowRuleCount = @($installed | Where-Object { $_.Action -eq 'Allow' -and $_.Enabled -eq 'True' }).Count
    $result.blockRuleCount = $badBlocks.Count

    # 7. Enable native kernel-enforced DefaultOutboundAction=Block on all profiles
    Set-NetFirewallProfile -Profile $LegacyProfiles -Enabled True -DefaultOutboundAction Block
    $profilesFlipped = $true
    Write-Log 'Applied Enabled=True, DefaultOutboundAction=Block on Domain, Private, Public'

    $profState = @(Get-NetFirewallProfile | Select-Object Name, Enabled, DefaultInboundAction, DefaultOutboundAction)
    $result.profiles = @($profState | ForEach-Object {
        [ordered]@{
            name     = $_.Name
            enabled  = $_.Enabled.ToString()
            inbound  = $_.DefaultInboundAction.ToString()
            outbound = $_.DefaultOutboundAction.ToString()
        }
    })

    $tunNow = Get-NetAdapter -Name 'singbox_tun' -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up'
    $result.tunAdapterUp = [bool]$tunNow
    if ($tunNow) {
        $if4 = Get-NetIPInterface -InterfaceAlias 'singbox_tun' -AddressFamily IPv4 -ErrorAction SilentlyContinue
        $if6 = Get-NetIPInterface -InterfaceAlias 'singbox_tun' -AddressFamily IPv6 -ErrorAction SilentlyContinue
        if ($if4) { $result.tunNlMtuV4 = $if4.NlMtu }
        if ($if6) { $result.tunNlMtuV6 = $if6.NlMtu }
    }

    $result.success = $true
    Save-Result $result
    Write-Log "=== Kill Switch installation completed OK (Mode=$Mode, IPPolicy=$($result.ipPolicy), AllowRules=$($result.allowRuleCount), BlockRules=0, TunUp=$($result.tunAdapterUp), TunMtuV4=$($result.tunNlMtuV4)) ==="
    exit 0
} catch {
    $msg = $_.Exception.Message
    if ($msg.Length -gt 400) { $msg = $msg.Substring(0, 400) + '... (truncated)' }
    Write-Log "ERROR: $msg"
    if ($profilesFlipped) {
        try {
            Set-NetFirewallProfile -Profile $LegacyProfiles -DefaultOutboundAction NotConfigured
            Write-Log 'Auto-rollback: restored DefaultOutboundAction=NotConfigured'
        } catch {
            Write-Log ("Auto-rollback failed: " + $_.Exception.Message)
        }
    }
    if (-not (Get-Process -Name 'v2rayN' -ErrorAction SilentlyContinue) -and (Test-Path $v2rayNExe)) {
        try {
            Start-Process -FilePath $v2rayNExe -WorkingDirectory $V2rayNDir
            Write-Log 'Recovery: relaunched v2rayN.exe after error'
        } catch {}
    }
    $result.error = $msg
    Save-Result $result
    exit 1
}
