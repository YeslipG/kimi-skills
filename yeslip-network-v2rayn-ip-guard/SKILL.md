---
name: yeslip-network-v2rayn-ip-guard
description: 配置和评估 Windows v2rayN 的 TUN 防 IP 泄露环境，覆盖 singbox_tun、Auto Route、Strict Route、系统代理冲突、国内直连国外代理、WebRTC 策略、管理员开机自启、三项状态弹窗，以及 IPv4/IPv6、DNS、请求头、出口连通性和 Kill Switch 风险检查。凡用户提到 v2rayN、TUN、singbox_tun、系统代理、IP 暴露、WebRTC 泄露、YouTube/X/Gemini 无法访问或开机自动代理，都应优先使用本技能。
compatibility: Windows 11；Windows PowerShell 5.1+；v2rayN 7.x；sing-box TUN；xray
---

# v2rayN 防 IP 泄露设置与检测

## 目标

默认采用“v2rayN 管理员常驻 + TUN + Auto Route + Strict Route + 系统代理关闭 + 国内直连/国外代理”的无感模式。保留办公兼容性，同时明确国内直连、异常回落和身份关联的边界。

## 安全边界

- 先重读磁盘上的 `guiNConfig.json`、`configPre.json`、注册表和网卡状态，再作判断。
- 评估任务默认只读。只有用户明确要求配置时，才修改系统代理、注册表、客户端配置或启动任务。
- 不强停 xray、不断开 TUN、不切换网络、不执行休眠测试，除非用户明确要求破坏性验收。
- 不读取或打包节点密钥、订阅链接、Cookie、账号信息。
- 不把 `51407/51408/10814` 当作普通系统代理端口。它们在当前架构中用于内部转发或控制 API。
- 不把 TUN 或启动弹窗等同于 Kill Switch。没有断连实测时，只能标记为“未验证”。

## 两种模式

| 模式 | 正确组合 | 边界 |
|---|---|---|
| 日常默认 | TUN 开；系统代理关；Auto Route 开；Strict Route 开 | 国内 DIRECT，国外 proxy |
| 临时不用 TUN | TUN 关；v2rayN 系统代理开 | 仅接管遵守系统代理的应用 |

避免“两个都关”，否则就是普通直连。不要让当前 TUN 配置继续指向无监听的 `127.0.0.1:10808`。

## 启动方式

当前按用户偏好改为**手动启动**，不注册开机自启。

- TUN 需要管理员权限。直接双击启动时 `singbox_tun` 起不来，表现为“没有报错但流量不走代理”。
- 正确做法：右键 v2rayN.exe →「以管理员身份运行」；或在快捷方式属性的「高级」里勾选「用管理员身份运行」。
- 非管理员环境只能用系统代理模式（TUN 关、系统代理开），此时覆盖范围仅限遵守系统代理的应用。
- 自启需要恢复时，重新运行 `scripts/Start-v2rayN-TUN.ps1 -Install`；取消自启运行 `scripts/Uninstall-v2rayN-TUN-Startup.ps1`，并检查启动文件夹里的 v2rayN 快捷方式。

## IPv6 兜底

IPv4 在大陆方向被阻时，可以先切 IPv6 而不必立刻换 IP。前提与边界见 `references/ipv6.md`。

- 服务器侧：KiwiVM 分配 /64 后必须 Shutdown→Start 才激活；自动配置失败时手动建 6in4 隧道；HAProxy 加 `bind [::]:443`。
- Windows 侧：活动网卡需启用 `ms_tcpip6`，并拿到 `240e:` / `2408:` / `2409:` 前缀与 `::/0` 路由。
- 客户端侧：节点地址填 IPv6，`TunModeItem.EnableIPv6Address=true`，`Mtu=1500`。
- 边界：隧道跑在同一条 IPv4 上。端口级封锁可绕过，IP 级封锁时 IPv6 一并失效。

## 工作流

### 1. 只读评估

1. 运行 `scripts/Test-v2rayN-IPGuard.ps1`。
2. 检查系统代理、TUN 网卡、默认路由、生成配置、WebRTC 策略和防火墙状态。
3. 用户允许联网检测时，加 `-Online`。
4. 按 `references/verification.md` 补做实际 Edge 的 DNS 与 WebRTC 检测。
5. 分开报告国外代理、国内 DIRECT、异常回落和身份关联风险。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '<SKILL_DIR>\scripts\Test-v2rayN-IPGuard.ps1' -Online
```

### 2. 应用日常配置

1. 阅读 `references/configuration.md`。
2. 确认 v2rayN 路径和当前配置。
3. 写入 Edge 的 `disable_non_proxied_udp` 策略。
4. 按用户偏好决定是否注册自启：需要自启才加 `-Install`；默认手动启动则跳过。
5. 运行一次启动脚本，确认三项弹窗均为“开启”。

```powershell
# 需要开机自启时
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '<SKILL_DIR>\scripts\Start-v2rayN-TUN.ps1' -Install
# 仅本次手动启动（不注册任务）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File '<SKILL_DIR>\scripts\Start-v2rayN-TUN.ps1'
```

启动脚本会：

- 关闭 Windows 系统代理。
- 确认 `EnableTun=true`、`AutoRoute=true`、`StrictRoute=true`。
- 以管理员权限启动 v2rayN。
- 检查 `singbox_tun`、默认路由和生成配置。
- 全部正常时显示三项“开启”；任一不符即显示“开启失败”。
- 注册 `Yeslip-v2rayN-TUN-Startup` 最高权限登录任务。

### 3. 故障排查

按 `references/troubleshooting.md` 先匹配证据再处理，不直接换节点或关闭安全功能。

- `ERR_PROXY_CONNECTION_FAILED`：先查失效系统代理端口。
- TUN 已开但国外网站失败：先比较 TUN 连通与系统代理连通。
- X/Google 吊销检查失败：先区分基础连通和 OCSP/CRL 路径，不全局关闭吊销检查。
- 国内网站异常：先确认是否命中 DIRECT，再检查混合加载和规则误判。
- 网页慢或部分站点异常：对比 MTU `9000` 与 `1500`。

## 输出要求

- 说明当前实际状态，不沿用旧结论。
- 证据分为已实测、静态推断和未验证。
- 国内 DIRECT 暴露真实 IP 必须明确标注为设计行为。
- 高风险项目包括无 Kill Switch、代理配置漂移、同页混流、时区语言不一致和启动失败后的直连。
- 修改配置后，至少验证系统代理、TUN、默认路由、国外出口和 Edge WebRTC。

## 文件索引

- `references/configuration.md`：完整设置、WebRTC 策略、启动项与回退。
- `references/ipv6.md`：IPv6 兜底配置（6in4 隧道、Windows 绑定、TUN 的 IPv6 与 MTU、封锁形态判断）。
- `references/verification.md`：静态、联网、浏览器与授权压测方法。
- `references/troubleshooting.md`：当前环境常见故障与处理顺序。
- `scripts/Start-v2rayN-TUN.ps1`：管理员启动与三项状态弹窗。
- `scripts/Test-v2rayN-IPGuard.ps1`：只读检测，支持 `-Online`。
- `scripts/Uninstall-v2rayN-TUN-Startup.ps1`：删除登录启动任务，不改变当前代理状态。
