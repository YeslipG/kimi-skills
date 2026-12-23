# 检测与验收

## 1. 只读静态检查

```powershell
Get-NetAdapter -Name singbox_tun
Get-NetIPAddress -InterfaceAlias singbox_tun -AddressFamily IPv4
Get-NetRoute -InterfaceAlias singbox_tun -DestinationPrefix '0.0.0.0/0'
(Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -Name ProxyEnable).ProxyEnable
```

当前合格值：

- 网卡 `Status=Up`。
- IPv4 为 `172.18.0.1`。
- 默认路由下一跳为 `172.18.0.2`。
- TUN 模式下 `ProxyEnable=0`。

同时检查 `binConfigs/configPre.json` 中 TUN 入站的 `auto_route=true` 和 `strict_route=true`。

## 2. 一键检测脚本

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '<SKILL_DIR>\scripts\Test-v2rayN-IPGuard.ps1'
```

加 `-Online` 后，还会检查国外 IPv4、国内直连结果、YouTube/X/Gemini 和请求头：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '<SKILL_DIR>\scripts\Test-v2rayN-IPGuard.ps1' -Online
```

## 3. 浏览器基线

### IPv4 与 IPv6

打开支持双栈的 IP 查询页或 BrowserLeaks。国外出口应为代理 IP，不应出现真实宽带 IPv4/IPv6。

### DNS

1. 打开 `https://www.dnsleaktest.com/`。
2. 运行 Standard test。
3. 检查是否仅出现预期加密 DNS 或代理地区节点。

当前国外检测的预期示例为 Cloudflare 洛杉矶节点。该结果不覆盖国内 DIRECT 域名解析。

### WebRTC

1. 在实际 Microsoft Edge 打开 `https://browserleaks.com/webrtc`。
2. 检查 Remote IPv4、Local IP、Public IP 和检测结果。

合格结果：

- Remote IPv4 为代理出口。
- `WebRTC Leak Test = No Leak`。
- Local/Public IP 为空，或与代理出口一致。

不要只依据页面上的 `No Leak`。如果 Remote IP 本身就是真实地址，那仍是全直连。

### 请求头

```powershell
curl.exe -sS --max-time 20 https://httpbin.org/headers
```

不应出现携带真实源信息的 `X-Forwarded-For`、`Via`、`Client-IP`。

## 4. 国外站点连通性

```powershell
curl.exe -o NUL -sS -w "%{http_code}`n" https://www.youtube.com
curl.exe -o NUL -sS -w "%{http_code}`n" https://x.com
curl.exe -o NUL -sS -w "%{http_code}`n" https://gemini.google.com
```

返回 `200` 或正常跳转码表示基础连通。`--ssl-no-revoke` 只能用于诊断，不能作为长期设置。

## 5. 授权后才能执行的压测

只有用户明确要求破坏性验收时才执行：

- 强停 xray，确认公网是否严格失败。
- 关闭 TUN，检查是否回落直连。
- 休眠唤醒和蜂窝/WLAN 切换。
- 热点设备、虚拟机或容器出口检查。

每项都要记录是否出现真实 IP、是否自动恢复直连，以及是否命中预期内网例外。
