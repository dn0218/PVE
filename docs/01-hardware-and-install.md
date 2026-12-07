# 01 · 硬件与 Proxmox VE 安装（as-built）

## 1. 硬件清单（实测）

| 部件 | 型号 / 状态 | 备注 |
|---|---|---|
| 整机 | Dell OptiPlex 3090 (SFF) | 序列号 DBXBWP3，退役办公机再利用 |
| CPU | Intel i7-10700（Comet Lake，8C/16T，VT-x） | 虚拟化指令齐全（`vmx`），跑 LXC 绰绰有余 |
| 内存 | 16 GB DDR4-2133，**单条**（DIMM1 空置） | ⚠️ 无内存冗余；加同款一条可开双通道（见 roadmap） |
| 系统盘 | WDC PC SN720 SDAQNTW-512G（512G NVMe） | **单盘、无冗余**；by-id: `nvme-WDC_PC_SN720_SDAQNTW-512G-1001_184521422161` |
| 板载网卡 | Realtek RTL8111/8168 千兆（PCI 02:00.0） | 即 `nic0`，桥接到 vmbr0 |
| Wi-Fi | Qualcomm Atheros QCA6174 + 一个 USB 网卡 | 均 DOWN，未用于生产 |
| 引导 | UEFI（`shimx64.efi`，Boot0004） | ESP 分区 1G vfat；`efibootmgr` 里残留 Windows 引导项（旧机遗迹，可不理会） |

## 2. 安装流程（可复现）

1. **下载 ISO**：[proxmox.com](https://www.proxmox.com/en/downloads) → Proxmox VE 9.x ISO（本机为 9.2.2），
   写入 U 盘：`dd if=proxmox-ve_9.2-x86_64.iso of=/dev/sdX bs=4M status=progress oflag=direct`
2. **BIOS 设置**：开启 VT-x（默认已开）、UEFI 引导、关闭 Secure Boot（PVE 支持 SB，但省心优先关）。
3. **安装选项（实测选择）**：
   - Filesystems: **ext4（LVM-thin）** —— 即默认项。当时只有一块盘，ZFS 镜像无从谈起 → 见 `02-storage` 路线图
   - 位置/时区：Asia/Kuala_Lumpur（与所有 LXC 的 timezone 一致）
   - 管理网卡选 `nic0`（Realtek），hostname `pve1`，管理 IP 静态 `192.168.100.65/24`，GW `192.168.100.1`
4. 装完拔 U 盘重启，浏览器进 `https://192.168.100.65:8006/`，root 登录。

安装产生的默认磁盘布局（实测 `lsblk`）：

```
nvme0n1 476.9G
├─nvme0n1p1  1007K            (BIOS boot)
├─nvme0n1p2     1G  vfat      /boot/efi
└─nvme0n1p3 475.9G  LVM PV → VG pve
   ├─pve-swap    8G  swap
   ├─pve-root   96G  ext4  /
   └─pve-data  348.8G thin  (thinpool, 容器/VM 磁盘都住这里)
```

## 3. 装完第一步（post-install checklist）

### 3.1 ⚠️ APT 源修正（本机实测有一处错误，照抄前先核对你的）

实测 `cat /etc/apt/sources.list.d/pve-no-subscription.list`：

```
deb http://download.proxmox.com/debian/pve bookworm pve-no-subscription
```

系统已是 **Debian 13 trixie / PVE 9**，源却停在 **bookworm（PVE8）**——升级残留，继续 `apt full-upgrade`
可能拉错包版本。修正（幂等，一行到位）：

```bash
# 先看现状（read-only）：
cat /etc/apt/sources.list.d/pve-no-subscription.list
# 修正为 trixie：
sed -i 's/bookworm/trixie/' /etc/apt/sources.list.d/pve-no-subscription.list
apt update && apt full-upgrade -y
pveversion   # 确认 pve-manager/9.x
```

其余源（实测均为正确状态）：
- `pve-enterprise.sources`: `Enabled: False`（无订阅，关对了）
- `ceph.sources`: `Enabled: False`（不用 Ceph，关对了）
- `debian.sources`: trixie / trixie-updates / trixie-security ✅
- `tailscale.list`: `pkgs.tailscale.com/stable/debian trixie main` ✅（宿主机 Tailscale 用）

### 3.2 SMART 健康监控（单盘机器，这块盘就是命根子）

实测 `smartctl` 当时可用但审计中未正确采样（脚本采到了 dm-* 设备名）。正确用法：

```bash
apt install -y smartmontools
smartctl -a /dev/nvme0n1 | grep -E 'overall|temperature|percentage_used|data_units'
systemctl enable --now smartd          # 后台持续监控，盘要坏会提前喊
```

### 3.3 其他（按需）

- 界面右上「No valid subscription」弹窗：社区常见去弹窗补丁本机**未做**，如想做自行评估（会改 PVE 前端文件，升级被覆盖）。
- `pve-admin`（CT100）作为日常管理容器，避免常驻宿主机 shell——见 `03-lxc-containers.md`。

## 4. Roadmap（规划，未实施）

| 项 | 说明 |
|---|---|
| 加第二条 DDR4 | DIMM1 空置，同规格 16G 一条 → 双通道 + 容量 32G |
| 第二块 NVMe/SATA SSD | ZFS 镜像的前提，见 `02-storage` |
| 清理 EFI 里的 Windows 引导项 | 纯洁癖项，`efibootmgr -b XXXX -B`，不影响运行 |
