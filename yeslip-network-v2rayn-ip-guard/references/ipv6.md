# IPv6 兜底与排查

适用场景：服务器 IPv4 在大陆方向被阻，改由 IPv6 维持代理可用。

## 先认清边界

- 这里的 IPv6 通常是 6in4 隧道，跑在**同一条 IPv4** 上（本端 IPv4 → 隧道对端）。
- TCP 端口被封：隧道走 IP 协议 41，一般仍可用，IPv6 能顶上。
- 整条 IP 被封（所有协议丢弃）：隧道一起断，IPv6 无效，只能换 IP 或换机。
- 快速判断：`ping` 通 + TCP 不通 + 隧道可用 → 端口级封锁；`ping` 也不通 → IP 级。

## 服务器侧（搬瓦工 KiwiVM）

1. IPv6 network 页确认 /64 网段、本机地址、网关。
2. 分配后必须 **Shutdown**（状态显示 Stopped）再 **Start**，只按 Reboot 不会激活。
3. 自动配置未生效时手动建隧道：

```bash
ip tunnel add ipv6net mode sit local <本机IPv4> remote <隧道对端> ttl 255
ip link set ipv6net up
ip addr add <分配地址>/64 dev ipv6net
ip route add ::/0 dev ipv6net
ping6 -c 3 <网关IPv6>
```

4. 放行入站：`ip6tables -I INPUT -p tcp --dport 443 -j ACCEPT`。只放行必要端口，不要整机开放。
5. 代理服务只需 HAProxy 增加一行 `bind [::]:443`；后端仍走 `127.0.0.1:8443`，Xray 无需改动。
6. 验证监听：`ss -lnt | grep :443` 应同时出现 `0.0.0.0:443` 与 `[::]:443`。

## Windows 侧

```powershell
Get-NetAdapterBinding -ComponentID ms_tcpip6 | Select-Object Name,Enabled
Get-NetIPAddress -AddressFamily IPv6 | Where-Object { $_.IPAddress -notlike 'fe80*' -and $_.IPAddress -ne '::1' }
Get-NetRoute -AddressFamily IPv6 -DestinationPrefix '::/0'
```

- 活动网卡绑定为 `False` 时需管理员启用：`Enable-NetAdapterBinding -Name '<网卡名>' -ComponentID ms_tcpip6`
- 只有 `fe80::` 且没有 `::/0` → 路由器未下发前缀，去路由器打开 WAN 的 DHCPv6 与 LAN 的 RA / 前缀委派
- 中国大陆常见前缀：联通 `2408:`、电信 `240e:`、移动 `2409:`

## v2rayN 侧

- 节点地址填 IPv6，端口、UUID、REALITY 参数保持不变。
- `TunModeItem.EnableIPv6Address` 必须为 `true`，否则 TUN 不承载 IPv6 流量。
- `TunModeItem.Mtu` 用 `1500`。保持默认 `9000` 时，部分站点 TLS 握手会报 `unexpected eof`。
- 系统代理保持「不设置」，TUN 打开；改配置前先退出 v2rayN，否则退出时会把旧值写回。

## 验证

```bash
ping -6 <服务器IPv6>
curl -s -o /dev/null -w '%{http_code}\n' https://www.google.com/
curl -s https://api.ipify.org
```

出口应显示服务器地址，Google 返回 200 即通。

## 两个已踩过的坑

- **MTU 9000**：TUN 默认 9000，表现为 Google 正常、个别站点握手失败，容易误判成节点问题。先改 1500 再排查。
- **境内未备案拦截**：域名解析到大陆 IP 且未备案时，境内访问返回 `403`，页面正文 `Non-compliance ICP Filing`，响应头 `Server: Beaver`；境外访问正常。这不是客户端或站点故障，换节点、改 DNS 都无效，只能等备案完成。
