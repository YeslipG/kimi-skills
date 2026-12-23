# 配置基线

## 1. 日常使用组合

- v2rayN 以管理员身份运行。
- `EnableTun=true`。
- `AutoRoute=true`，自动把默认路由送入 TUN。
- `StrictRoute=true`，使用更严格的路由规则降低旁路风险。
- `TunModeItem.EnableIPv6Address=true`，让 TUN 承载 IPv6。
- `TunModeItem.Mtu=1500`，避免 9000 导致部分站点 TLS 握手失败。
- 系统代理选择“不设置”，Windows“使用代理服务器”为关。
- 国内域名、国内 IP 和私网按规则 `DIRECT`，其他流量按规则 `proxy`。
- Edge 保留 WebRTC 防泄露策略。

以上六项由 `scripts/Start-v2rayN-TUN.ps1` 在启动时统一落实：关闭系统代理、写 Edge 策略、补 `EnableIPv6Address` 与 `Mtu`，再以管理员启动 v2rayN。

TUN 开时不要再让系统代理指向无监听的 `127.0.0.1:10808`。TUN 关时，应重新启用 v2rayN 系统代理，并确认 `10808` 有有效 mixed 入站。

## 2. Edge WebRTC 策略

策略：`WebRtcIPHandlingUrl`

值：

```json
[{"handling":"disable_non_proxied_udp","url":"*"}]
```

当前用户写入位置：

```text
HKCU\Software\Policies\Microsoft\Edge
```

计算机级写入位置：

```text
HKLM\SOFTWARE\Policies\Microsoft\Edge
```

管理员 PowerShell 示例：

```powershell
$path = 'HKCU:\Software\Policies\Microsoft\Edge'
New-Item -Path $path -Force | Out-Null
New-ItemProperty -Path $path -Name 'WebRtcIPHandlingUrl' -PropertyType String -Force -Value '[{"handling":"disable_non_proxied_udp","url":"*"}]' | Out-Null
```

回退：

```powershell
Remove-ItemProperty -Path $path -Name 'WebRtcIPHandlingUrl' -ErrorAction SilentlyContinue
```

该策略作用于 Edge 内所有网站。国内和国外浏览器实时音视频都可能退回 TCP 或失败，普通视频播放通常不受影响。只对可信办公网站增加例外，不要全局取消防泄露。

## 3. 管理员登录启动任务

任务名：`Yeslip-v2rayN-TUN-Startup`

安装：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '<SKILL_DIR>\scripts\Start-v2rayN-TUN.ps1' -Install
```

脚本默认 v2rayN 路径：

```text
D:\Toolbox\v2rayN-windows-64\v2rayN.exe
```

其他路径在安装时追加：

```powershell
-V2rayNPath 'D:\path\to\v2rayN.exe'
```

启动任务触发后，脚本检查：

- `singbox_tun` 是否为 `Up`。
- `0.0.0.0/0` 是否指向 `172.18.0.2`。
- 生成配置中的 `auto_route` 和 `strict_route` 是否为 `true`。

## 4. 国内网站和隐私边界

- 国内网站看到真实公网 IP 是当前分流的预期结果。
- 国内 DNS 按规则直连时，本地网络仍可能看到解析记录。
- 同页的国内主站、国外 CDN、验证码和统计资源可能使用不同出口。
- 高敏任务应使用独立浏览器配置和全局代理，不要沿用日常分流结论。
- 中国时区和中文语言与美国出口不一致时，仍可能形成身份关联。

## 5. Kill Switch 边界

当前基线不强设 Public 默认出站 Block，以免影响飞书、微信、OA、网银和系统服务。

若用户明确要求严格 Kill Switch：

1. 先备份防火墙并准备回退。
2. 只允许 xray 物理出站和实际 TUN 网卡出站。
3. 只放行必要内网服务。
4. 最后才设置 Public 默认出站 Block。
5. 高敏任务使用全局代理，避免 xray 自身 DIRECT。

回退：

```powershell
Set-NetFirewallProfile -Profile Public -DefaultOutboundAction NotConfigured
```

不要新增“阻止所有程序出站”的显式规则，因为它会覆盖允许规则。

## 6. 卸载启动任务

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '<SKILL_DIR>\scripts\Uninstall-v2rayN-TUN-Startup.ps1'
```

卸载只删除任务，不关闭当前 TUN，也不重新开启系统代理。

## 4. 手动启动与取消自启

当前按用户偏好改为手动启动，不注册登录自启。

启动要点：

- 必须以管理员身份运行，否则 `singbox_tun` 不会出现，表现是"没有报错但流量不走代理"。
- 快捷方式属性 →「高级」→ 勾选「用管理员身份运行」，可免去每次右键。
- 管理员权限拿不到时，退回系统代理模式：TUN 关、系统代理开、确认 `10808` 有 mixed 入站。

取消自启要检查三处，缺一处都会重新出现：

1. 计划任务：`Unregister-ScheduledTask -TaskName 'Yeslip-v2rayN-TUN-Startup'`，需管理员。
2. 启动文件夹：`%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup` 下的 v2rayN 快捷方式，建议移到备份目录而非删除。
3. v2rayN 自身设置：`guiNConfig.json` 的 `GuiItem.AutoRun` 应为 `false`，否则下次启动会重新注册。

恢复自启：`scripts/Start-v2rayN-TUN.ps1 -Install`。
