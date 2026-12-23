#Requires -Version 5.1
<#
.SYNOPSIS
    Interactive launcher for Yeslip Kill Switch & v2rayN mode double-click .cmd shortcuts.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('SplitCN', 'Strict', 'Test', 'Remove', 'IPv4Mode', 'DualStack')]
    [string]$Action
)

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new()
$scriptDir = $PSScriptRoot
$needsAdmin = ($Action -in @('SplitCN', 'Strict', 'Remove', 'IPv4Mode', 'DualStack'))

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if ($needsAdmin -and -not (Test-IsAdmin)) {
    try {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList @(
            '-NoProfile',
            '-ExecutionPolicy', 'Bypass',
            '-File', ('"{0}"' -f $PSCommandPath),
            '-Action', $Action
        )
        exit 0
    } catch {
        Write-Host ('UAC elevation was cancelled or failed: ' + $_.Exception.Message) -ForegroundColor Red
        Write-Host 'Press Enter to close...'
        [void](Read-Host)
        exit 1
    }
}

$host.UI.RawUI.WindowTitle = "Yeslip Kill Switch - $Action"
$exitCode = 0

try {
    switch ($Action) {
        'SplitCN' {
            Write-Host '=== [1/2] Installing IPv4-only Kill Switch (SplitCN) & syncing v2rayN IPv4Only ===' -ForegroundColor Cyan
            & (Join-Path $scriptDir 'Install-YeslipKillSwitch.ps1') -Mode SplitCN -SyncV2rayN
            $exitCode = $LASTEXITCODE
            Write-Host ''
            if ($exitCode -eq 0) {
                Write-Host '=== [2/2] Running live verification (Kill Switch + IPGuard) ===' -ForegroundColor Cyan
                & (Join-Path $scriptDir 'Test-YeslipKillSwitch.ps1') -Live
                $testCode = $LASTEXITCODE
                $ipGuard = 'C:\Users\yesli\.agents\skills\yeslip-network-v2rayn-ip-guard\scripts\Test-v2rayN-IPGuard.ps1'
                if (Test-Path $ipGuard) {
                    Write-Host ''
                    & $ipGuard
                }
                Write-Host ''
                if ($testCode -eq 0) {
                    Write-Host 'ALL CHECKS PASSED. IPv4-only Kill Switch (SplitCN) + v2rayN are active.' -ForegroundColor Green
                } else {
                    Write-Host "Install OK, but live check reported FAIL (code=$testCode). Review rows above." -ForegroundColor Yellow
                }
            } else {
                Write-Host "Install FAILED (code=$exitCode). DefaultOutboundAction was NOT left locked. See D:\VPS\logs\killswitch-install.log" -ForegroundColor Red
            }
        }
        'Strict' {
            Write-Host '=== [1/2] Installing IPv4-only Kill Switch (Strict) & syncing v2rayN IPv4Only ===' -ForegroundColor Cyan
            & (Join-Path $scriptDir 'Install-YeslipKillSwitch.ps1') -Mode Strict -SyncV2rayN
            $exitCode = $LASTEXITCODE
            Write-Host ''
            if ($exitCode -eq 0) {
                Write-Host '=== [2/2] Running live verification (Kill Switch + IPGuard) ===' -ForegroundColor Cyan
                & (Join-Path $scriptDir 'Test-YeslipKillSwitch.ps1') -Live
                $testCode = $LASTEXITCODE
                $ipGuard = 'C:\Users\yesli\.agents\skills\yeslip-network-v2rayn-ip-guard\scripts\Test-v2rayN-IPGuard.ps1'
                if (Test-Path $ipGuard) {
                    Write-Host ''
                    & $ipGuard
                }
                Write-Host ''
                if ($testCode -eq 0) {
                    Write-Host 'ALL CHECKS PASSED. IPv4-only Kill Switch (Strict) + v2rayN are active.' -ForegroundColor Green
                } else {
                    Write-Host "Install OK, but live check reported FAIL (code=$testCode). Review rows above." -ForegroundColor Yellow
                }
            } else {
                Write-Host "Install FAILED (code=$exitCode). DefaultOutboundAction was NOT left locked. See D:\VPS\logs\killswitch-install.log" -ForegroundColor Red
            }
        }
        'IPv4Mode' {
            Write-Host '=== [1/2] Switching v2rayN to IPv4Only mode & restarting v2rayN ===' -ForegroundColor Cyan
            & (Join-Path $scriptDir 'Set-v2rayN-IPv4Mode.ps1') -Mode IPv4Only
            $exitCode = $LASTEXITCODE
            Write-Host ''
            if ($exitCode -eq 0) {
                Write-Host '=== [2/2] Running live verification (domestic + foreign + Kill Switch) ===' -ForegroundColor Cyan
                & (Join-Path $scriptDir 'Test-YeslipKillSwitch.ps1') -Live
                $testCode = $LASTEXITCODE
                $ipGuard = 'C:\Users\yesli\.agents\skills\yeslip-network-v2rayn-ip-guard\scripts\Test-v2rayN-IPGuard.ps1'
                if (Test-Path $ipGuard) {
                    Write-Host ''
                    & $ipGuard
                }
                Write-Host ''
                if ($testCode -eq 0) {
                    Write-Host 'ALL CHECKS PASSED. v2rayN IPv4-only mode is active.' -ForegroundColor Green
                } else {
                    Write-Host "Switch OK, but live check reported FAIL (code=$testCode). Review rows above." -ForegroundColor Yellow
                }
            } else {
                Write-Host "Switch FAILED (code=$exitCode). See D:\VPS\logs\killswitch-install.log" -ForegroundColor Red
            }
        }
        'DualStack' {
            Write-Host '=== [1/2] Switching v2rayN back to DualStack (IPv4+IPv6) & restarting v2rayN ===' -ForegroundColor Cyan
            & (Join-Path $scriptDir 'Set-v2rayN-IPv4Mode.ps1') -Mode DualStack
            $exitCode = $LASTEXITCODE
            Write-Host ''
            if ($exitCode -eq 0) {
                Write-Host '=== [2/2] Running live verification ===' -ForegroundColor Cyan
                & (Join-Path $scriptDir 'Test-YeslipKillSwitch.ps1') -Live
            }
        }
        'Test' {
            Write-Host '=== [1/2] Kill Switch & Network Audit (Live, Read-Only) ===' -ForegroundColor Cyan
            & (Join-Path $scriptDir 'Test-YeslipKillSwitch.ps1') -Live
            $exitCode = $LASTEXITCODE
            $ipGuard = 'C:\Users\yesli\.agents\skills\yeslip-network-v2rayn-ip-guard\scripts\Test-v2rayN-IPGuard.ps1'
            if (Test-Path $ipGuard) {
                Write-Host ''
                Write-Host '=== [2/2] v2rayN IPGuard Check ===' -ForegroundColor Cyan
                & $ipGuard
            }
        }
        'Remove' {
            Write-Host '=== Rolling back Yeslip Kill Switch ===' -ForegroundColor Yellow
            & (Join-Path $scriptDir 'Remove-YeslipKillSwitch.ps1')
            $exitCode = $LASTEXITCODE
            Write-Host ''
            Get-NetFirewallProfile | Select-Object Name, Enabled, DefaultOutboundAction | Format-Table -AutoSize
            if ($exitCode -eq 0) {
                Write-Host 'Rollback completed. DefaultOutboundAction restored to NotConfigured.' -ForegroundColor Green
            } else {
                Write-Host "Rollback exited with code=$exitCode." -ForegroundColor Red
            }
        }
    }
} catch {
    Write-Host ('Unexpected error: ' + $_.Exception.Message) -ForegroundColor Red
    $exitCode = 1
}

Write-Host ''
Write-Host 'Press Enter to close this window...' -ForegroundColor Gray
[void](Read-Host)
exit $exitCode
