#Requires -Version 5.1
<#
.SYNOPSIS
    Read-only audit of Yeslip Kill Switch rules, firewall profiles, DHCP compatibility, MTU,
    IPv4-only TUN policy, sing-box health, and active uplink (Wi-Fi / 4G LTE / Ethernet / USB).
#>
[CmdletBinding()]
param(
    [switch]$Live,
    [string]$V2rayNDir = 'D:\Toolbox\v2rayN-windows-64'
)

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new()
$rows = New-Object System.Collections.Generic.List[object]

function Add-Row([string]$Check, [string]$Status, [string]$Detail) {
    $rows.Add([pscustomobject]@{ Check = $Check; Status = $Status; Detail = $Detail })
}

# 1. Firewall profiles
$profiles = Get-NetFirewallProfile
$notOn = @($profiles | Where-Object { $_.Enabled -ne 'True' })
$notBlock = @($profiles | Where-Object { $_.DefaultOutboundAction -ne 'Block' })
if ($notOn.Count -eq 0 -and $notBlock.Count -eq 0) {
    Add-Row 'Firewall DefaultOutbound' 'PASS' 'Domain/Private/Public all Enabled=True, DefaultOutboundAction=Block'
} else {
    $desc = ($profiles | ForEach-Object { "$($_.Name):En=$($_.Enabled)/Out=$($_.DefaultOutboundAction)" }) -join '; '
    Add-Row 'Firewall DefaultOutbound' 'FAIL' $desc
}

# 2. Explicit Block rule check (must be 0 under Yeslip KS*)
$ksRules = @(Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'Yeslip KS*' -or $_.Group -eq 'Yeslip-KillSwitch' })
$blockRules = @($ksRules | Where-Object { $_.Action -eq 'Block' -and $_.Enabled -eq 'True' })
if ($blockRules.Count -eq 0) {
    Add-Row 'Explicit KS Block Rules' 'PASS' '0 enabled explicit Block rules (will not override DHCP-Out)'
} else {
    Add-Row 'Explicit KS Block Rules' 'FAIL' (($blockRules.DisplayName) -join ', ')
}

# 3. Legacy watchdog task & process
$task = Get-ScheduledTask -TaskName 'Yeslip-KillSwitch-Watchdog' -ErrorAction SilentlyContinue
$wproc = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match 'Watch-YeslipKillSwitch\.ps1' })
if (-not $task -and $wproc.Count -eq 0) {
    Add-Row 'Legacy Watchdog' 'PASS' 'Task removed and no Watch-YeslipKillSwitch process running'
} else {
    Add-Row 'Legacy Watchdog' 'FAIL' ("TaskExists=$([bool]$task), RunningProcs=$($wproc.Count)")
}

# 4. Mandatory Allow rules (adapts to IPv4-only vs DualStack TUN config)
$guiCfgPath = Join-Path $V2rayNDir 'guiConfigs\guiNConfig.json'
$cfgObj = $null
$cfgMtu = $null
$cfgTunV6 = $false
if (Test-Path $guiCfgPath) {
    $cfgObj = Get-Content $guiCfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $cfgMtu = $cfgObj.TunModeItem.Mtu
    $cfgTunV6 = [bool]$cfgObj.TunModeItem.EnableIPv6Address
}

$enabledNames = @($ksRules | Where-Object { $_.Enabled -eq 'True' -and $_.Action -eq 'Allow' } | ForEach-Object { $_.DisplayName })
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
if ($cfgTunV6) { $required += 'Yeslip KS Allow TUN Addr v6' }

$missing = @($required | Where-Object { $_ -notin $enabledNames })
if ($missing.Count -eq 0) {
    Add-Row 'Mandatory Allow Rules' 'PASS' "$($required.Count)/$($required.Count) present and enabled"
} else {
    Add-Row 'Mandatory Allow Rules' 'FAIL' ('Missing: ' + ($missing -join ', '))
}

# 4b. Firewall IPv4-only vs DualStack consistency check
$sbRule = $ksRules | Where-Object { $_.DisplayName -eq 'Yeslip KS Allow sing-box' } | Select-Object -First 1
$sbRA = if ($sbRule) { @(($sbRule | Get-NetFirewallAddressFilter).RemoteAddress) } else { @() }
$sbIsIPv4Only = ($sbRA.Count -gt 0 -and -not ($sbRA -contains 'Any') -and (@($sbRA | Where-Object { $_ -match ':' }).Count -eq 0))
$hasTunV6Rule = ($enabledNames -contains 'Yeslip KS Allow TUN Addr v6')
if (-not $cfgTunV6) {
    if ($sbIsIPv4Only -and -not $hasTunV6Rule) {
        Add-Row 'Kill Switch IP Policy' 'PASS' 'IPv4-only enforced (sing-box/xray/TUN scoped to IPv4, no public IPv6 Allow)'
    } else {
        Add-Row 'Kill Switch IP Policy' 'WARN' "v2rayN is IPv4-only, but firewall still allows IPv6 (singboxIPv4Only=$sbIsIPv4Only, TunV6Rule=$hasTunV6Rule)"
    }
} else {
    Add-Row 'Kill Switch IP Policy' 'INFO' "DualStack config (singboxIPv4Only=$sbIsIPv4Only, TunV6Rule=$hasTunV6Rule)"
}

# 5. Mode detection (SplitCN vs Strict) & Tailscale
$cnChunks = @($enabledNames | Where-Object { $_ -like 'Yeslip KS Allow CN *' -and $_ -notlike '*DNS*' })
$modeText = if ($cnChunks.Count -gt 0) { "SplitCN ($($cnChunks.Count) CN chunks)" } else { 'Strict (no CN bypass)' }
$tsRule = ($enabledNames -contains 'Yeslip KS Allow Tailscale')
Add-Row 'Kill Switch Mode' 'INFO' "$modeText; TailscaleAllow=$tsRule; TotalAllow=$($enabledNames.Count)"

# 6. Core DHCP-Out system rules
$sysDhcp = @(Get-NetFirewallRule -Direction Outbound -Action Allow -Enabled True -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'DHCP-Out|DHCPV6-Out' })
if ($sysDhcp.Count -ge 2) {
    Add-Row 'Windows Core DHCP-Out' 'PASS' "$($sysDhcp.Count) built-in rules enabled"
} else {
    Add-Row 'Windows Core DHCP-Out' 'WARN' "Only $($sysDhcp.Count) built-in DHCP-Out rule(s) found"
}

# 7. TUN adapter, MTU & IPv4-only vs DualStack consistency
$tun4 = Get-NetIPInterface -InterfaceAlias 'singbox_tun' -AddressFamily IPv4 -ErrorAction SilentlyContinue
$tunV6Rt = @(Get-NetRoute -InterfaceAlias 'singbox_tun' -DestinationPrefix '::/0' -ErrorAction SilentlyContinue)
if ($tun4 -and $tun4.ConnectionState -eq 'Connected') {
    $stackBad = ((-not $cfgTunV6) -and ($tunV6Rt.Count -gt 0))
    $mtuStatus = if ($stackBad) { 'FAIL' } elseif ($tun4.NlMtu -ge 1280 -and $tun4.NlMtu -le 1400) { 'PASS' } elseif ($tun4.NlMtu -le 1500) { 'INFO' } else { 'WARN' }
    Add-Row 'singbox_tun MTU & Stack' $mtuStatus "ConfigMtu=$cfgMtu, LiveV4=$($tun4.NlMtu), EnableIPv6=$cfgTunV6, TunV6Route=$($tunV6Rt.Count -gt 0)"
} else {
    Add-Row 'singbox_tun MTU & Stack' 'WARN' "singbox_tun not connected (ConfigMtu=$cfgMtu, EnableIPv6=$cfgTunV6)"
}

# 8. sing-box health (detect IPv6 self-routing UDP loop)
$sbProc = Get-Process -Name 'sing-box' -ErrorAction SilentlyContinue | Select-Object -First 1
if ($sbProc) {
    $v6Udp = @(Get-NetUDPEndpoint -OwningProcess $sbProc.Id -ErrorAction SilentlyContinue | Where-Object LocalAddress -eq '::').Count
    $sbSt = if ($v6Udp -lt 50) { 'PASS' } elseif ($v6Udp -lt 200) { 'WARN' } else { 'FAIL' }
    Add-Row 'sing-box Health' $sbSt "PID=$($sbProc.Id), Handles=$($sbProc.Handles), IPv6_UDP_Sockets=$v6Udp"
} else {
    Add-Row 'sing-box Health' 'WARN' 'sing-box process not running'
}

# 9. Optional live socket/network verification (auto-detect active physical uplink: WLAN / 4G / Ethernet / USB)
if ($Live) {
    $upPhys = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
        $_.Status -eq 'Up' -and $_.Name -notin @('singbox_tun', 'Tailscale') -and $_.InterfaceDescription -notmatch 'sing-tun|Tailscale|Loopback|Bluetooth'
    })
    $physAd = $upPhys | Select-Object -First 1
    $physName = if ($physAd) { $physAd.Name } else { $null }
    $physIp4 = if ($physName) {
        (Get-NetIPAddress -InterfaceAlias $physName -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object AddressState -eq 'Preferred' | Select-Object -First 1).IPAddress
    } else { $null }
    $gw4 = if ($physName) {
        (Get-NetRoute -InterfaceAlias $physName -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Select-Object -First 1).NextHop
    } else { $null }
    $gw6 = if ($physName) {
        (Get-NetRoute -InterfaceAlias $physName -DestinationPrefix '::/0' -ErrorAction SilentlyContinue | Select-Object -First 1).NextHop
    } else { $null }
    $isCellular = ($physAd -and ($physAd.InterfaceDescription -match 'Quectel|Mobile Broadband|WWAN|Cellular' -or $physName -match '手机网络|Cellular'))

    if ($physName) {
        Add-Row 'Active Uplink' 'INFO' "$physName ($($physAd.InterfaceDescription)), IPv4=$physIp4"
    } else {
        Add-Row 'Active Uplink' 'WARN' 'No active physical uplink adapter found'
    }

    if ($gw4 -and -not $isCellular) {
        $p4 = Test-Connection -ComputerName $gw4 -Count 2 -Quiet -ErrorAction SilentlyContinue
        Add-Row 'Uplink Gateway v4 Ping' $(if ($p4) { 'PASS' } else { 'FAIL' }) "Gateway $gw4 reachable=$p4"
    } elseif ($physIp4 -and $isCellular) {
        $pOut = (& ping.exe -n 2 -S $physIp4 -w 1500 119.29.29.29 2>&1) -join ' '
        $pOk = $pOut -match 'TTL=|time[<=]|时间[<=]'
        Add-Row 'Uplink Direct CN Ping' $(if ($pOk) { 'PASS' } else { 'FAIL' }) "4G ($physIp4) -> 119.29.29.29 ok=$pOk"
    }

    if ($gw6 -and $physAd -and -not $isCellular) {
        $p6out = (& ping.exe -6 -n 2 -w 1500 "$gw6%$($physAd.ifIndex)" 2>&1) -join ' '
        $p6ok = $p6out -match 'TTL=|time[<=]|时间[<=]'
        Add-Row 'Uplink Gateway v6 Ping' $(if ($p6ok) { 'PASS' } else { 'WARN' }) "Gateway $gw6%$($physAd.ifIndex) ok=$p6ok"
    }

    if ($physIp4) {
        # Test direct foreign bypass on physical IP (MUST be blocked with WSAEACCES 10013!)
        $s1 = New-Object System.Net.Sockets.TcpClient
        try {
            $s1.Client.Bind([System.Net.IPEndPoint]::new([System.Net.IPAddress]::Parse($physIp4), 0))
            $ar = $s1.BeginConnect('1.1.1.1', 443, $null, $null)
            if ($ar.AsyncWaitHandle.WaitOne(2000)) {
                $s1.EndConnect($ar)
                Add-Row 'Uplink->1.1.1.1 Bypass' 'FAIL' 'UNEXPECTEDLY CONNECTED (foreign bypass NOT blocked!)'
            } else {
                Add-Row 'Uplink->1.1.1.1 Bypass' 'WARN' 'Timed out (no immediate WSAEACCES 10013)'
            }
        } catch {
            $code = $_.Exception.InnerException.NativeErrorCode
            if ($code -eq 10013) {
                Add-Row 'Uplink->1.1.1.1 Bypass' 'PASS' 'Blocked by firewall (WSAEACCES 10013)'
            } else {
                Add-Row 'Uplink->1.1.1.1 Bypass' 'INFO' "Connect failed with code=$code"
            }
        } finally { $s1.Close() }

        # Test direct CN IP on physical IP (expected OK in SplitCN, blocked 10013 in Strict)
        $s2 = New-Object System.Net.Sockets.TcpClient
        try {
            $s2.Client.Bind([System.Net.IPEndPoint]::new([System.Net.IPAddress]::Parse($physIp4), 0))
            $ar2 = $s2.BeginConnect('223.5.5.5', 443, $null, $null)
            if ($ar2.AsyncWaitHandle.WaitOne(3000)) {
                $s2.EndConnect($ar2)
                if ($cnChunks.Count -gt 0) {
                    Add-Row 'Uplink->223.5.5.5 (CN)' 'PASS' 'Connected directly as expected for SplitCN'
                } else {
                    Add-Row 'Uplink->223.5.5.5 (CN)' 'FAIL' 'UNEXPECTEDLY CONNECTED directly (expected blocked in Strict mode)'
                }
            } else {
                Add-Row 'Uplink->223.5.5.5 (CN)' 'WARN' 'Timed out'
            }
        } catch {
            $code2 = $_.Exception.InnerException.NativeErrorCode
            if ($cnChunks.Count -eq 0 -and $code2 -eq 10013) {
                Add-Row 'Uplink->223.5.5.5 (CN)' 'PASS' 'Blocked (WSAEACCES 10013) as expected for Strict'
            } else {
                Add-Row 'Uplink->223.5.5.5 (CN)' 'FAIL' "Blocked/Error code=$code2"
            }
        } finally { $s2.Close() }
    }

    # Domestic auto (NO --ipv4 flag! Proves default browser resolution works without IPv6 reset)
    foreach ($site in @(
        @('TUN->Baidu (CN auto)',    'https://www.baidu.com',             '200'),
        @('TUN->Bilibili (CN auto)', 'https://www.bilibili.com',          '200'),
        @('TUN->Feishu (CN auto)',   'https://www.feishu.cn',             '200'),
        @('TUN->Google (Proxy)',     'https://www.google.com/generate_204','204')
    )) {
        $out = (& curl.exe -sS --max-time 8 -o NUL -w '%{http_code}|%{remote_ip}|%{time_total}s' $site[1] 2>&1) -join ' '
        if ($out -match "^($($site[2])|301|302)\|") {
            Add-Row $site[0] 'PASS' $out
        } else {
            Add-Row $site[0] 'FAIL' $out
        }
    }
}

$rows | Format-Table -AutoSize -Wrap
$fails = @($rows | Where-Object Status -eq 'FAIL').Count
$warns = @($rows | Where-Object Status -eq 'WARN').Count
Write-Output "Summary: FAIL=$fails, WARN=$warns"
if ($fails -gt 0) { exit 1 }
exit 0
