# 故障排查

## ERR_PROXY_CONNECTION_FAILED

先检查：

```powershell
Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -Name ProxyEnable,ProxyServer
Get-NetTCPConnection -State Listen | Where-Object LocalPort -eq 10808
```

如果系统代理仍为 `127.0.0.1:10808`，但该端口无监听，TUN 模式下应关闭系统代理并重启应用。不要改到 `51407/51408/10814`。

## TUN 已开但只有部分软件能上网

分别测试：

```powershell
curl.exe -o NUL -sS -w "%{http_code}`n" https://www.youtube.com
curl.exe --proxy 127.0.0.1:10808 -o NUL -sS -w "%{http_code}`n" https://www.youtube.com
```

TUN 成功而本地代理失败，说明基础网络正常，故障在应用代理入口。部分软件能用不代表其出口一定是代理 IP。

## X 或 Google 提示证书吊销检查失败

`CRYPT_E_REVOCATION_OFFLINE` 不等于站点被节点屏蔽。先修复系统代理，再检查 OCSP/CRL 经 TUN 的路径。不要用全局关闭吊销检查作为修复。

## singbox_tun 不存在

1. 确认 v2rayN 标题栏显示“以管理员身份运行”。
2. 确认 `EnableTun=true`。
3. 运行 `scripts/Start-v2rayN-TUN.ps1` 查看三项状态。
4. 检查启动日志和生成配置。

弹窗失败只负责提示，不会阻断后续直连。

## Auto Route 或 Strict Route 显示失败

- Auto Route 同时检查生成配置和 `0.0.0.0/0` 默认路由。
- Strict Route 检查生成配置中的 `strict_route=true`。
- 配置刚被运行中的 v2rayN 重写时，以最新 `configPre.json` 和实际路由为准。

## 国内网站真实 IP 或加载异常

国内 DIRECT 是预期行为。若出现同页混流，检查主站、CDN、验证码和统计资源分别命中 DIRECT 还是 proxy。高敏任务使用独立浏览器配置和全局代理。

## 系统代理配置漂移

Windows `ProxyEnable=0` 不代表 v2rayN 内部的 `SysProxyType` 永远一致。运行中的客户端可能把旧值写回配置。手动重启客户端后，重新检查 Windows 和 GUI 配置。

## 速度慢、部分网站打不开或大文件异常

当前 MTU 为 `9000`，物理网络通常为 `1500`。先改为 `1500` 对比，不要先换节点。当前 UDP/443 被拒绝时，QUIC 会回退 TCP，也可能影响速度。

## 音视频受影响

Edge 策略按 URL 生效，不按国家生效。国内和国外浏览器实时通话都可能受影响。普通视频播放通常不受影响，桌面客户端也不直接受 Edge 策略控制。只对可信办公网站添加例外。

## 不开 v2rayN

国内网站通常恢复普通直连。若也打不开，检查残留 `singbox_tun`、旧系统代理和防火墙 Block。国外网站可能不可达或暴露真实 IP。

## IPv6 已启用但代理仍不通

按顺序判断，不要先换节点：

1. `Get-NetIPAddress -AddressFamily IPv6` 是否出现 `240e:` / `2408:` / `2409:` 等公网前缀；只有 `fe80::` 说明路由器没下发。
2. `Get-NetRoute -DestinationPrefix '::/0'` 是否有默认路由。
3. 活动网卡 `ms_tcpip6` 绑定是否为 `True`；为 `False` 需管理员启用。
4. `ping -6 <服务器IPv6>` 与 `Test-NetConnection -Port 443` 是否通。
5. TUN 的 `EnableIPv6Address` 是否为 `true`，`Mtu` 是否为 `1500`。

## 境内访问自家站点返回 403

响应头 `Server: Beaver`、正文 `Non-compliance ICP Filing`，境外访问正常，属于未备案域名的境内拦截。不是客户端问题，换节点、改 DNS 均无效，处理方式是完成 ICP 备案。

## 手动启动后 singbox_tun 不出现

权限不足。TUN 需要管理员，普通权限启动时 v2rayN 不会报错，但虚拟网卡不会创建，流量直接走物理网卡。改用「以管理员身份运行」，或给快捷方式勾选「用管理员身份运行」。若确实无法提权，切到系统代理模式并确认 `10808` 有 mixed 入站。
