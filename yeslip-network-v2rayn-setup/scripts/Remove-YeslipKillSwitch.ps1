#Requires -Version 5.1
<#
.SYNOPSIS
    Safely roll back Yeslip Kill Switch rules, legacy watchdog task, and restore default outbound policy.
#>
[CmdletBinding()]
param(
    [string]$LogPath = 'D:\VPS\logs\killswitch-install.log',
    [switch]$Elevate
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new()
$RuleGroup = 'Yeslip-KillSwitch'
$LegacyTaskName = 'Yeslip-KillSwitch-Watchdog'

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
    $line = '{0} [Remove] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Add-Content -Path $LogPath -Value $line -Encoding UTF8
    Write-Output $line
}

if (-not (Test-IsAdmin)) {
    if ($Elevate) {
        $argsStr = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -LogPath "{1}"' -f $PSCommandPath, $LogPath
        $proc = Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argsStr -Wait -PassThru
        exit $proc.ExitCode
    }
    Write-Error 'Administrator privileges required. Re-run from an elevated PowerShell or pass -Elevate.'
    exit 1
}

# 1. Restore default outbound policy FIRST so connectivity returns immediately
Set-NetFirewallProfile -Profile Domain, Private, Public -DefaultOutboundAction NotConfigured
Write-Log 'Restored DefaultOutboundAction=NotConfigured on Domain, Private, Public'

# 2. Stop and unregister legacy watchdog task if present
$task = Get-ScheduledTask -TaskName $LegacyTaskName -ErrorAction SilentlyContinue
if ($task) {
    if ($task.State -eq 'Running') {
        Stop-ScheduledTask -TaskName $LegacyTaskName -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 300
    }
    Unregister-ScheduledTask -TaskName $LegacyTaskName -Confirm:$false -ErrorAction SilentlyContinue
    Write-Log "Removed scheduled task: $LegacyTaskName"
}

$watchProcs = Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -match 'Watch-YeslipKillSwitch\.ps1' }
foreach ($wp in $watchProcs) {
    Stop-Process -Id $wp.ProcessId -Force -ErrorAction SilentlyContinue
    Write-Log "Terminated legacy watchdog process PID=$($wp.ProcessId)"
}

# 3. Remove all Yeslip KS* rules and Yeslip-KillSwitch group rules
$rules = @(Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'Yeslip KS*' -or $_.Group -eq $RuleGroup })
if ($rules.Count -gt 0) {
    $rules | Remove-NetFirewallRule
    Write-Log "Removed $($rules.Count) Yeslip KS firewall rule(s)"
} else {
    Write-Log 'No Yeslip KS firewall rules found'
}

Write-Output 'rollback_done'
