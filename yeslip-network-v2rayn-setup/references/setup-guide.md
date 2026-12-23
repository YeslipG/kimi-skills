# v2rayN 代理与防封网络环境迁移配置手册（Windows 11）

> **适用目标**：在另一台 Windows 11 电脑上完整复现当前主机已实测验证的 **v2rayN TUN（纯 IPv4）+ 合规防火墙 Kill Switch + 浏览器 WebRTC 防泄露 + DNS 防泄露 + Tailscale 共存** 网络环境。  
> **脱敏说明**：本文档严格不含任何节点服务器 IP、UUID、REALITY 公私钥、shortId、订阅链接、密码或账号信息；敏感节点请在部署第 2 步单独导入。  
> **基线来源**：当前主机实配快照（`2026-12-23` 核验）。

---

## 一、总体架构与核心设计原则

| 模块 | 当前实配方案 | 核心防泄露 / 稳定性目的 |
| :--- | :--- | :--- |
| **代理客户端** | `v2rayN 7.20.4` + `sing-box 1.13.4`（TUN 前端）+ `Xray 26.3.27`（代理内核） | 由 `sing-box` 通过虚拟网卡 `singbox_tun` 接管系统全流量，绕开“仅部分应用走系统代理”的盲区 |
| **传输协议** | `VLESS + TCP + REALITY + uTLS(chrome)`（`Mux=关`、`AllowInsecure=关`） | 抗探测、伪装主流浏览器 TLS 指纹 |
| **系统代理** | **关闭**（`SysProxyType=0`，Windows `ProxyEnable=0`） | 避免 TUN 与系统代理冲突或指向失效端口引发 `ERR_PROXY_CONNECTION_FAILED` |
| **IP 栈策略** | **全网络默认纯 IPv4**（禁用 TUN IPv6，封锁公网 IPv6） | 防止国内运营商 IPv6 黑洞与 4G 网卡（`ms_tcpip6=False`）触发 `sing-box` IPv6 自环导致 345% CPU 风暴 |
| **分流策略** | 日常分流（`SplitCN`）：国内 IP/域名/私网直连 `DIRECT`，海外流量走 `proxy`；`UDP 443` 拦截 | 兼顾国内办公/银行/微信速度，同时拦截 QUIC 防止绕过规则或暴露指纹 |
| **DNS 防泄露** | 国内 `119.29.29.29`，国外 `DoH (https://cloudflare-dns.com/dns-query)` 经代理转发，全部强制 `ipv4_only` | 实测 `dnsleaktest.com` 仅见 Cloudflare 海外解析节点，零国内 ISP DNS 泄露 |
| **Kill Switch** | Windows 防火墙原生 `DefaultOutboundAction=Block` + 25 条显式 `Allow` 白名单（**零显式 Block 规则**） | 彻底杜绝断连/崩溃回落直连海外；不覆盖系统 `DHCP-Out`，根治手机热点每 30/60 分钟 `0x79` 断网 |
| **WebRTC 防护** | Edge 注册表强制策略 `disable_non_proxied_udp`（全局 `*`） | 实测 `browserleaks.com/webrtc` 为 `No Leak`，阻断浏览器 UDP 旁路暴露真实内网/公网 IP |
| **启动方式** | **手动管理员启动**（不注册开机自启任务） | 避免静默自启失败却误以为已开代理；TUN 模式必须管理员权限才能拉起 `singbox_tun` |

---

## 二、需要从本机拷贝的文件清单（迁移包）

建议把以下两类非密钥目录原样拷到新电脑相同路径（若路径改变，执行脚本时传入 `-V2rayNDir` / `-CnIpsPath` 即可）：

1. **v2rayN 程序与内核目录**（`D:\Toolbox\v2rayN-windows-64\`）
   - 可直接拷贝：`v2rayN.exe`、`bin\sing_box\sing-box.exe`、`bin\xray\xray.exe`、`bin\srss\`（含 `geoip-cn.srs`、`geosite-cn.srs`、`geosite-google.srs`、`geosite-private.srs`）、`guiConfigs\guiNConfig.json`。
   - **敏感文件注意**：`guiConfigs\guiNDB.db` 内含你的节点/订阅密文数据。请仅在**离线 U 盘或端到端加密通道**转移，或在全新 `v2rayN` 中手工导入订阅/节点链接，切勿上传公共网盘。
2. **Kill Switch 与 IPv4 模式自动化脚本目录**（`D:\VPS\scripts\killswitch\` + `D:\VPS\logs\cn.ips`）
   - `Install-YeslipKillSwitch.ps1`（合规 Kill Switch 安装脚本）
   - `Remove-YeslipKillSwitch.ps1`（一键卸载回退脚本）
   - `Test-YeslipKillSwitch.ps1`（静态 + 实时状态检测脚本）
   - `Set-v2rayN-IPv4Mode.ps1`（纯 IPv4 / DualStack 一键切换并重启脚本）
   - `Invoke-YeslipKS.ps1`（双击启动器封装）
   - 5 个双击入口：
     - `1-启用KillSwitch-日常分流.cmd`
     - `2-启用KillSwitch-严格全局.cmd`
     - `3-检测KillSwitch状态.cmd`
     - `4-卸载回退KillSwitch.cmd`
     - `5-切换v2rayN纯IPv4模式并重启.cmd`
   - 国内 IP 段清单：`D:\VPS\logs\cn.ips`（约 4,331 条中国 IPv4 CIDR，供 `SplitCN` 防火墙白名单使用）
3. **可选：检测与管理脚本**（`C:\Users\yesli\.agents\skills\yeslip-network-v2rayn-ip-guard\scripts\`）
   - `Test-v2rayN-IPGuard.ps1`（一键只读评估 + `-Online` 联网检测）
   - `Start-v2rayN-TUN.ps1`（带三项状态弹窗的管理员启动脚本）

---

## 三、v2rayN 核心配置基线（精确参数对照）

以下为当前主机 `D:\Toolbox\v2rayN-windows-64\guiConfigs\guiNConfig.json` 的实配非敏感关键项，新电脑可通过运行 `5-切换v2rayN纯IPv4模式并重启.cmd` 自动对齐大部分参数，也可在 v2rayN 界面逐项核对。

### 3.1 TUN 模式设置（`TunModeItem`）

```json
{
  "EnableTun": true,
  "AutoRoute": true,
  "StrictRoute": true,
  "Stack": "gvisor",
  "Mtu": 1380,
  "EnableIPv6Address": false,
  "IcmpRouting": "rule",
  "EnableLegacyProtect": false
}
```

- **为何 `Mtu = 1380`**：默认 `9000` 易导致部分 HTTPS 站点 TLS 握手卡死；`1380` 兼顾 Wi-Fi、手机热点与 4G/5G 移动网络，避免分片丢包。
- **为何 `EnableIPv6Address = false`**：强制纯 IPv4，避免在仅支持 IPv4 的移动网卡（`ms_tcpip6=False`）下 `sing-box` 将 IPv6 流量回环进自身导致高 CPU 与 UDP 句柄泄露。
- **TUN 虚拟地址段**：`singbox_tun` 自动分配 `172.18.0.1/30`，默认路由 `0.0.0.0/0 -> 172.18.0.2`（Metric 0）。

### 3.2 系统代理与本地入站（`SystemProxyItem` / `Inbound`）

| 参数 | 推荐值 | 说明 |
| :--- | :--- | :--- |
| `SystemProxyItem.SysProxyType` | `0`（清除系统代理 / 不设置） | TUN 开启时必须关闭系统代理，Windows 注册表 `ProxyEnable = 0` |
| `Inbound` | `socks: 10808`（`UdpEnabled=true`, `SniffingEnabled=true`） | 仅作本地备用入站；内部转发端口 `51407/51408/10814` 勿手动填入系统代理 |
| `GuiItem.AutoRun` | `false` | 手动管理员启动，避免与系统计划任务重复拉起 |

> **模式互斥铁律**：
> - **日常模式**：TUN 开 + 系统代理关（覆盖全机进程，包括终端/Python/Node/Electron 应用）。
> - **临时无管理员兜底模式**：TUN 关 + 系统代理开（仅覆盖遵守系统代理的浏览器/应用）。
> - **严禁两者同关**（变成裸奔直连）或 **TUN 开着却残留无效系统代理端口**。

### 3.3 路由与 DNS 防泄露设置（`RoutingBasicItem` / `SimpleDNSItem`）

```json
{
  "RoutingBasicItem": {
    "DomainStrategy": "AsIs",
    "DomainStrategy4Singbox": "ipv4_only"
  },
  "SimpleDNSItem": {
    "UseSystemHosts": false,
    "DirectDNS": "119.29.29.29",
    "RemoteDNS": "https://cloudflare-dns.com/dns-query",
    "BootstrapDNS": "119.29.29.29",
    "Strategy4Freedom": "ForceIPv4",
    "Strategy4Proxy": "ForceIPv4",
    "FakeIP": false
  },
  "CoreBasicItem": {
    "MuxEnabled": false,
    "DefAllowInsecure": false,
    "EnableFragment": false
  }
}
```

`v2rayN` 据此自动生成的 `sing-box` 配置（`binConfigs\configPre.json`）关键路由链路如下：
1. **DNS 劫持与分流**：
   - `hosts_dns` 预置解析 `cloudflare-dns.com` 等 DoH 域名，防止鸡生蛋死锁；
   - `query_type: [64, 65]`（SVCB / HTTPS 记录）直接返回 `NOERROR`，避免浏览器绕过代理做 ECH/QUIC 解析；
   - `geosite-google` → `remote_dns`（经 `proxy` 走 Cloudflare DoH，`ipv4_only`）；
   - `geosite-private` / 国内 DNS 域名 / `geosite-cn` → `direct_dns`（`119.29.29.29`，`ipv4_only`）；
   - 其余未命中域名（`final`）→ `remote_dns`（`ipv4_only`）。
2. **流量路由优先级**：
   - 代理自身进程（`xray.exe`、`sing-box.exe` 等）→ `direct`（防回环）；
   - 协议嗅探（`sniff`）+ `dns` 劫持；
   - **`UDP 443` → `reject`**（强制浏览器回退 TCP/TLS，消除 QUIC 泄露与断流）；
   - `geosite-google` → `proxy`；
   - `ip_is_private`、`geosite-private`、国内公共 DNS IP、`geoip-cn`、`geosite-cn` → `direct`；
   - 其余全部（`final`）→ `proxy`（转发给本地 `xray.exe`）。

### 3.4 节点协议配置模板（脱敏）

新电脑导入节点时，核对非敏感参数与以下一致：

| 字段 | 配置值 | 说明 |
| :--- | :--- | :--- |
| 协议 | `VLESS` | Xray 核心 |
| 地址 / 端口 | `<你的VPS公网IP或域名>` / `<端口>` | 敏感项，手动导入 |
| 用户 ID (UUID) | `<你的UUID>` | 敏感项，手动导入 |
| 流控 (flow) | `<按服务端配置，通常 xtls-rprx-vision>` | 与服务端保持一致 |
| 底层传输 (network) | `tcp` | — |
| 传输层安全 (security) | `reality` | — |
| 指纹 (fingerprint) | `chrome` | 模拟 Chrome TLS 指纹 |
| SNI / PublicKey / ShortId | `<按你的服务端 REALITY 参数填写>` | 敏感项，手动导入 |

---

## 四、合规 Windows 防火墙 Kill Switch 配置

### 4.1 架构红线（为什么必须用原生 `DefaultOutboundAction=Block`）

- **严禁做法**：不要创建显式 `Block Any` 出站规则（或配合 Watchdog 定时脚本）。在 Windows 防火墙优先级中，**显式 Block 规则高于所有 Allow 规则**，会直接把 Windows 内置 `DHCP-Out` 一并拦截，导致连接手机热点时每 30–60 分钟续租失败报 `0x79` 断网。
- **正确做法（本机现行方案）**：
  1. 将 `Domain / Private / Public` 三个防火墙配置文件的默认出站策略设为 **`DefaultOutboundAction = Block`**；
  2. **不创建任何显式 Block 规则**（0 条）；
  3. 仅添加 **25 条显式 `Allow` 白名单规则**（组名 `Yeslip-KillSwitch`）：
     - **代理内核（限定纯 IPv4）**：`sing-box.exe`、`xray.exe`
     - **TUN 虚拟网卡与网段（限定纯 IPv4）**：`singbox_tun` 网卡、`172.18.0.0/30`（**故意不放行 TUN IPv6 与公网 IPv6 `2000::/3`**，由默认策略直接阻断公网 IPv6 泄露）
     - **系统联网必需项**：`DHCP v4/v6`、`LAN v4/v6`（仅私有/链路本地，无公网泄露）、`Loopback v4`、`Broadcast v4`、`Multicast v4`、`ICMPv6 Core`
     - **Tailscale 共存**：`tailscaled.exe`、`Tailscale` 网卡、`100.64.0.0/10`
     - **国内分流白名单（仅 `SplitCN` 模式）**：`CN DNS v4` + 9 条分块规则 `Yeslip KS Allow CN 01..09`（加载自 `D:\VPS\logs\cn.ips`）

### 4.2 两种 Kill Switch 模式选择

| 模式 | 双击脚本 | 断连时行为 | 适用场景 |
| :--- | :--- | :--- | :--- |
| **日常分流（推荐默认）** | `1-启用KillSwitch-日常分流.cmd` | `v2rayN` 退出后，**所有海外 IPv4 和全部公网 IPv6 自动阻断**，国内办公/微信/飞书仍通 | 日常办公 + 绝大多数海外访问 |
| **严格全局（高敏防封）** | `2-启用KillSwitch-严格全局.cmd` | `v2rayN` 退出后，**国内外全部公网流量立刻断网**（仅留局域网/DHCP/Tailscale） | 高敏外区账号注册、登录、风控敏感操作（需同时将 v2rayN 切为全局路由） |

> **持久化提示**：Kill Switch 写入的是 Windows Defender 防火墙永久规则，**配置一次即可长期生效**，重启电脑或每次重新打开 `v2rayN` 都**无需再次点击**。

### 4.3 命令行安装与一键回退（新电脑路径不同时使用）

```powershell
# 1. 安装日常分流 Kill Switch（并自动同步 v2rayN 纯 IPv4 参数）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File 'D:\VPS\scripts\killswitch\Install-YeslipKillSwitch.ps1' -Mode SplitCN -SyncV2rayN -Elevate

# 2. 若新电脑 v2rayN 路径不同，显式指定路径：
powershell.exe -NoProfile -ExecutionPolicy Bypass -File 'D:\VPS\scripts\killswitch\Install-YeslipKillSwitch.ps1' -Mode SplitCN -SyncV2rayN -V2rayNDir 'C:\Tools\v2rayN' -CnIpsPath 'D:\VPS\logs\cn.ips' -Elevate

# 3. 紧急回退（管理员 PowerShell 一行恢复默认防火墙）：
Get-NetFirewallRule -DisplayName 'Yeslip*' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
Set-NetFirewallProfile -Profile Domain,Private,Public -DefaultOutboundAction NotConfigured
```

---

## 五、浏览器 WebRTC 防泄露与防封边界

### 5.1 Edge / Chrome WebRTC 防泄露注册表策略

以 PowerShell 运行以下命令（`HKCU` 无需管理员即可生效；如希望本机所有用户强制生效，把 `HKCU:` 改为 `HKLM:` 并用管理员运行）：

```powershell
# Microsoft Edge（本机现行配置）
$edgePath = 'HKCU:\Software\Policies\Microsoft\Edge'
New-Item -Path $edgePath -Force | Out-Null
New-ItemProperty -Path $edgePath -Name 'WebRtcIPHandlingUrl' -PropertyType String -Force -Value '[{"handling":"disable_non_proxied_udp","url":"*"}]' | Out-Null

# Google Chrome（如新电脑也用 Chrome，同步写入）
$chromePath = 'HKCU:\Software\Policies\Google\Chrome'
New-Item -Path $chromePath -Force | Out-Null
New-ItemProperty -Path $chromePath -Name 'WebRtcIPHandlingPolicy' -PropertyType String -Force -Value 'disable_non_proxied_udp' | Out-Null
```

- **生效方式**：写完后**完全关闭并重启浏览器**，在地址栏输入 `edge://policy`（或 `chrome://policy`）点击“重新加载策略”，确认看到 `disable_non_proxied_udp`。
- **回退命令**：`Remove-ItemProperty -Path 'HKCU:\Software\Policies\Microsoft\Edge' -Name 'WebRtcIPHandlingUrl' -ErrorAction SilentlyContinue`
- **边界提醒**：该策略会禁用浏览器非代理 UDP，极少数国内网页版实时音视频会议若受影响，仅针对该可信站点配置例外，切勿全局删除。

### 5.2 防封与账号风控边界（光靠代理不够的地方）

1. **分流直连边界**：日常 `SplitCN` 模式下，国内网站看到真实国内 IP 属于预期设计；同一网页若同时加载国内资源和海外统计/验证码脚本，会出现双出口混流。
2. **高敏账号隔离建议**：操作风控严格的海外账号（如 AI 订阅、支付、外区社媒/开发者账号）时：
   - 使用**独立的浏览器 Profile**（不登录国内账号、不混用 Cookie）；
   - 临时将 v2rayN 切为 **全局代理（Global）** 并可配合 `2-启用KillSwitch-严格全局.cmd`；
   - 保持节点地区长期固定，避免短时间跨国频繁切节点；
   - 留意系统时区/浏览器语言与出口 IP 地区的合理一致性（高度风控场景可用独立防关联容器或固定单地区出口）。

---

## 六、与 Tailscale（及私有国内 DERP）共存说明

若新电脑同样安装 **Tailscale** 并接入你的 tailnet：
1. **防火墙已原生放行**：Kill Switch 已内置 `tailscaled.exe`、`Tailscale` 网卡与 `100.64.0.0/10` 规则，不会阻断 Tailscale 组网。
2. **国内直连防绕行**：
   - 当 Tailscale ACL 已启用国内私有 DERP（`OmitDefaultRegions=true`）时，`sing-box` 的 `geoip-cn` 规则会自动让私有 DERP 与国内对端 IP 走 `direct`，即使开着 `v2rayN` 也能跑出国内低延迟直连（实测 `~29–60ms`）。
   - **排障提示**：如果在修改 Tailscale ACL 之前就一直开着 `v2rayN`，`sing-box` 对 UDP `41641` 可能残留旧的 `proxy` NAT 会话。只需**重启一次 v2rayN**（或调用 Clash API `127.0.0.1:10814/connections` 删除旧 `41641` 会话），即可立即切回国内直连。

---

## 七、新电脑从零部署 SOP（6 步完成）

1. **准备目录与程序**
   - 将 `v2rayN` 放到 `D:\Toolbox\v2rayN-windows-64\`，将 Kill Switch 脚本放到 `D:\VPS\scripts\killswitch\`，`cn.ips` 放到 `D:\VPS\logs\cn.ips`。
   - 右键 `v2rayN.exe` 创建桌面快捷方式 → 右键快捷方式「属性」→「快捷方式」→「高级」→ 勾选 **「用管理员身份运行」**。
2. **导入节点（离线/安全方式）**
   - 以管理员打开 `v2rayN`，导入你的订阅或节点并选中目标节点；先在 v2rayN 中确认 `系统代理 = 清除系统代理`，`开启 TUN = 开`。
   - 确认 v2rayN「设置 → 参数设置 → v2rayN 设置」中 **关闭开机自动启动**（`AutoRun = false`）。
3. **锁定纯 IPv4 + 最佳 MTU 参数**
   - 双击 `D:\VPS\scripts\killswitch\5-切换v2rayN纯IPv4模式并重启.cmd`（按 UAC 提示点“是”），脚本会自动校准 `EnableIPv6Address=false`、`Mtu=1380`、`ipv4_only`、`ForceIPv4` 并重启 `v2rayN`。
4. **写入浏览器 WebRTC 防泄露策略**
   - 运行本文 **5.1 节** 的 PowerShell 命令，并重启 Edge / Chrome，打开 `edge://policy` 确认策略已加载。
5. **安装合规 Kill Switch（一次性操作）**
   - 双击 `D:\VPS\scripts\killswitch\1-启用KillSwitch-日常分流.cmd`（按 UAC 提示点“是”）。
   - 安装完成后无需每次开关机再点。
6. **端到端实测验收（见第八节）**
   - 确认自动化检测零报错，并用真实浏览器实测 WebRTC 与 DNS 零泄露。

---

## 八、验收清单与故障速查

### 8.1 自动化脚本检测（要求 `FAIL = 0, WARN = 0`）

```powershell
# 1. 检测 Kill Switch 与纯 IPv4 对齐状态（双击 3-检测KillSwitch状态.cmd 等效）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File 'D:\VPS\scripts\killswitch\Test-YeslipKillSwitch.ps1' -Live

# 2. 检测 v2rayN IPGuard 静态 + 在线连通性
powershell.exe -NoProfile -ExecutionPolicy Bypass -File 'C:\Users\yesli\.agents\skills\yeslip-network-v2rayn-ip-guard\scripts\Test-v2rayN-IPGuard.ps1' -Online
```

### 8.2 真实浏览器必测 3 项（在重启后的 Edge / Chrome 中打开）

| 测试项 | 测试网址 | 合格标准 |
| :--- | :--- | :--- |
| **海外出口 IP** | `https://ipinfo.io` 或 `https://api.ip.sb/ip` | 显示你的海外代理节点 IPv4；无中国运营商 IPv6 出口 |
| **WebRTC 泄露** | `https://browserleaks.com/webrtc` | 页面显示 **`No Leak`**，无本机局域网 IP、无真实公网 IP |
| **DNS 泄露** | `https://www.dnsleaktest.com/`（点 **Extended Test**） | 仅出现海外解析器（如 Cloudflare 节点），**零**中国电信/联通/移动 DNS |
| **国内分流确认** | `https://ip.cn` 或打开飞书/微信/国内网银 | 国内业务正常快速直连 |

### 8.3 常见故障速查

| 现象 | 常见原因 | 解决方法 |
| :--- | :--- | :--- |
| `v2rayN` 开了但海外打不开，也无报错 | 未以管理员身份运行，`singbox_tun` 网卡未创建 | 彻底退出 `v2rayN`，右键「以管理员身份运行」；检查 `Get-NetAdapter singbox_tun` |
| 浏览器报 `ERR_PROXY_CONNECTION_FAILED` | Windows 系统代理残留无效地址（如 `127.0.0.1:10808`） | 在 Windows「设置 → 网络和 Internet → 代理」关闭手动代理，确认 `ProxyEnable=0` |
| 手机热点每隔 30/60 分钟掉线 | 误装了带显式 `Block Any` 的旧版 Kill Switch 规则或 Watchdog | 确认防火墙中 **0 条显式 Block 规则**，重跑 `1-启用KillSwitch-日常分流.cmd` |
| 切到内置 4G 网卡后 `sing-box` CPU 飙升 | 误开启了 `EnableIPv6Address=true` 导致 IPv6 自环 | 重跑 `5-切换v2rayN纯IPv4模式并重启.cmd` 恢复纯 IPv4 |
| 未来某天节点 IPv4 被阻、需临时启用 IPv6 兜底 | 当前已锁定纯 IPv4 | 管理员运行 `Install-YeslipKillSwitch.ps1 -Mode SplitCN -AllowIPv6 -SyncV2rayN -Elevate` 即可一键切回 `DualStack` |
