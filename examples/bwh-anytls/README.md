# 搬瓦工 AnyTLS → 固定 SOCKS5：完整脱敏模板

[当日部署记录](../../docs/2026-10-26-bwh-windows-chain.md) · [现场验收](../../docs/2026-10-26-verification.md) · [Windows 保护与恢复](windows/README.md)

这些文件对应 2026-10-26 的单 VPS、单固定出口架构。公网终点使用不可用于实际部署的文档地址，凭据是占位符，增强和 Windows 修改脚本默认关闭。原有多中转故障切换示例仍在仓库其他目录。

| 文件 | 用途 |
| --- | --- |
| [sing-box.server.example.json](sing-box.server.example.json) | 完整服务器配置；只转发到固定 SOCKS5 的 TCP 端口 |
| [bwh-anytls.service](bwh-anytls.service) | 当日最终通过的 systemd 单元，含 AF_NETLINK |
| [deploy.sh](deploy.sh) | AlmaLinux 9 / Linux amd64 的部署步骤、固定版本及哈希检查 |
| [clash.full.example.json](clash.full.example.json) | Mihomo 可读取的完整 JSON 配置，含两个节点、GLOBAL、DNS 与 TUN |
| [fixed-chain.js](fixed-chain.js) | Clash Verge 后置增强；保留其他节点，给固定出口绑定前置 |
| [windows/](windows/README.md) | 防火墙控制器、安装器、独立恢复与只读检查 |

## 1. 在自己的 VPS 部署

先在官方面板核对系统、地址和 SSH 端口，并通过正常认证取得管理权限。`deploy.sh` 固定使用当日已部署的 sing-box 1.14.4，并不是自动获取最新版。

在私有 root 会话中设置自己的 **SOCKS5 服务器**地址与端口，然后运行已下载并审阅的脚本：

```sh
export BWH_ALLOWED_SOCKS_IPV4='YOUR_SOCKS_PUBLIC_IPV4'
export BWH_ALLOWED_SOCKS_PORT='YOUR_SOCKS_TCP_PORT'
export BWH_DEPLOY_APPLY=YES
bash deploy.sh
```

占位字符串会被拒绝。脚本同时拒绝文档保留地址、已有 `/etc/bwh-anytls/config.json` 或占用 TCP 443 的部署。它需要 root、systemd、python3、curl、openssl、tar、sha256sum、ss 与 useradd；不会自动重装系统或安装软件包。

脚本生成随机 AnyTLS 密码和自签证书，文件留在 VPS 私有目录。通过已认证的管理会话安全读取并保存自己的密码，勿粘贴到公开仓库、Issue、Actions 日志或聊天截图。最终 SOCKS5 的认证由客户端使用，服务器配置只记录其地址和端口。

```sh
/usr/local/bin/bwh-sing-box check -c /etc/bwh-anytls/config.json
systemctl is-active bwh-anytls
systemctl is-enabled bwh-anytls
openssl x509 -in /etc/bwh-anytls/server.crt -noout -fingerprint -sha256 -enddate
```

证书指纹来自自己 VPS 的证书，去掉输出中的冒号后填入客户端 `fingerprint`；不是 `client-fingerprint: chrome`。不要改为跳过验证。首次脚本的状态快照目录会打印到终端；它保存监听、服务和现有 firewalld 信息，**不是整机镜像或自动卸载器**。

## 2. 私有配置需替换的项目

| 模板值 | 自己填写 |
| --- | --- |
| `192.0.2.20` | VPS 公网 IPv4；客户端和 Windows 保护须一致 |
| `203.0.113.10` / `1080` | 最终 SOCKS5 地址/端口；服务端允许目标与客户端须一致 |
| `SET_ANYTLS_PASSWORD_LOCALLY` | VPS 本地生成的 AnyTLS 密码 |
| 64 个 `0` 的 fingerprint | 自己服务器证书 SHA256 指纹 |
| `SET_SOCKS_USERNAME_LOCALLY` / `SET_SOCKS_PASSWORD_LOCALLY` | 自己的 SOCKS5 认证 |
| `BWH-DC9-AnyTLS` / `US_EXIT` | 通用节点名；使用其他名称时同步增强和保护脚本 |

`clash.full.example.json` 是最小完整参考，**不要直接覆盖正在使用的订阅**。在 Clash Verge 中先备份整个实际数据目录，再将两个私有节点加到当前订阅的代理附加来源，并将 `fixed-chain.js` 放在最后执行的增强位置。适配后只在私有副本把 `enabled: false` 改为 `true`，启用并核对 TUN/全局模式。

公开增强比当日私有脚本多了重复节点、前置依赖和证书固定的输入检查；它不替代地址/认证核验。缺节点、重复节点、类型错误、前置又有 dialer-proxy 或证书固定配置不合格时，GLOBAL 只剩 REJECT。其他订阅组仍保留，但本架构的业务选择 GLOBAL。

## 3. 验收与恢复

先检查生成来源、GLOBAL 单一成员与实际 TCP 对端，再检查匿名回显、DNS、浏览器 WebRTC 和 IPv6。前置只接受到 SOCKS5 的特定连接，所以不能把 AnyTLS 前置单节点当普通代理测速。

客户端恢复用修改前的私有备份；整机保护恢复用 Windows 目录中的受保护任务，恢复后允许普通直连。VPS 停用可先 `systemctl disable --now bwh-anytls`，并按部署前快照处理**本次新增**的 TCP 443 规则；不要盲目撤销已有其他服务所需的放行。公开模板没有保存你机器的原始配置，无法替代私有备份。

本仓库的合成检查不会连接示例 IP、安装服务或修改本机网络。现场结果和未测项目请看验收记录。
