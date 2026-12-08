# 05 · 审计、巡检与运维

## 1. 审计工具：tools/pve_probe.sh

只读审计脚本，在宿主机 root 执行，产出单文件报告 `/root/pve_audit_<host>.txt`：

- 覆盖：主机/版本/集群、CPU/内存/板卡、块设备/SMART、ZFS、PVE 存储、LXC/VM 配置、
  网络接口/网桥/DNS、引导/APT 源、宿主机 WG/Tailscale、每个运行中 LXC 内部的 WG/TS 状态
- 安全设计：每命令 25s 超时、每节 12KB 输出上限、不读取任何私钥/密码文件、结尾统一脱敏
- 幂等：重复执行只覆写自己的输出文件

```bash
bash tools/pve_probe.sh                    # -> /root/pve_audit_pve1.txt
bash tools/pve_probe.sh /tmp/report.txt    # 自定义输出
# 报告推回管理容器（pve-coder）：
pct push 101 /root/pve_audit_pve1.txt /root/pve_audit_pve1.txt
```

## 2. 发现的问题台账（2026-12-07 首次审计）

| # | 严重度 | 问题 | 状态 | 修法 |
|---|---|---|---|---|
| 1 | ⚠️ 高 | APT 源套件 bookworm ≠ 系统 trixie（升级残留） | 待修 | `sed -i 's/bookworm/trixie/' /etc/apt/sources.list.d/pve-no-subscription.list && apt update` |
| 2 | ⚠️ 高 | Tailscale 子网路由 advertised 但 ip_forward=0，路由不生效 | 待修 | `sysctl -w net.ipv4.ip_forward=1` + 持久化（见 04 B.1） |
| 3 | ℹ️ 中 | 单盘无冗余（NVMe 单点） | roadmap | ZFS mirror 迁移（见 02 B） |
| 4 | ℹ️ 中 | 单条内存 16G，无冗余/无双通道 | roadmap | 加同规格一条 |
| 5 | ℹ️ 低 | CT107 Myprofile 疑似配置手误（早期记录中出现过 192.100.100.83，运行时实测 .83 正常） | 待核 | `pct config 107` 核实 net0 配置原文 |
| 6 | ℹ️ 低 | CT105 nginx-proxy 配置未采到（审计截断） | 待补 | `pct config 105` |
| 7 | ℹ️ 低 | 审计中 SMART 采到 dm-* 名而非物理盘 | 已知 | 手动 `smartctl -a /dev/nvme0n1`；后续可改脚本用 by-id 过滤 |
| 8 | ℹ️ 低 | EFI 残留多个 Windows Boot Manager 项 | 无害 | 可选清理 `efibootmgr -b XXXX -B` |

## 3. 例行巡检清单（建议周期）

**每周**（1 分钟）：

```bash
pveversion                          # 版本有无变化（防意外升级）
pvesm status                        # 存储水位（local-lvm 超 85% 要动手）
zpool status -v 2>/dev/null || lvs -a pve | grep -E 'Data%|Meta%'   # 当前为 lvs
pct list                            # 容器存活
smartctl -H /dev/nvme0n1 | grep -i result
journalctl -p err -S '7 days ago' --no-pager | tail -30
tailscale status | head -8
```

**每月**：跑一次 `tools/pve_probe.sh` 存档，与上次 diff（漂移检测）。

**每季度**：`apt full-upgrade`（先确认源正确，即问题 #1 已修）+ USB 安装盘重新校验。

## 4. 备份现状与建议

现状：**没有配置任何 vzdump 计划任务**（无 /etc/pve/jobs.cfg 条目、local 下无 backup 目录内容记录）。
单盘机器无备份 = 裸奔。最低限度建议：

```bash
# Datacenter → Backup → Add（GUI），或 CLI 等价：
pvesh create /cluster/backup --storage local --mode snapshot \
  --schedule 'sun 03:00' --mailto-you-know --compress zstd --notes-template '{{guestname}}'
# 周日 3 点全量 8 容器逻辑合计 ~200G、thin 实占 ~32G，local 还有 84G 可用，放得下 2-3 个全量轮转
```

重要数据出机：`/mnt/shared-projects` 内是各项目工作目录，各自 git remote 已出机（InvestClaw、kl-restaurant 等都有远端），这部分风险可控。

## 5. 灾难重建思路（裸机全灭时）

1. 硬件更换后按 `01-hardware-and-install.md` 重装 PVE（约 30 分钟）。
2. `pveam` 拉模板，按 `03-lxc-containers.md` 的 VMID/IP 表逐台 `pct create`。
3. 备份集恢复：`pct restore 101 /var/lib/vz/dump/vzdump-lxc-101-*.tar.zst --storage local-lvm`。
4. Tailscale：宿主机 + CT101 重新 `tailscale up`（设备身份会重认证，管理台删旧节点）。
5. 最后跑 `tools/pve_probe.sh`，与 git 里这份文档对账。
