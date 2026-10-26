# 2026-10-26：搬瓦工 AnyTLS 前置、Windows 固定出口与防直连

[返回 README](../README.md) · [完整模板目录](../examples/bwh-anytls/README.md) · [本次验收](2026-10-26-verification.md)

日期使用 America/Chicago。本文是一次实际部署的脱敏记录；示例 IP 来自文档保留网段，凭据、设备/订单标识、订阅和私有备份均未公开。可重建的配置和脚本见模板目录，原始配置仍只在本机保存。

## 1. 最终架构与范围

```text
Windows 应用 / Claude
       ↓ 本机 HTTP 7897 或 FixedEgressTun
Mihomo GLOBAL → US_EXIT
       ↓ US_EXIT 的 dialer-proxy
BWH-DC9-AnyTLS：自建 VPS 的 TCP 443
       ↓ VPS 仅准许连接指定 SOCKS5 IP + TCP 端口
固定 SOCKS5 出口 → 目标网站
```

| 项目 | 本次部署 |
| --- | --- |
| 前置 | 搬瓦工 DC9，洛杉矶 USCA_9，单台 VPS |
| 套餐记录 | ECOMMERCE 20G，2 vCPU、1 GB RAM、每月 1 TB，标称共享端口 2.5 Gbps |
| 本次账单价格 | USD 49.99 / 季；历史购买记录，不是当前报价或吞吐保证 |
| VPS 系统 | AlmaLinux 9 x86_64，5.14 系列内核 |
| 服务端 | 官方 sing-box v1.14.4，AnyTLS + TLS 1.3 |
| Windows 客户端 | Clash Verge Rev 2.4.7，Mihomo 1.19.21 |
| Claude 桌面端 | Windows 包版本 3.6556.2.0；此版本号仅用于记录当日程序路径检查 |
| 客户端模式 | global，GLOBAL 仅含固定 SOCKS5，组中没有 DIRECT 或裸 VPS |
| DNS | Cloudflare / Google DoH，经 GLOBAL |
| UDP / IPv6 | SOCKS5 UDP 未启用，Mihomo IPv6 / DNS AAAA 关闭；系统另有防火墙限制 |
| TUN | gvisor、auto-route、strict-route，设备名 FixedEgressTun，劫持 UDP/TCP 53 |

替换的是前置传输，最终 SOCKS5 出口保持不变。原订阅与原有 47 个节点保留，加入 VPS 节点后总计 48 个；全局业务不自动换回原新加坡节点。公开最小配置只包含这条链所需的两个节点，不复制其他私有订阅节点。

## 2. VPS 的完整设置

### 管理入口与首次连接

官方客户区 → My Services → 对应服务 → KiwiVM。面板用于启动、重启、恢复和控制台，平时上网不需要一直开着面板。

本次通过面板控制台添加本机专用 Ed25519 公钥，再通过正常 SSH 认证部署；SSH 使用面板给出的地址和端口。本次没有改 root 密码、没有重装系统，也没有声称关闭了 SSH 密码认证。私钥只在本机受限目录，不在本仓库。

现有 SOCKS5 对 SSH 22 的访问在握手前受阻。本次部署阶段曾使用旧中转的独立本地管理代理，完成后已关闭；普通代理节点的连通不代表它允许 SSH。整机防火墙启用后不会因为管理需要自动开放其他公网通道，必要时使用官方 KiwiVM 控制台，或另行明确授权并限制管理例外。

### 软件、证书与账号

- 官方发布包：sing-box 1.14.4 Linux amd64。
- 发布包 SHA256：`699a1b510aa4396b2176d32d1181920399ebf1e267835da6f3b598d0f7c24968`。
- 二进制：`/usr/local/bin/bwh-sing-box`。
- 专用系统用户/组：`bwh-anytls`，服务不以 root 运行。
- 配置目录：`/etc/bwh-anytls`，权限 0750；JSON 与私钥 0640，root:服务组；公开证书 0644。
- 证书：EC P-256 自签名、SHA256、825 天，SAN/CN 为 `bwh-front.local`；它是 TLS 名称，不要求配置公网 DNS。
- AnyTLS 密码在 VPS 本地随机生成，和最终 SOCKS5 的用户名/密码分别保管。
- 客户端配置真实证书 SHA256 指纹并保持 `skip-cert-verify: false`。真实指纹不随本文发布；它应与自己服务器证书核对。
- 本次证书到期时间为 2029-01-28 UTC，需在到期前换证并更新本机固定指纹。

获取自己证书的公开指纹与到期时间：

```sh
openssl x509 -in /etc/bwh-anytls/server.crt -noout -fingerprint -sha256 -enddate
```

### 路由与服务

[完整服务器 JSON](../examples/bwh-anytls/sing-box.server.example.json)只接受带认证的 AnyTLS TCP 443，路由仅放行：

```text
来自 bwh-front 入站 + TCP + 指定 SOCKS5 IPv4/32 + 指定 SOCKS5 端口
```

其他目标统一 reject。服务端 `to-fixed-socks` 出站的 `type: direct` 指“VPS 向已限定的 SOCKS5 服务器建 TCP 连接”，没有让终端业务绕过 SOCKS5 的回退路径。

[systemd 单元](../examples/bwh-anytls/bwh-anytls.service)包含 `Restart=on-failure`、3 秒重启间隔、启动前配置校验、绑定低端口所需的最小 capability、只读系统目录、私有临时目录和地址族限制。**`AF_NETLINK` 必须保留**：初次限制缺少它导致服务启动失败，补充后已恢复并验证。服务已 enable，若 firewalld 正在运行则同时添加 TCP 443 的运行与永久规则；这不等于重写所有服务器防火墙策略。

```sh
systemctl is-enabled bwh-anytls
systemctl is-active bwh-anytls
systemctl status bwh-anytls --no-pager
journalctl -u bwh-anytls -n 50 --no-pager
/usr/local/bin/bwh-sing-box check -c /etc/bwh-anytls/config.json
```

[部署脚本](../examples/bwh-anytls/deploy.sh)保留上述逻辑、下载校验、已有部署/端口冲突检查与部署前状态备份。公开版必须显式启用并提供自己的出口地址/端口，不是下载后直接运行的一键联网配置。

## 3. Windows / Clash 的完整设置

### 配置文件与持久化

Clash Verge 数据根目录由当前客户端确认，通常位于 `%APPDATA%` 下的应用目录。修改前完整备份运行配置、订阅附加文件、增强脚本与缓存；包含秘密的备份不上传。

本次修改了当前订阅的“代理附加文件”和最后执行的增强脚本，再生成 `clash-verge.yaml` / `clash-verge-check.yaml`。**只改生成文件会在订阅刷新或重新生成时丢失。**

- [完整最小双节点配置](../examples/bwh-anytls/clash.full.example.json)：给出全部链路、DNS、TUN 和 GLOBAL 设置。
- [后置增强脚本](../examples/bwh-anytls/fixed-chain.js)：默认关闭；使用自己的已有节点，不包含凭据；缺少前置或出口时 GLOBAL 改为 REJECT。
- 本次生产脚本固定使用节点名，给出口写 `dialer-proxy`，保留其他订阅节点/组；不清空未知节点。公开版用通用出口名，并增加默认关闭开关。
- 运行态模式为 global；GLOBAL 只选择 US_EXIT。其他历史分流规则虽然仍在文件中，全局业务按 GLOBAL 选择处理。
- `profile.store-selected: true`，IPv6 关闭；没有自动回落 DIRECT 的代理组成员。

AnyTLS 客户端使用 TCP 443、服务器证书固定、SNI、`client-fingerprint: chrome`、`udp: false`，空闲会话检查/超时均为 30 秒，`min-idle-session: 0`。证书固定字段 `fingerprint` 与客户端指纹字段 `client-fingerprint` 用途不同，不互相代替。

### DNS、TUN 与 IPv6

```yaml
nameserver:
  - https://1.1.1.1/dns-query#GLOBAL
  - https://8.8.8.8/dns-query#GLOBAL
proxy-server-nameserver:
  - https://1.1.1.1/dns-query#GLOBAL
  - https://8.8.8.8/dns-query#GLOBAL
respect-rules: true
ipv6: false
```

增强脚本移除了继承的 `nameserver-policy`、fallback 和 fallback-filter，避免覆盖业务 DNS 选择。本次继承配置仍有 `default-nameserver` 的系统/公共引导解析声明；前置和出口都直接用 IPv4，实际 DoH 连接已查到 GLOBAL 链内，未添加物理网卡直连引导 DNS 的防火墙例外。公开最小模板省略了这组非必要继承项。

TUN 劫持 `any:53` 和 `tcp://any:53`，系统 IPv4 DNS 指向 TUN 的内部地址。Windows WLAN 当时仍有公网 IPv6 地址与 IPv6 默认路由，不能把 `ipv6: false` 写成“Windows 系统 IPv6 已禁用”；本次另做字面 IPv6 的负向测试和出站规则审计。

Clash Windows 服务为 Automatic，客户端已配置登录自启，VPS 服务也已开机启用。当前来源文件重新生成和重启客户端界面均已验证；整机重启、唤醒、切网未在这次新链部署后验证。

### GUI 与内核不一致

内核已切换到 VPS，但链式代理面板仍显示旧新加坡入口。该版本另存了 GUI 链路列表，不能只用截图判断真实路径。

本次先“重新激活订阅”让配置重新生成，再重建 GUI 显示列表为 `BWH-DC9-AnyTLS → US_EXIT`，最后重新检查生成文件、运行态 GLOBAL、实际公网 TCP 对端和最终回显。点击面板的“断开”或清空整条链可能改写运行态 `dialer-proxy`，不能当作纯界面刷新。

这台 VPS **只允许转发到指定 SOCKS5**，因此把前置当成普通单节点访问任意测速网站会失败；单节点的 Error / Timeout 不等于完整链故障，也不能把它普遍解释成“Timeout 正常”。本机完整链路检查通过才有意义。

## 4. 整机防直连保护

此前只有 Claude 专用出站拦截规则启用，旧整机规则处于关闭状态且仍指向旧中转。本次没有直接启用旧规则，而是建立独立的 BwhChainGuard。

| 有效策略 | 本次值 |
| --- | --- |
| Domain / Private / Public | 防火墙开启，默认出站 Block |
| 既有出站 Allow | 保留 163 条规则，接口范围收紧到 FixedEgressTun |
| 普通应用公网业务 | 只允许通过 TUN |
| 公网物理传输例外 | 指定已安装 Mihomo 路径 → VPS IPv4 + TCP 443 |
| 必要局域网例外 | DHCPv4/v6、指定 ICMPv6 邻居发现、当前连接内网 TCP/UDP/ICMP |
| 内网 DNS | TCP/UDP 53 和 853 不额外放行 |
| 原出站 Block / 入站策略 | 保留；不清空系统防火墙 |
| 保护目录 | ProgramData 中独立目录，管理员/SYSTEM 可写，当前用户只读 |

Windows 显式 Allow 优先于默认 Block，仅改默认动作不足以完成保护；显式 Block 又优先于 Allow，不能把物理网卡全部 Block 后期待一条 Allow 放行 VPS。因此按现有规则逐条记录旧接口范围，再限制到 TUN。参考 [Microsoft Windows Firewall rules](https://learn.microsoft.com/en-us/windows/security/operating-system-security/network-security/windows-firewall/rules)。

### 启用与恢复的执行顺序

1. 正常 UAC 管理员授权；检查没有组织管理的未处理放行规则、未受防火墙覆盖的接口或唯一远程控制依赖。
2. 保存完整 `firewall-before.wfw`、规则/路由快照和精确恢复台账。
3. 安装受保护目录中的固定恢复动作，先独立执行一次验证可用；当前用户只获恢复任务的读取/执行权限。
4. 设置 8 分钟自动撤回保险和 TUN 恢复任务，然后加载新规则。
5. 验证显式代理、TUN、DNS 与物理绑定负向请求；临时关闭 TUN 时，直连 IPv4/IPv6 均失败，显式代理仍成功。
6. `finally` 恢复 TUN。接口/路由恢复有短暂过渡期；第一轮因立即探测失败而自动撤回，第二轮加入有界等待重试后全部通过，约 3 秒恢复固定出口。
7. 全部通过后停用试用期间的 AutoRestore / TunRescue 定时任务，保留手动 Restore 与开机 Ensure。Ensure 动作已现场执行通过，有效策略审计发现未限定的其他出站 Allow 为 0。

完整逻辑在 [Windows 脚本目录](../examples/bwh-anytls/windows/README.md)。公开版默认禁止网络修改，必须在私有副本替换文档地址后适配；发布模板的语法/结构测试不能替代在另一台 Windows 上的现场验收。

本次没有重新停止整个生产核心：已经验证的是 TUN 关闭负向对照、VPS 停服务的隔离链测试和恢复。防火墙规则应在核心退出后持续保留，但“完全退出核心”与新规则“重启电脑”不能标成已实测通过。WSL、虚拟机、其他内核驱动及管理员后续新增 Allow 也需要单独核对。

## 5. 日常使用、检查与恢复

平时打开 Clash，保持全局和 TUN，确认入口为 VPS、出口为固定 SOCKS5。红色“断开”按钮表示已经连接，不需要每天打开 KiwiVM 或 SSH。

本机检查器同时核对：

- 生成配置中出口的 `dialer-proxy`、前置地址/端口与证书固定。
- 运行态 global、GLOBAL 单一成员、TUN / strict-route。
- 主核心到 VPS TCP 443 的实际连接。
- 经本机代理访问匿名 HTTPS 回显，IP/国家匹配预期。

内核 `/connections` 可能只显示 US_EXIT / GLOBAL，不包含 `dialer-proxy` 的前置跳；需要配置、运行态与实际 TCP 对端交叉核对。DNS、WebRTC 与 IPv6 另测，不能仅用一次出口查询替代。

本机保留三个入口：“检查搬瓦工链路”“启用整机防直连保护”“应急恢复普通联网”。最后一项会还原本次防火墙改动、关闭当前会话 TUN 和当前用户系统代理，**允许普通直连**，平时不需要点击。它不会覆盖 VPS 或恢复旧节点。

保护仅放行 VPS，因此恢复旧新加坡链之前必须先明确解除或重新适配保护；旧链恢复脚本增加前置检查，避免先覆盖配置再断网。配置恢复、解除系统保护、服务器回滚是三个独立动作。

## 6. 当日缓存与账号状态

当前 Claude 桌面端实际数据在 `%LOCALAPPDATA%\Claude-Data\<package-family>`，不能只查旧 `%APPDATA%\Claude` 或 MSIX 虚拟目录。通过进程的 user-data-dir 确认位置，不公开完整命令行。

用户随后反馈账号被封。本次停止 7 个已核对路径的 Claude 进程，把 HTTP / Code / GPU / 着色器 / CacheStorage 等 **10 个缓存目录、1,412 个文件、65,482,707 字节（约 62.4 MiB）**可恢复地移出使用目录。递归永久删除未执行；恢复副本仅保存在本机受限目录。

保留 Cookies、Local Storage、IndexedDB、Claude Code 与本地代理会话、项目和凭据；没有把清缓存扩大为账号退出或设备标识修改。没有为了验收重新启动客户端生成缓存。

清缓存不能解除服务端封禁；本次匿名网络测试只证明当时的传输与出口，不证明账号可用，也不把封禁原因归因到某个未经证实的 IP/设备因素。

## 7. 官方资料与公开边界

- [sing-box AnyTLS 入站](https://sing-box.sagernet.org/configuration/inbound/anytls/)
- [sing-box v1.14.4 发布](https://github.com/SagerNet/sing-box/releases/tag/v1.14.4)
- [Mihomo TLS 字段](https://wiki.metacubex.one/en/config/proxies/tls/)
- [Clash Verge Rev v2.4.7](https://github.com/clash-verge-rev/clash-verge-rev/tree/v2.4.7)
- [Windows 防火墙规则优先关系](https://learn.microsoft.com/en-us/windows/security/operating-system-security/network-security/windows-firewall/rules)

公开文件包含配置结构、部署/恢复逻辑与脱敏结果，不包含原始订阅、代理密码、SSH 密钥、Cookie、SID、服务器控制面板链接、订单号、证书私钥或真实服务器/家庭出口地址。不要用公开模板覆盖当前已经可用的私有部署。
