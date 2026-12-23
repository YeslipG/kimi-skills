[CmdletBinding()]
param(
    [switch]$Install,
    [switch]$EnableIPv6,
    [string]$V2rayNPath = 'D:\Toolbox\v2rayN-windows-64\v2rayN.exe',
    [int]$TimeoutSeconds = 90
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new()
Add-Type -AssemblyName System.Windows.Forms
$TaskName = 'Yeslip-v2rayN-TUN-Startup'
$InstallDir = Split-Path -Parent $V2rayNPath
$ExePath = $V2rayNPath
$ConfigPath = Join-Path $InstallDir 'guiConfigs\guiNConfig.json'
$LogPath = Join-Path $PSScriptRoot 'v2rayn-tun-startup.log'

function Write-Log {
    param([string]$Message)
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Add-Content -Path $LogPath -Value $line -Encoding UTF8
}

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Start-ElevatedSelf {
    param([switch]$AsInstaller)
    $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
    if ($AsInstaller) {
        $arguments += ' -Install'
    }
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $arguments
}

function Show-StartupMessage {
    param(
        [string]$Text,
        [string]$Title,
        [System.Windows.Forms.MessageBoxIcon]$Icon
    )
    [void][System.Windows.Forms.MessageBox]::Show(
        $Text,
        $Title,
        [System.Windows.Forms.MessageBoxButtons]::OK,
        $Icon
    )
}

function Get-TunStartupStatus {
    $adapter = Get-NetAdapter -Name 'singbox_tun' -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up'
    $route = Get-NetRoute -InterfaceAlias 'singbox_tun' -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Where-Object NextHop -eq '172.18.0.2'
    $autoRouteConfig = $false
    $strictRouteConfig = $false
    $preConfigPath = Join-Path $InstallDir 'binConfigs\configPre.json'

    if (Test-Path $preConfigPath) {
        try {
            $preConfig = Get-Content -Path $preConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $tunInbound = $preConfig.inbounds | Where-Object type -eq 'tun' | Select-Object -First 1
            if ($tunInbound) {
                $autoRouteConfig = [bool]$tunInbound.auto_route
                $strictRouteConfig = [bool]$tunInbound.strict_route
            }
        } catch {
            Write-Log '读取 TUN 运行配置失败。'
        }
    }

    return [pscustomobject]@{
        AdapterUp = [bool]$adapter
        AutoRoute = ([bool]$adapter -and $autoRouteConfig -and [bool]$route)
        StrictRoute = ([bool]$adapter -and $strictRouteConfig)
    }
}

if ($Install) {
    if (-not (Test-Administrator)) {
        Start-ElevatedSelf -AsInstaller
        exit 0
    }

    $userId = '{0}\{1}' -f $env:USERDOMAIN, $env:USERNAME
    $actionArguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -V2rayNPath "{1}" -TimeoutSeconds {2}' -f $PSCommandPath, $V2rayNPath, $TimeoutSeconds
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $actionArguments
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $userId
    $principal = New-ScheduledTaskPrincipal -UserId $userId -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable

    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
    Write-Log '已注册管理员登录启动任务。'
    Write-Output "已注册任务：$TaskName"
    exit 0
}

if (-not (Test-Administrator)) {
    Start-ElevatedSelf
    exit 0
}

try {
    if (-not (Test-Path $ExePath)) {
        throw "未找到 v2rayN：$ExePath"
    }

    Set-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -Name ProxyEnable -Value 0
    Write-Log 'Windows 系统代理已关闭。'

    $edgePolicyPath = 'HKCU:\Software\Policies\Microsoft\Edge'
    $webRtcPolicy = '[{"handling":"disable_non_proxied_udp","url":"*"}]'
    $currentWebRtc = (Get-ItemProperty -Path $edgePolicyPath -Name WebRtcIPHandlingUrl -ErrorAction SilentlyContinue).WebRtcIPHandlingUrl
    if ($currentWebRtc -ne $webRtcPolicy) {
        New-Item -Path $edgePolicyPath -Force | Out-Null
        New-ItemProperty -Path $edgePolicyPath -Name WebRtcIPHandlingUrl -PropertyType String -Force -Value $webRtcPolicy | Out-Null
        Write-Log '已写入 Edge WebRTC 防泄露策略。'
    }

    if (Test-Path $ConfigPath) {
        $config = Get-Content -Path $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $changed = $false

        if ($config.SystemProxyItem.SysProxyType -ne 0) {
            $config.SystemProxyItem.SysProxyType = 0
            $changed = $true
        }
        if (-not $config.TunModeItem.EnableTun) {
            $config.TunModeItem.EnableTun = $true
            $changed = $true
        }
        if (-not $config.TunModeItem.AutoRoute) {
            $config.TunModeItem.AutoRoute = $true
            $changed = $true
        }
        if (-not $config.TunModeItem.StrictRoute) {
            $config.TunModeItem.StrictRoute = $true
            $changed = $true
        }

        $wantIPv6 = [bool]$EnableIPv6
        if ([bool]$config.TunModeItem.EnableIPv6Address -ne $wantIPv6) {
            $config.TunModeItem.EnableIPv6Address = $wantIPv6
            $changed = $true
        }
        if (-not $wantIPv6) {
            if ($config.RoutingBasicItem.DomainStrategy4Singbox -ne 'ipv4_only') {
                $config.RoutingBasicItem.DomainStrategy4Singbox = 'ipv4_only'
                $changed = $true
            }
            if ($config.SimpleDNSItem.Strategy4Freedom -ne 'ForceIPv4') {
                $config.SimpleDNSItem.Strategy4Freedom = 'ForceIPv4'
                $changed = $true
            }
            if ($config.SimpleDNSItem.Strategy4Proxy -ne 'ForceIPv4') {
                $config.SimpleDNSItem.Strategy4Proxy = 'ForceIPv4'
                $changed = $true
            }
        }
        if (-not $config.TunModeItem.Mtu -or $config.TunModeItem.Mtu -lt 1280 -or $config.TunModeItem.Mtu -gt 1500) {
            $config.TunModeItem.Mtu = 1380
            $changed = $true
        }

        if ($changed) {
            Copy-Item -Path $ConfigPath -Destination "$ConfigPath.startup.bak" -Force
            $config | ConvertTo-Json -Depth 100 | Set-Content -Path $ConfigPath -Encoding UTF8
            Write-Log '已确认 TUN、Auto Route、Strict Route 和系统代理配置。'
        }
    }

    if (-not (Get-Process -Name 'v2rayN' -ErrorAction SilentlyContinue)) {
        Start-Process -FilePath $ExePath -WorkingDirectory $InstallDir
        Write-Log '已启动 v2rayN。'
    } else {
        Write-Log 'v2rayN 已在运行，等待 singbox_tun。'
    }

    $status = $null
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        $status = Get-TunStartupStatus
        if ($status.AdapterUp -and $status.AutoRoute -and $status.StrictRoute) {
            break
        }
        Start-Sleep -Seconds 2
    }

    $adapterText = if ($status.AdapterUp) { '开启' } else { '开启失败' }
    $autoRouteText = if ($status.AutoRoute) { '开启' } else { '开启失败' }
    $strictRouteText = if ($status.StrictRoute) { '开启' } else { '开启失败' }
    $summary = "singbox_tun：$adapterText`nAuto Route：$autoRouteText`nStrict Route：$strictRouteText"
    Write-Log ($summary -replace "`r?`n", '；')

    if ($status.AdapterUp -and $status.AutoRoute -and $status.StrictRoute) {
        Show-StartupMessage -Text ("v2rayN TUN 启动状态：`n`n" + $summary) -Title 'TUN 启动确认' -Icon ([System.Windows.Forms.MessageBoxIcon]::Information)
        exit 0
    }

    Show-StartupMessage -Text ("TUN 启动状态检查未通过：`n`n" + $summary) -Title 'TUN 开启失败' -Icon ([System.Windows.Forms.MessageBoxIcon]::Error)
    exit 1
} catch {
    Write-Log ('启动失败：' + $_.Exception.Message)
    Show-StartupMessage -Text ('启动检查失败：' + $_.Exception.Message) -Title 'TUN 启动错误' -Icon ([System.Windows.Forms.MessageBoxIcon]::Error)
    exit 1
}
