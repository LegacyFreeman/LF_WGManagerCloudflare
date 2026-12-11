<a id="english"></a>

[Русский](./README.md) | **English** | [简体中文](./ZH.md)

# LF WireGuard ManagerCloudflare (`lf_wmc`) — English

**LF WireGuard ManagerCloudflare** is a module for KernelSU / root environments that brings up and maintains a native kernel WireGuard interface (`cfwarp0`) for IPv4/IPv6 traffic through Cloudflare WARP, manages routing and DNS, and monitors network state changes.

---

## Contents

- [Overview](#overview)
- [Features](#features)
- [Screenshots](#screenshots)
- [Requirements and Installation](#requirements-and-installation)
- [License](#license-en)

---

## Overview

The `lf_wmc` module provides the background daemon `wg_cf_daemon.sh`, action script `action.sh`, installer script `customize.sh`, and WebUI files inside `webroot/`.

When started, it creates the `cfwarp0` network interface, configures routing tables and `ip rule` / `ip6 rule` policies with `fwmark`, redirects DNS traffic (including port 53 NAT for IPv4 and IPv6), and updates `description` in `module.prop` with connection status and public IP.

---

## Features

- **Native Kernel WireGuard (`cfwarp0`)**: creates and manages a kernel WireGuard interface without external userspace wrappers when supported by the kernel.
- **Automated Routing & Policy Rules (`ip rule` / `ip6 rule`)**:
  - dedicated routing table (`51820`) and packet mark (`51820`);
  - uplink table detection (`wlan0`, `rmnet_data*`, `ccmni0`, `main`) so endpoint traffic reaches the upstream network cleanly;
  - route refresh and handshake trigger on network transitions.
- **DNS Handling & Leak Prevention**: updates `net.dns1` / `net.dns2`, sets DNS routes in the tunnel table, and manages `iptables` / `ip6tables` NAT rules for port 53.
- **Background Network Watch (`watch`) & Post-Boot Self-Heal**:
  - monitors network changes with screen-aware sleep intervals;
  - verifies tunnel and transfer counters after boot (`post-boot-heal`);
  - respects manual stop state (`manual_stop`), `autostart`, and `netwatch` flags.
- **Configuration & `wgcf` Support**:
  - generates Cloudflare WARP profiles via `wgcf` (including optional WARP+ license keys);
  - built-in config editor with `PrivateKey` masking in stats output, copy support, and save/restart actions.
- **WebUI (`index.html`, `app.js`, `style.css`)**:
  - tabs for status/daemon control, config generation/editing, and settings;
  - displays latency (`ping`), public IP, `RX`/`TX` counters, and `uptime`;
  - toggleable daemon log card with reload and clear actions;
  - supports system, dark, and light themes.
- **Multi-Language Support (`RU` / `EN` / `ZH`)**:
  - localizes installer messages, `action.sh` output, daemon status/error messages, `module.prop` descriptions, and WebUI strings (`lang/ru.json`, `lang/en.json`, `lang/zh.json`) with automatic system locale detection and fallback to `en`.

---

## Screenshots

> Section UI and CLI screenshots later.

| Home screen/Status and statistics | Configuration file generation | Settings (topic, language, Netwatch, logs) |
|:---:|:---:|:---:|
| <img src="docs/screenshots/photo_2026-12-10_19-34-01.jpg" alt="Home" width="220" /> | <img src="docs/screenshots/photo_2026-12-10_19-34-04.jpg" alt="Export_import" width="220" /> | <img src="docs/screenshots/photo_2026-12-10_19-34-08.jpg" alt="Settings" width="220" /> |

---

## Requirements and Installation

### Requirements

- Root access and **KernelSU** (or a compatible module manager supporting `webroot` and `action.sh`).
- A kernel with **native WireGuard** support (checked during installation via `/proc/net/wireguard`, `modprobe wireguard`, `ip link add ... type wireguard`, or `/proc/kallsyms`).
- `wg` and `wgcf` binaries placed in `bin/` inside the module package (copied to `/data/adb/wg_cf/bin/` during installation).

### Installation

1. Download the `lf_wmc` module ZIP package.
2. Flash/install it via your module manager and wait for `customize.sh` checks to finish.
3. Reboot the device if required.
4. Open the WebUI or trigger the module action to start `wg_cf_daemon.sh`.

---

- Inspired by the [WireGuard-KSU] module (https://github.com/PengDingkang/WireGuard-KSU) from the respected [PengDingkang](https://github.com/PengDingkang)

---

<a id="license-en"></a>

## License

This project is licensed under the GNU General Public License v3.0 (GPL-3.0). See the [LICENSE](LICENSE) file for the full license text.
