#Requires -Version 5.1
<#
.SYNOPSIS
    Switch v2rayN TUN + DNS configuration to IPv4Only (default) or DualStack and restart v2rayN cleanly.
.DESCRIPTION
    Fixes domestic IPv6 blackholes and sing-box IPv6 self-routing CPU storms on IPv4-only networks
    (such as built-in 4G LTE with ms_tcpip6=False), while enforcing IPv4-only across all networks:
      - TunModeItem.EnableIPv6Address       = false
      - TunModeItem.Mtu                     = 1380 (kept if already 1280..1500)
      - RoutingBasicItem.DomainStrategy4Singbox = "ipv4_only"
      - SimpleDNSItem.Strategy4Freedom      = "ForceIPv4"  (maps to sing-box ipv4_only + xray ForceIPv4)
      - SimpleDNSItem.Strategy4Proxy        = "ForceIPv4"
    Pass -Mode DualStack later if you ever need to re-enable IPv6.
#>
[CmdletBinding()]
param(
    [ValidateSet('IPv4Only', 'DualStack')]
    [string]$Mode = 'IPv4Only',
    [string]$V2rayNDir = 'D:\Toolbox\v2rayN-windows-64',
    [string]$LogPath = 'D:\VPS\logs\killswitch-install.log',
    [string]$StatusFile = 'D:\VPS\logs\v2rayn-ipv4mode-last-result.json',
    [int]$TunWaitSeconds = 45,
    [switch]$Elevate
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new()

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
    $line = '{0} [v2rayN/{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Mode, $Message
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

function Set-JsonSectionField {
    param(
        [string]$JsonText,
        [string]$SectionName,
        [string]$FieldName,
        [string]$RawJsonValue
    )
    $secRx = [regex]::new('(?s)("' + [regex]::Escape($SectionName) + '"\s*:\s*\{)([^}]*)(\})')
    $secMatches = $secRx.Matches($JsonText)
    if ($secMatches.Count -ne 1) {
        throw "Expected exactly 1 section '$SectionName' in guiNConfig.json, found $($secMatches.Count)"
    }
    $secBody = $secMatches[0].Groups[2].Value
    $fieldRx = [regex]::new('("' + [regex]::Escape($FieldName) + '"\s*:\s*)("[^"]*"|true|false|null|-?\d+)')
    $fMatches = $fieldRx.Matches($secBody)
    if ($fMatches.Count -ne 1) {
        throw "Expected exactly 1 field '$SectionName.$FieldName', found $($fMatches.Count)"
    }
    $newBody = $fieldRx.Replace($secBody, [System.Text.RegularExpressions.MatchEvaluator]{
        param($m)
        return $m.Groups[1].Value + $RawJsonValue
    }, 1)
    return $secRx.Replace($JsonText, [System.Text.RegularExpressions.MatchEvaluator]{
        param($m)
        return $m.Groups[1].Value + $newBody + $m.Groups[3].Value
    }, 1)
}

if (-not (Test-IsAdmin)) {
    if ($Elevate) {
        $argsStr = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Mode {1} -V2rayNDir "{2}" -LogPath "{3}" -StatusFile "{4}" -TunWaitSeconds {5}' -f `
            $PSCommandPath, $Mode, $V2rayNDir, $LogPath, $StatusFile, $TunWaitSeconds
        $proc = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argsStr -Wait -PassThru
        exit $proc.ExitCode
    }
    Write-Error 'Administrator privileges required. Re-run from an elevated PowerShell or pass -Elevate.'
    exit 1
}

$v2rayNExe = Join-Path $V2rayNDir 'v2rayN.exe'
$guiConfigPath = Join-Path $V2rayNDir 'guiConfigs\guiNConfig.json'

$result = [ordered]@{
    timestamp               = (Get-Date -Format 'o')
    success                 = $false
    mode                    = $Mode
    configBackup            = $null
    enableIPv6Address       = $null
    tunMtu                  = $null
    domainStrategy4Singbox  = $null
    strategy4Freedom        = $null
    strategy4Proxy          = $null
    tunAdapterUp            = $false
    tunHasV6DefaultRoute    = $false
    tunNlMtuV4              = $null
    singBoxV6UdpEndpoints   = $null
    error                   = $null
}

try {
    Write-Log "=== Switching v2rayN to $Mode mode ==="
    if (-not (Test-Path $v2rayNExe)) { throw "Missing v2rayN.exe: $v2rayNExe" }
    if (-not (Test-Path $guiConfigPath)) { throw "Missing guiNConfig.json: $guiConfigPath" }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $cfgBak = "$guiConfigPath.before-$($Mode.ToLower())-$stamp.bak"
    Copy-Item -Path $guiConfigPath -Destination $cfgBak -Force
    $result.configBackup = $cfgBak
    Write-Log "Backed up guiNConfig.json: $cfgBak"

    # 1. Stop v2rayN + sing-box + xray cleanly so old in-memory config is NOT written back on exit
    #    and any looping sing-box process is terminated immediately.
    $targets = @('v2rayN', 'sing-box', 'xray')
    foreach ($pn in $targets) {
        $procs = @(Get-Process -Name $pn -ErrorAction SilentlyContinue)
        if ($procs.Count -gt 0) {
            $procs | Stop-Process -Force -ErrorAction SilentlyContinue
            Write-Log "Stopped $($procs.Count) $pn process(es)"
        }
    }
    $stopDeadline = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $stopDeadline) {
        $alive = @(Get-Process -Name $targets -ErrorAction SilentlyContinue)
        if ($alive.Count -eq 0) { break }
        Start-Sleep -Milliseconds 300
    }
    Start-Sleep -Milliseconds 600

    # 2. Patch guiNConfig.json cleanly and verify full JSON before writing
    $raw = [System.IO.File]::ReadAllText($guiConfigPath, [System.Text.UTF8Encoding]::new($false))
    $curObj = $raw | ConvertFrom-Json
    $targetMtu = [int]$curObj.TunModeItem.Mtu
    if ($targetMtu -lt 1280 -or $targetMtu -gt 1500) {
        $targetMtu = 1380
    }

    if ($Mode -eq 'IPv4Only') {
        $raw = Set-JsonSectionField -JsonText $raw -SectionName 'TunModeItem'      -FieldName 'EnableIPv6Address'      -RawJsonValue 'false'
        $raw = Set-JsonSectionField -JsonText $raw -SectionName 'TunModeItem'      -FieldName 'Mtu'                    -RawJsonValue "$targetMtu"
        $raw = Set-JsonSectionField -JsonText $raw -SectionName 'RoutingBasicItem' -FieldName 'DomainStrategy4Singbox' -RawJsonValue '"ipv4_only"'
        $raw = Set-JsonSectionField -JsonText $raw -SectionName 'SimpleDNSItem'    -FieldName 'Strategy4Freedom'       -RawJsonValue '"ForceIPv4"'
        $raw = Set-JsonSectionField -JsonText $raw -SectionName 'SimpleDNSItem'    -FieldName 'Strategy4Proxy'         -RawJsonValue '"ForceIPv4"'
    } else {
        $raw = Set-JsonSectionField -JsonText $raw -SectionName 'TunModeItem'      -FieldName 'EnableIPv6Address'      -RawJsonValue 'true'
        $raw = Set-JsonSectionField -JsonText $raw -SectionName 'TunModeItem'      -FieldName 'Mtu'                    -RawJsonValue "$targetMtu"
        $raw = Set-JsonSectionField -JsonText $raw -SectionName 'RoutingBasicItem' -FieldName 'DomainStrategy4Singbox' -RawJsonValue 'null'
        $raw = Set-JsonSectionField -JsonText $raw -SectionName 'SimpleDNSItem'    -FieldName 'Strategy4Freedom'       -RawJsonValue 'null'
        $raw = Set-JsonSectionField -JsonText $raw -SectionName 'SimpleDNSItem'    -FieldName 'Strategy4Proxy'         -RawJsonValue 'null'
    }

    # Pre-write full JSON verification
    $verify = $raw | ConvertFrom-Json
    $wantV6 = ($Mode -eq 'DualStack')
    if ([bool]$verify.TunModeItem.EnableIPv6Address -ne $wantV6) {
        throw "Verification failed: EnableIPv6Address=$($verify.TunModeItem.EnableIPv6Address)"
    }
    if ($Mode -eq 'IPv4Only') {
        if ($verify.RoutingBasicItem.DomainStrategy4Singbox -ne 'ipv4_only' -or
            $verify.SimpleDNSItem.Strategy4Freedom -ne 'ForceIPv4' -or
            $verify.SimpleDNSItem.Strategy4Proxy -ne 'ForceIPv4') {
            throw 'Verification failed: IPv4 strategy fields did not match expected values'
        }
    }

    [System.IO.File]::WriteAllText($guiConfigPath, $raw, [System.Text.UTF8Encoding]::new($false))
    $result.enableIPv6Address      = [bool]$verify.TunModeItem.EnableIPv6Address
    $result.tunMtu                 = [int]$verify.TunModeItem.Mtu
    $result.domainStrategy4Singbox = $verify.RoutingBasicItem.DomainStrategy4Singbox
    $result.strategy4Freedom       = $verify.SimpleDNSItem.Strategy4Freedom
    $result.strategy4Proxy         = $verify.SimpleDNSItem.Strategy4Proxy
    Write-Log ("Patched guiNConfig.json OK: EnableIPv6Address=$($result.enableIPv6Address), Mtu=$($result.tunMtu), DomainStrategy4Singbox=$($result.domainStrategy4Singbox), Strategy4Freedom=$($result.strategy4Freedom), Strategy4Proxy=$($result.strategy4Proxy)")

    # 3. Relaunch v2rayN elevated and wait for singbox_tun + 0.0.0.0/0 -> 172.18.0.2
    Start-Process -FilePath $v2rayNExe -WorkingDirectory $V2rayNDir
    Write-Log 'Relaunched v2rayN.exe (elevated), waiting for singbox_tun...'

    $deadline = (Get-Date).AddSeconds($TunWaitSeconds)
    $ready = $false
    while ((Get-Date) -lt $deadline) {
        $ad = Get-NetAdapter -Name 'singbox_tun' -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up'
        $rt = Get-NetRoute -InterfaceAlias 'singbox_tun' -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Where-Object NextHop -eq '172.18.0.2'
        if ($ad -and $rt) {
            $ready = $true
            Start-Sleep -Seconds 2
            break
        }
        Start-Sleep -Seconds 1
    }

    if (-not $ready) {
        throw "Timed out waiting ($($TunWaitSeconds)s) for singbox_tun Up + 0.0.0.0/0 -> 172.18.0.2"
    }

    # Ensure Yeslip KS Allow TUN Adapter is present if Kill Switch rules exist
    $ksGroup = @(Get-NetFirewallRule -Group 'Yeslip-KillSwitch' -ErrorAction SilentlyContinue)
    if ($ksGroup.Count -gt 0) {
        $tunRule = Get-NetFirewallRule -DisplayName 'Yeslip KS Allow TUN Adapter' -ErrorAction SilentlyContinue
        if (-not $tunRule) {
            New-NetFirewallRule -DisplayName 'Yeslip KS Allow TUN Adapter' -Group 'Yeslip-KillSwitch' -Direction Outbound -Action Allow -Enabled True -Profile Any -Protocol Any -InterfaceAlias 'singbox_tun' | Out-Null
            Write-Log 'Added missing Yeslip KS Allow TUN Adapter rule'
        }
    }

    $if4 = Get-NetIPInterface -InterfaceAlias 'singbox_tun' -AddressFamily IPv4 -ErrorAction SilentlyContinue
    $v6Rt = @(Get-NetRoute -InterfaceAlias 'singbox_tun' -DestinationPrefix '::/0' -ErrorAction SilentlyContinue)
    $sbProc = Get-Process -Name 'sing-box' -ErrorAction SilentlyContinue | Select-Object -First 1
    $v6Udp = if ($sbProc) { @(Get-NetUDPEndpoint -OwningProcess $sbProc.Id -ErrorAction SilentlyContinue | Where-Object LocalAddress -eq '::').Count } else { -1 }

    $result.tunAdapterUp          = $true
    $result.tunNlMtuV4            = if ($if4) { $if4.NlMtu } else { $null }
    $result.tunHasV6DefaultRoute  = ($v6Rt.Count -gt 0)
    $result.singBoxV6UdpEndpoints = $v6Udp
    $result.success               = $true
    Save-Result $result

    Write-Log "=== v2rayN switched to $Mode OK (TunUp=True, NlMtuV4=$($result.tunNlMtuV4), TunV6Route=$($result.tunHasV6DefaultRoute), SingBoxV6Udp=$v6Udp) ==="
    exit 0
} catch {
    $msg = $_.Exception.Message
    if ($msg.Length -gt 400) { $msg = $msg.Substring(0, 400) + '... (truncated)' }
    Write-Log "ERROR: $msg"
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
