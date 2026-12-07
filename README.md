# PVE — Proxmox VE 单节点裸机部署（as-built）

> 本仓库记录一台 **Dell OptiPlex 3090 裸机**上 Proxmox VE + LXC + Tailscale 组网的完整搭建流程与现状。
> 所有数据来自 `tools/pve_probe.sh` 在宿主机上的实测审计（2026-12-07），**as-built（已部署）与 roadmap（规划）严格分开标注**。

## 现状速览（as-built @ 2026-12-07）

| 项 | 值 |
|---|---|
| 节点 | `pve1`，单节点（无集群 / 无 corosync） |
| 宿主机 | Dell OptiPlex 3090，i7-10700（8C16T），16 GB DDR4-2133（单条），UEFI 引导 |
| 系统 | Proxmox VE 9.2.2（Debian 13 trixie），内核 7.0.2-6-pve，`virt=none` 裸机确认 |
| 存储 | 单盘 WDC PC SN720 512G NVMe，**默认 LVM-thin**（pve-root 96G ext4 + pve-data 348G thin） |
| 网络 | 单网桥 `vmbr0` 192.168.100.65/24（RTL8111 千兆），网关 192.168.100.1 |
| Overlay 网 | **Tailscale**（宿主机 100.122.197.44 + CT101 100.92.122.95），无 WireGuard 原生部署 |
| 负载 | 7 个 LXC（4 running / 3 stopped），无 QEMU VM |
| 挂载 | `/mnt/shared-projects` 以 bind-mount（mp0）共享给 CT101/CT102 |

> ⚠️ 审计发现两处待修问题（详见 [docs/05-audit-and-ops.md](docs/05-audit-and-ops.md)）：
> 1. APT 源 `pve-no-subscription.list` 套件仍为 **bookworm**（PVE8 升级残留，PVE9 应为 trixie）
> 2. 宿主机 Tailscale 已开启子网路由广播，但 **内核 IP forwarding 未启用**，路由实际不生效

## 文档目录

| 文档 | 内容 |
|---|---|
| [docs/01-hardware-and-install.md](docs/01-hardware-and-install.md) | 硬件、ISO 安装、装完第一步（APT 源修正等） |
| [docs/02-storage-lvmthin-and-zfs-roadmap.md](docs/02-storage-lvmthin-and-zfs-roadmap.md) | 现行 LVM-thin 布局 + **ZFS 镜像路线图（规划，未实施）** |
| [docs/03-lxc-containers.md](docs/03-lxc-containers.md) | 7 个 LXC 清单、通用配置模板（nesting/tun/mp0） |
| [docs/04-network-vmbr0-tailscale.md](docs/04-network-vmbr0-tailscale.md) | 单网桥、静态 IP 规划、Tailscale 组网与子网路由修复 |
| [docs/05-audit-and-ops.md](docs/05-audit-and-ops.md) | 审计工具用法、巡检清单、备份思路 |

## 快速复审计（任何时候）

```bash
# 在任意 PVE 宿主机上
bash tools/pve_probe.sh            # 产出 /root/pve_audit_<host>.txt（只读、脱敏、可重复执行）
```

## 关于「ZFS 镜像」与「WireGuard」

本部署最初设想包含 **ZFS 镜像存储** 与 **WireGuard 组网**；实测现状为单盘 LVM-thin + Tailscale。
两者在 `docs/02` / `docs/04` 中以 **roadmap（规划）** 形式给出完整实施步骤，供扩容/迁移时照做，
但**当前并未实施**——文档不虚构未发生的部署。

---
*Generated from a real host audit; probe script included in `tools/`. License: MIT.*
