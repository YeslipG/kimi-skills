[CmdletBinding()]
param(
    [switch]$Online,
    [string]$V2rayNPath = 'D:\Toolbox\v2rayN-windows-64\v2rayN.exe'
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new()
$results = New-Object System.Collections.Generic.List[object]
$installDir = Split-Path -Parent $V2rayNPath

function Add-Check {
    param(
        [string]$Name,
        [string]$Status,
        [string]$Evidence
    )
    $results.Add([pscustomobject]@{
        Check = $Name
        Status = $Status
        Evidence = $Evidence
    })
}

$internetSettings = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
if ($internetSettings.ProxyEnable -eq 0) {
    Add-Check 'Windows 系统代理' 'PASS' 'ProxyEnable=0'
} else {
    Add-Check 'Windows 系统代理' 'FAIL' "ProxyEnable=$($internetSettings.ProxyEnable)，TUN 模式应为 0"
}

$adapter = Get-NetAdapter -Name 'singbox_tun' -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up'
if ($adapter) {
    Add-Check 'singbox_tun' 'PASS' "$($adapter.Name) / $($adapter.InterfaceDescription)"
} else {
    Add-Check 'singbox_tun' 'FAIL' '网卡不存在或未处于 Up'
}

$route = Get-NetRoute -InterfaceAlias 'singbox_tun' -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Where-Object NextHop -eq '172.18.0.2'
if ($route) {
    Add-Check 'Auto Route' 'PASS' '0.0.0.0/0 -> 172.18.0.2'
} else {
    Add-Check 'Auto Route' 'FAIL' '未发现指向 172.18.0.2 的默认路由'
}

$preConfigPath = Join-Path $installDir 'binConfigs\configPre.json'
if (Test-Path $preConfigPath) {
    $preConfig = Get-Content -Path $preConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $tunInbound = $preConfig.inbounds | Where-Object type -eq 'tun' | Select-Object -First 1
    if ($tunInbound -and $tunInbound.auto_route -and $tunInbound.strict_route) {
        Add-Check 'Strict Route' 'PASS' 'auto_route=true，strict_route=true'
    } else {
        Add-Check 'Strict Route' 'FAIL' '生成配置未同时满足 auto_route 和 strict_route'
    }
} else {
    Add-Check 'Strict Route' 'FAIL' "缺少 $preConfigPath"
}

$edgePolicyPath = 'HKCU:\Software\Policies\Microsoft\Edge'
$edgePolicy = Get-ItemProperty -Path $edgePolicyPath -ErrorAction SilentlyContinue
if ($edgePolicy.WebRtcIPHandlingUrl -match 'disable_non_proxied_udp') {
    Add-Check 'Edge WebRTC 策略' 'PASS' $edgePolicy.WebRtcIPHandlingUrl
} else {
    Add-Check 'Edge WebRTC 策略' 'FAIL' '未发现 disable_non_proxied_udp'
}

$firewallProfiles = Get-NetFirewallProfile
$notBlocked = $firewallProfiles | Where-Object { $_.DefaultOutboundAction -ne 'Block' }
if ($notBlocked) {
    Add-Check 'Kill Switch 静态状态' 'WARN' '至少一个防火墙配置文件不是默认出站 Block，断连兜底未验证'
} else {
    Add-Check 'Kill Switch 静态状态' 'PASS' '所有配置文件均为默认出站 Block，仍需断连实测'
}

$guiConfigPath = Join-Path $installDir 'guiConfigs\guiNConfig.json'
if (Test-Path $guiConfigPath) {
    $guiConfig = Get-Content -Path $guiConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($guiConfig.SystemProxyItem.SysProxyType -ne 0) {
        Add-Check '系统代理配置漂移' 'WARN' "GUI SysProxyType=$($guiConfig.SystemProxyItem.SysProxyType)，手动重启后需复查"
    } else {
        Add-Check '系统代理配置漂移' 'PASS' 'GUI SysProxyType=0'
    }
}

# IPv6：支持双栈与纯 IPv4 策略判断。纯 IPv4 策略下若防火墙默认出站 Block，则海外 IPv6 旁路已受拦截。
$globalV6 = Get-NetIPAddress -AddressFamily IPv6 -ErrorAction SilentlyContinue | Where-Object {
    $_.IPAddress -ne '::1' -and -not $_.IPAddress.StartsWith('fe80:') -and
    $_.AddressState -eq 'Preferred' -and $_.InterfaceAlias -ne 'singbox_tun' -and
    -not $_.IPAddress.StartsWith('fd7a:115c:a1e0:')
}
$v6Route = Get-NetRoute -AddressFamily IPv6 -DestinationPrefix '::/0' -ErrorAction SilentlyContinue
$tunV6Enabled = $false
if ($guiConfig -and $guiConfig.TunModeItem) {
    $tunV6Enabled = [bool]$guiConfig.TunModeItem.EnableIPv6Address
}
$ksAllBlock = (-not $notBlocked)

if ($globalV6) {
    $v6List = (($globalV6.IPAddress | Sort-Object -Unique) -join ', ')
    if ($tunV6Enabled) {
        Add-Check 'IPv6 状态' 'INFO' "公网 IPv6 $v6List，TUN 承载已开启"
    } elseif ($ksAllBlock) {
        Add-Check 'IPv6 状态' 'PASS' "纯 IPv4 策略（EnableIPv6Address=false）；公网 IPv6 $v6List，已由防火墙默认出站 Block 拦截海外旁路"
    } else {
        Add-Check 'IPv6 泄漏风险' 'WARN' "存在公网 IPv6 $v6List，且 TunModeItem.EnableIPv6Address=false、无默认出站 Block"
    }
} else {
    if ($tunV6Enabled) {
        Add-Check 'IPv6 策略风险' 'WARN' '物理网卡无公网 IPv6，但 TunModeItem.EnableIPv6Address=true，易触发国内 IPv6 握手失败或 sing-box 自环'
    } else {
        Add-Check 'IPv6 状态' 'PASS' '纯 IPv4 模式（无公网 IPv6，TUN IPv6 已关闭）'
    }
}

if ($v6Route) {
    Add-Check 'IPv6 默认路由' 'INFO' (($v6Route | ForEach-Object { "$($_.InterfaceAlias):$($_.NextHop)" }) -join ', ')
} else {
    Add-Check 'IPv6 默认路由' 'INFO' '无 ::/0，纯 IPv4 出网'
}

$tunMtu = $null
if ($guiConfig -and $guiConfig.TunModeItem) { $tunMtu = $guiConfig.TunModeItem.Mtu }
if ($tunMtu -and ($tunMtu -lt 1280 -or $tunMtu -gt 1500)) {
    Add-Check 'TUN MTU' 'WARN' "Mtu=$tunMtu，部分站点可能 TLS 握手失败，建议 1280~1500（热点推荐 1380）"
} elseif ($tunMtu) {
    Add-Check 'TUN MTU' 'PASS' "Mtu=$tunMtu"
}

function Test-WebSite {
    param([string]$Url)
    $output = & curl.exe -o NUL -sS --max-time 20 -w '%{http_code}' $Url 2>&1
    return ($output -join ' ').Trim()
}

if ($Online) {
    try {
        $foreignIP = (& curl.exe -sS --max-time 20 'https://api.ipify.org' 2>&1 | Out-String).Trim()
        Add-Check '国外出口 IPv4' 'INFO' $foreignIP
    } catch {
        Add-Check '国外出口 IPv4' 'FAIL' $_.Exception.Message
    }

    if (-not $tunV6Enabled) {
        Add-Check 'IPv6 出口' 'PASS' '纯 IPv4 策略已关闭 IPv6 出口（跳过 -6 探测）'
    } else {
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $v6Exit = (& curl.exe -6 -sS --max-time 20 'https://api64.ipify.org' 2>&1 | Out-String).Trim()
        $ErrorActionPreference = $prevEap
        if ($v6Exit -match '^[0-9a-fA-F:]+$') {
            Add-Check 'IPv6 出口' 'INFO' $v6Exit
        } else {
            Add-Check 'IPv6 出口' 'INFO' "不可用：$v6Exit"
        }
    }

    try {
        $domesticResult = (& curl.exe -sS --max-time 20 'https://myip.ipip.net' 2>&1 | Out-String).Trim()
        Add-Check '国内 DIRECT 结果' 'INFO' $domesticResult
    } catch {
        Add-Check '国内 DIRECT 结果' 'WARN' $_.Exception.Message
    }

    foreach ($url in @('https://www.youtube.com', 'https://x.com', 'https://gemini.google.com')) {
        $result = Test-WebSite $url
        if ($result -match '200|301|302|303|307|308') {
            Add-Check "站点 $url" 'PASS' "HTTP $result"
        } else {
            Add-Check "站点 $url" 'WARN' $result
        }
    }

    try {
        $headers = (& curl.exe -sS --max-time 20 'https://httpbin.org/headers' 2>&1 | Out-String).Trim()
        if ($headers -match 'X-Forwarded-For|Client-IP|"Via"') {
            Add-Check '代理请求头' 'FAIL' '发现可能携带源信息的请求头'
        } else {
            Add-Check '代理请求头' 'PASS' '未见 X-Forwarded-For、Via、Client-IP'
        }
    } catch {
        Add-Check '代理请求头' 'WARN' $_.Exception.Message
    }
}

$results | Format-Table -AutoSize -Wrap
$failures = @($results | Where-Object Status -eq 'FAIL').Count
$warnings = @($results | Where-Object Status -eq 'WARN').Count
Write-Output "检测完成：FAIL=$failures，WARN=$warnings，INFO=$(@($results | Where-Object Status -eq 'INFO').Count)"

if ($failures -gt 0) {
    exit 1
}
exit 0
