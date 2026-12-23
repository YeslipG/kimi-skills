---
name: yeslip-network-v2rayn-setup
description: 在新 Windows 11 电脑上一键迁移、复现和验收整套 v2rayN 代理与防封网络环境，包括 v2rayN 7.x + sing-box TUN（AutoRoute/StrictRoute/MTU 1380/纯 IPv4）、国内直连与海外 DoH 防 DNS 泄露、合规 Windows 防火墙 Kill Switch（DefaultOutboundAction=Block + 25 条显式 Allow，零显式 Block 防热点 0x79 断网）、Edge/Chrome WebRTC 防泄露注册表策略、手动管理员启动与 Tailscale 共存。触发词："新电脑配置 v2rayN"、"迁移代理环境"、"另一台电脑配置 VPN"、"搭建防封网络环境"、"新机配 v2rayN Kill Switch"、"复现防 IP 泄露环境"。日常单机评估或单点排障仍优先用 yeslip-network-v2rayn-ip-guard。
compatibility: Windows 11；Windows PowerShell 5.1+；v2rayN 7.x；sing-box TUN；Xray
---

# 新电脑 v2rayN 代理与防封网络环境一键部署

把当前验证通过的 **v2rayN TUN（纯 IPv4）+ 合规防火墙 Kill Switch + 浏览器 WebRTC/DNS 防泄露 + Tailscale 共存** 整套网络防封基线，无遗漏、零敏感信息泄露地复现到新 Windows 11 电脑。

完整逐项参数与故障对照表见 `references/setup-guide.md`。

## 安全与红线边界

1. **绝不触碰或泄露敏感凭证**：不读取、不打印、不打包 `guiNDB.db`、节点 IP/UUID/REALITY 密钥、订阅链接、Cookie 或账号密码。节点导入始终由用户离线/手工完成。
2. **严禁显式 Block Kill Switch 与 Watchdog**：禁止添加显式 `Block Any` 防火墙规则（会覆盖系统 `DHCP-Out` 导致手机热点每 30–60 分钟 `0x79` 断网）。必须采用原生 `DefaultOutboundAction=Block` + 显式 `Allow` 白名单（0 条显式 Block）。
3. **默认全网络纯 IPv4**：除非用户明确要求启用 IPv6 兜底，否则固定 `EnableIPv6Address=false`、`Mtu=1380`、`DomainStrategy4Singbox=ipv4_only`、`Strategy4Freedom/Proxy=ForceIPv4`，且防火墙不放行公网 IPv6（`2000::/3`），防止 4G 网卡（`ms_tcpip6=False`）触发 `sing-box` IPv6 自环 CPU 风暴。
4. **默认手动管理员启动**：`GuiItem.AutoRun=false`，不注册开机自启计划任务；通过快捷方式勾选“以管理员身份运行”拉起 TUN。
5. **非提权环境优先交脚本给用户点击**：需要管理员权限修改防火墙或重启 `v2rayN` 时，若当前终端非管理员，优先调用脚本自带 `-Elevate` 或在目标目录生成双击 `.cmd` 并给出清晰步骤，由用户点击确认 UAC。

## 内置资源索引

| 路径 | 用途 |
| :--- | :--- |
| `references/setup-guide.md` | 脱敏版完整迁移与参数对照手册（可独立阅读/发给新电脑） |
| `scripts/Set-v2rayN-IPv4Mode.ps1` | 将 `guiNConfig.json` 对齐为 `IPv4Only`（或 `-Mode DualStack`）并重启 `v2rayN` |
| `scripts/Install-YeslipKillSwitch.ps1` | 安装合规防火墙 Kill Switch（默认 `SplitCN` + 纯 IPv4 + 放行 Tailscale；支持 `-Mode Strict`、`-SyncV2rayN`、`-AllowIPv6`） |
| `scripts/Test-YeslipKillSwitch.ps1` | 校验防火墙 3 配置文件、`0` 显式 Block 规则、25 条白名单、`v2rayN` 参数与实时 `-Live` 连通 |
| `scripts/Remove-YeslipKillSwitch.ps1` | 一键卸载全部 `Yeslip*` 规则并恢复默认防火墙 |
| `scripts/Set-BrowserWebRtcGuard.ps1` | 写入/检测/移除 Edge 与 Chrome 的 `disable_non_proxied_udp` WebRTC 防泄露策略 |
| `assets/cn.ips` | 4,331 条中国大陆 IPv4 CIDR 清单（供 `SplitCN` 模式离线独立使用） |

## 新电脑 6 步标准部署流程

### 第 1 步：确认目录与前置环境（只读）

先检查新电脑上 `v2rayN.exe` 所在目录（默认 `D:\Toolbox\v2rayN-windows-64`，若在其他路径，后续命令均传 `-V2rayNDir '<实际路径>'`），确认内核 `sing-box.exe`、`xray.exe`、`bin\srss\*.srs` 就绪，并确认是否安装 Tailscale。

### 第 2 步：用户手工导入节点并设为管理员手动启动

让用户亲自完成（Agent 不碰节点密钥）：
1. 右键 `v2rayN.exe` 创建桌面快捷方式 → 属性 → 高级 → 勾选 **用管理员身份运行**。
2. 以管理员打开 `v2rayN`，手工导入节点/订阅（基线协议：`VLESS + TCP + REALITY + uTLS(chrome)`，`Mux=关`、`AllowInsecure=关`）。
3. 确认 v2rayN 底部状态栏：`系统代理 = 清除系统代理`，`开启 TUN = 开`；参数设置中关闭开机自启（`AutoRun=false`）。

### 第 3 步：对齐 v2rayN 纯 IPv4 + TUN + DNS 基线

目标值：`EnableTun=true`、`AutoRoute=true`、`StrictRoute=true`、`Stack=gvisor`、`Mtu=1380`、`EnableIPv6Address=false`、`DomainStrategy4Singbox=ipv4_only`、`DirectDNS=119.29.29.29`、`RemoteDNS=https://cloudflare-dns.com/dns-query`、`Strategy4Freedom/Proxy=ForceIPv4`、`SysProxyType=0`。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '<SKILL_DIR>\scripts\Set-v2rayN-IPv4Mode.ps1' -Mode IPv4Only -V2rayNDir '<V2RAYN_DIR>' -Elevate
```

### 第 4 步：写入浏览器 WebRTC 防泄露策略

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '<SKILL_DIR>\scripts\Set-BrowserWebRtcGuard.ps1' -Apply
```

写完后提醒用户**完全关闭并重启 Edge / Chrome**，访问 `edge://policy` 或 `chrome://policy` 确认看到 `disable_non_proxied_udp`。

### 第 5 步：安装合规 Windows 防火墙 Kill Switch（一次性永久生效）

日常办公默认用 `SplitCN`（海外 IPv4 与全部公网 IPv6 在代理断开时自动阻断，国内直连不受影响）；高敏外区账号操作时可切 `-Mode Strict`（配合 v2rayN 全局路由）。

```powershell
# 日常分流（推荐默认，同时同步 v2rayN 纯 IPv4）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '<SKILL_DIR>\scripts\Install-YeslipKillSwitch.ps1' -Mode SplitCN -SyncV2rayN -V2rayNDir '<V2RAYN_DIR>' -CnIpsPath '<SKILL_DIR>\assets\cn.ips' -Elevate

# 严格全局（高敏防封场景按需切换）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '<SKILL_DIR>\scripts\Install-YeslipKillSwitch.ps1' -Mode Strict -SyncV2rayN -V2rayNDir '<V2RAYN_DIR>' -Elevate
```

> 防火墙规则持久化生效，部署一次即可，后续开关电脑或重新启动 `v2rayN` 均无需重复执行。

### 第 6 步：端到端验收（缺一不可）

1. **自动化检测（要求 `FAIL=0, WARN=0`）**：
   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File '<SKILL_DIR>\scripts\Test-YeslipKillSwitch.ps1' -Live -V2rayNDir '<V2RAYN_DIR>'
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File '<SKILL_DIR>\scripts\Set-BrowserWebRtcGuard.ps1' -Check
   ```
2. **真实浏览器实测 3 项**（必须在重启后的 Edge/Chrome 中验证）：
   - `https://browserleaks.com/webrtc` → 必须显示 **`No Leak`**；
   - `https://www.dnsleaktest.com/`（Extended Test）→ 仅见海外解析器（如 Cloudflare），**零**国内运营商 DNS；
   - `https://ipinfo.io` → 出口为节点 IPv4 且无公网 IPv6；同时确认国内办公/飞书/微信正常直连。
3. **如与 Tailscale 共存**：若此前存在旧的 UDP `41641` 代理会话，重启一次 `v2rayN` 即可让国内私有 DERP 与国内对端自动命中 `geoip-cn -> direct`。

## 紧急回退

若任何时候需要恢复 Windows 默认防火墙或撤销 WebRTC 策略：

```powershell
# 卸载 Kill Switch 规则并恢复默认出站策略
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '<SKILL_DIR>\scripts\Remove-YeslipKillSwitch.ps1' -Elevate

# 移除浏览器 WebRTC 策略
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '<SKILL_DIR>\scripts\Set-BrowserWebRtcGuard.ps1' -Remove
```
