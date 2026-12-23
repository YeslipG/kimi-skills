[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$TaskName = 'Yeslip-v2rayN-TUN-Startup'

$task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if (-not $task) {
    Write-Output "任务不存在：$TaskName"
    exit 0
}

Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
Write-Output "已删除登录启动任务：$TaskName"
Write-Output '当前 TUN 和系统代理状态未改变。'
