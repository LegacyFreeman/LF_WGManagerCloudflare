<a id="中文"></a>

[Русский](./README.md) | [English](./EN.md) | **简体中文**

# LF WireGuard ManagerCloudflare (`lf_wmc`) — 中文

**LF WireGuard ManagerCloudflare** 是一个面向 KernelSU / Root 环境的模块，用于在内核中创建并维护原生 WireGuard 接口（`cfwarp0`），通过 Cloudflare WARP 转发 IPv4/IPv6 流量，管理路由与 DNS，并监控网络状态变化。

---

## 目录

- [简介](#简介)
- [功能特性](#功能特性)
- [界面截图](#界面截图)
- [环境要求与安装](#环境要求与安装)
- [开源协议](#开源协议)

---

## 简介

`lf_wmc` 模块包含后台守护脚本 `wg_cf_daemon.sh`、操作脚本 `action.sh`、安装脚本 `customize.sh` 以及位于 `webroot/` 的 WebUI 界面。

启动后会创建 `cfwarp0` 网卡，配置路由表与带 `fwmark` 的 `ip rule` / `ip6 rule` 策略，重定向 DNS 流量（包含 IPv4 与 IPv6 的 53 端口 NAT），并在 `module.prop` 的 `description` 中实时显示连接状态与公网 IP。

---

## 功能特性

- **原生内核 WireGuard（`cfwarp0`）**：在内核支持原生 WireGuard 时直接创建并管理接口，无需额外用户态封装。
- **自动路由与策略规则（`ip rule` / `ip6 rule`）**：
  - 独立路由表（`51820`）与数据包标记（`51820`）；
  - 自动识别上游出口表（`wlan0`、`rmnet_data*`、`ccmni0`、`main`），确保端点流量正确走原链路；
  - 网络变化时自动刷新路由并触发握手。
- **DNS 配置与防泄漏**：设置 `net.dns1` / `net.dns2`，添加隧道表中的 DNS 路由，并维护 `iptables` / `ip6tables` 的 53 端口 NAT 规则。
- **后台网络监控（`watch`）与开机自检**：
  - 根据屏幕亮灭状态调整轮询间隔，持续监控网络变化；
  - 开机后检查隧道与流量计数状态（`post-boot-heal`）；
  - 尊重手动停止标记（`manual_stop`）、开机自启（`autostart`）与网络监控（`netwatch`）开关。
- **配置管理与 `wgcf` 支持**：
  - 通过 `wgcf` 生成 Cloudflare WARP 配置文件（支持可选的 WARP+ 密钥）；
  - 内置配置编辑器，支持在统计输出中隐藏 `PrivateKey`、一键复制，以及保存或保存并重启。
- **WebUI 界面（`index.html`、`app.js`、`style.css`）**：
  - 提供状态与守护进程、配置管理、设置三大分页；
  - 实时显示延迟（`ping`）、公网 IP、`RX`/`TX` 流量统计与运行时长（`uptime`）；
  - 支持开关日志卡片，并可刷新或清空守护进程日志；
  - 支持跟随系统、深色与浅色主题。
- **三语本地化（`RU` / `EN` / `ZH`）**：
  - 覆盖安装提示、`action.sh` 输出、守护进程状态与错误提示、`module.prop` 描述以及 WebUI 界面文本（`lang/ru.json`、`lang/en.json`、`lang/zh.json`），自动识别系统语言并回退至 `en`。

---

## 界面截图

> 界面和命令输出的屏幕截图部分。

| 主屏幕/状态和统计 | 配置文件生成 | 设置（主题、语言、Netwatch、日志）|
|:---:|:---:|:---:|
| <img src="docs/screenshots/photo_2026-12-10_19-34-11.jpg" alt="Home" width="220" /> | <img src="docs/screenshots/photo_2026-12-10_19-34-14.jpg" alt="Export_import" width="220" /> | <img src="docs/screenshots/photo_2026-12-10_19-34-17.jpg" alt="Settings" width="220" /> |

---

## 环境要求与安装

### 环境要求

- Root 权限及 **KernelSU**（或支持 `webroot` 与 `action.sh` 的模块管理器）。
- 内核支持**原生 WireGuard**（安装时通过 `/proc/net/wireguard`、`modprobe wireguard`、`ip link add ... type wireguard` 或 `/proc/kallsyms` 检测）。
- 模块压缩包 `bin/` 目录中包含 `wg` 与 `wgcf` 可执行文件（安装时复制到 `/data/adb/wg_cf/bin/`）。

### 安装步骤

1. 下载 `lf_wmc` 模块 ZIP 安装包。
2. 在模块管理器中刷入该模块，等待 `customize.sh` 完成检测与部署。
3. 如提示需要重启，请重启设备。
4. 打开 WebUI 或执行模块操作即可启动 `wg_cf_daemon.sh`。

---

- 灵感来自受人尊敬的 [PengDingkang]（https://github。com/PengDingkang/WireGuard-KSU）中的 [WireGuard-KSU] 模块（https://github。com/PengDingkang）

---

## 开源协议

本项目采用 GNU 通用公共许可证 v3.0（GPL-3.0）发布。完整许可证文本请参阅 [LICENSE](LICENSE) 文件。
