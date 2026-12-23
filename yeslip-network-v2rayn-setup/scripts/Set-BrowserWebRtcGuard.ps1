#Requires -Version 5.1
<#
.SYNOPSIS
    Apply, check, or remove WebRTC IP-leak protection policies for Microsoft Edge and Google Chrome.
.DESCRIPTION
    Configures non-proxied UDP blocking (disable_non_proxied_udp) so WebRTC cannot leak local LAN
    or real public IPs outside v2rayN sing-box TUN:
      - Edge:   WebRtcIPHandlingUrl    = [{"handling":"disable_non_proxied_udp","url":"*"}]
      - Chrome: WebRtcIPHandlingPolicy = disable_non_proxied_udp
.PARAMETER Apply
    Write policies to registry.
.PARAMETER Check
    Read and verify current registry policies (default if no action switch is supplied).
.PARAMETER Remove
    Remove the WebRTC policies written by this script.
.PARAMETER Scope
    CurrentUser (HKCU, default, no elevation required) or LocalMachine (HKLM, requires Administrator).
.PARAMETER IncludeChrome
    Also manage Google Chrome policy (enabled by default).
#>
[CmdletBinding()]
param(
    [switch]$Apply,
    [switch]$Check,
    [switch]$Remove,
    [ValidateSet('CurrentUser', 'LocalMachine')]
    [string]$Scope = 'CurrentUser',
    [bool]$IncludeChrome = $true
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new()

$root = if ($Scope -eq 'LocalMachine') { 'HKLM:' } else { 'HKCU:' }
$edgePath = Join-Path $root 'SOFTWARE\Policies\Microsoft\Edge'
$chromePath = Join-Path $root 'SOFTWARE\Policies\Google\Chrome'
$edgeExpected = '[{"handling":"disable_non_proxied_udp","url":"*"}]'
$chromeExpected = 'disable_non_proxied_udp'

if (-not $Apply -and -not $Check -and -not $Remove) {
    $Check = $true
}

if ($Scope -eq 'LocalMachine' -and ($Apply -or $Remove)) {
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdmin) {
        throw 'LocalMachine scope requires an elevated (Administrator) PowerShell session.'
    }
}

if ($Apply) {
    New-Item -Path $edgePath -Force | Out-Null
    New-ItemProperty -Path $edgePath -Name 'WebRtcIPHandlingUrl' -PropertyType String -Force -Value $edgeExpected | Out-Null
    Write-Output "[OK] Applied Edge WebRTC policy -> $edgePath"

    if ($IncludeChrome) {
        New-Item -Path $chromePath -Force | Out-Null
        New-ItemProperty -Path $chromePath -Name 'WebRtcIPHandlingPolicy' -PropertyType String -Force -Value $chromeExpected | Out-Null
        Write-Output "[OK] Applied Chrome WebRTC policy -> $chromePath"
    }
    Write-Output 'Restart Edge / Chrome completely and verify via edge://policy or chrome://policy.'
}

if ($Remove) {
    if (Test-Path $edgePath) {
        Remove-ItemProperty -Path $edgePath -Name 'WebRtcIPHandlingUrl' -ErrorAction SilentlyContinue
        Write-Output "[OK] Removed Edge WebRtcIPHandlingUrl from $edgePath"
    }
    if ($IncludeChrome -and (Test-Path $chromePath)) {
        Remove-ItemProperty -Path $chromePath -Name 'WebRtcIPHandlingPolicy' -ErrorAction SilentlyContinue
        Write-Output "[OK] Removed Chrome WebRtcIPHandlingPolicy from $chromePath"
    }
}

if ($Check -or $Apply) {
    $edgeVal = $null
    if (Test-Path $edgePath) {
        $edgeVal = (Get-ItemProperty -Path $edgePath -Name 'WebRtcIPHandlingUrl' -ErrorAction SilentlyContinue).WebRtcIPHandlingUrl
    }
    $edgeOk = ($edgeVal -eq $edgeExpected)
    Write-Output ("Edge   [{0}] WebRtcIPHandlingUrl = {1}" -f ($(if ($edgeOk) { 'PASS' } else { 'FAIL' }), $(if ($edgeVal) { $edgeVal } else { '<unset>' })))

    if ($IncludeChrome) {
        $chromeVal = $null
        if (Test-Path $chromePath) {
            $chromeVal = (Get-ItemProperty -Path $chromePath -Name 'WebRtcIPHandlingPolicy' -ErrorAction SilentlyContinue).WebRtcIPHandlingPolicy
        }
        $chromeOk = ($chromeVal -eq $chromeExpected)
        Write-Output ("Chrome [{0}] WebRtcIPHandlingPolicy = {1}" -f ($(if ($chromeOk) { 'PASS' } else { 'WARN' }), $(if ($chromeVal) { $chromeVal } else { '<unset>' })))
    }
}
