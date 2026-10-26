# Windows 整机保护模板与恢复

[部署记录](../../../docs/2026-10-26-bwh-windows-chain.md) · [模板总览](../README.md)

这些是当日控制器和辅助脚本的脱敏副本。它们会改变系统出站策略并短暂关闭 TUN 做负向对照，因此网络修改入口默认拒绝执行。公开文件没有当前机器的 SID、真实地址、恢复台账或防火墙导出。

## 文件

| 文件 | 作用 |
| --- | --- |
| [Manage-BwhGuard.ps1](Manage-BwhGuard.ps1) | Install / Ensure / Restore / RecoverTun 控制器；真实部署逻辑，地址已替换并加关闭开关 |
| [Api.ps1](Api.ps1) | 通过本机 verge-mihomo 命名管道调用 API；从实际数据目录读取 token，不打印 token |
| [Prepare-Guard.ps1](Prepare-Guard.ps1) | 当前普通用户生成忽略上传的 install-request.local.json，仅准备路径和 SID |
| [Install-BwhGuard.ps1](Install-BwhGuard.ps1) | 正常 UAC 启动安装；已通过则 Ensure，已恢复则准备新目录 |
| [Recover-Network.ps1](Recover-Network.ps1) | 执行受保护 Restore 任务；完成后关闭当前 TUN/用户系统代理，恢复普通联网 |
| [Check-Chain.ps1](Check-Chain.ps1) | 只读检查运行态 GLOBAL、TUN、核心到前置 TCP 和预期出口 |

## 私有适配和执行

1. 把此目录复制到仓库之外的私有工作目录。确认自己的 Clash 数据根目录、核心安装路径和 TUN 名称。
2. 在私有 `Manage-BwhGuard.ps1` 中将 `$front`、`$expected` 替换成自己的 VPS 和美国固定出口 IPv4；如有不同，同步修改 `$core`、`$tun`、GLOBAL 名称检查和端口。不要只改示例 JSON。
3. 在私有 Manage / Install / Recover 三个脚本中把 `$allowNetworkChanges=$false` 改成 `$true`。首次安装前核对后续恢复入口也已启用。
4. 使用当前普通用户运行 Prepare，保存当前用户 SID；再运行 Install，在正常 UAC 提示中授权。Prepare 不要以其他管理员账户运行。

```powershell
.\Prepare-Guard.ps1
.\Install-BwhGuard.ps1
```

安装请求文件由当前用户本地生成，不填入公开示例。保护目录严格限定为 `C:\ProgramData\BwhChainGuard-20261026-HHMMSS`；该日期前缀用于复现当日脚本，修改它时需同步控制器、安装器、准备器、恢复器中的路径验证及任务名。当前模板假设 Windows 在 C: 和所列 Clash 路径，环境不同需先适配。

控制器会拒绝已存在的备份目录、不完整的链、受组织管理的出站放行、排除防火墙的接口和正在运行的常见远程控制程序。需在本地可恢复的环境执行。它不是通用的任意代理/任意 Windows 网络安装器。

## 控制器执行内容

- 备份防火墙、规则、路由和原配置文件属性；记录所有被修改规则的原接口范围。
- 将保护目录设置为管理员/SYSTEM 可写、当前用户只读；复制已适配的控制器/API。
- 注册 SYSTEM Highest 的固定恢复任务，当前用户仅能读取/执行；先执行恢复自检。
- 设置 8 分钟自动回滚和 4 分钟 TUN 救援保险，再加载规则。
- 原有出站 Allow 限定到 FixedEgressTun；三个配置文件开启默认出站 Block。
- 公网例外仅为指定 Mihomo 程序 → 指定 VPS TCP 443。另有 DHCP、局域 IPv6 邻居发现、当前连接内网例外；内网 TCP/UDP 53、853 不放行。
- 显式代理/TUN/DNS 正向检查；绑定物理 IPv4 和临时关闭 TUN 后的 IPv4/IPv6 负向检查；finally 恢复 TUN，并有界重试。
- 全部通过后停用试用保险、注册开机 Ensure。失败时自动还原本次改动。

`status.json` 的成功状态是 `protected-and-tested`。恢复只还原台账记录的接口和防火墙属性，禁用本组规则/启动任务，记录并发冲突；没有清空系统规则或自动导入整份历史防火墙。原始导出仍在受保护目录内以备人工恢复。

## 日常检查

```powershell
.\Check-Chain.ps1 -FrontIPv4 'YOUR_VPS_IPV4' -ExpectedExitIPv4 'YOUR_FIXED_US_EXIT_IPV4'
```

该检查只读，不代替生成配置的来源检查、DNS/WebRTC 测试或系统防火墙审计。状态台账、安装请求、原始 API 返回和探测日志均只留在本机。

任务名以 `BwhChainGuard-20261026-` 开头：Startup 为 Boot → Ensure；Restore 为手动恢复；AutoRestore 和 TunRescue 在成功后 Disabled。普通用户可能只能枚举有权限的 Restore，管理员应检查全部四项。Ensure 在开机时收紧新出现的本地 Allow，**不是持续运行的规则监控器**。

## 应急恢复普通联网

```powershell
.\Recover-Network.ps1
```

该入口需要先前已成功安装的任务和对应私有请求文件。它执行受保护目录里的固定恢复动作，验证任务完成后，再关闭当前 TUN 和当前用户系统代理。恢复后允许普通直连；它不恢复旧订阅、不关闭 VPS，也不删除原始备份。用户对任务没有改写为任意 SYSTEM 命令的权限。

若 UAC 安装进程异常中断，先等待已注册的保险任务恢复，并从保护目录检查状态。不要直接清空系统防火墙。另一台机器要重新现场验收；本次新链还没有整机重启、休眠、切网和 WSL/虚拟机验收记录。
