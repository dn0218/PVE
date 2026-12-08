# 02 · 存储：LVM-thin 现状 + ZFS 镜像路线图

## A. as-built：单盘 LVM-thin（实测 2026-12-07）

### A.1 PVE storage 定义（/etc/pve/storage.cfg 原文）

```
dir: local
	path /var/lib/vz
	content iso,vztmpl,backup,import

lvmthin: local-lvm
	thinpool data
	vgname pve
	content rootdir,images
```

### A.2 空间水位（实测）

| 存储 | 类型 | 容量 | 已用 | 可用 | 用量 |
|---|---|---|---|---|---|
| local | dir | 94 GiB | 4.8 GiB | 84 GiB | 5.1% |
| local-lvm | lvmthin | 348.8 GiB | 32.1 GiB | 316.6 GiB | 9.2% |

local-lvm 里住着 8 个容器盘（实测 lv 名称）：
`vm-100-disk-0 (12G)`, `vm-101 (26G)`, `vm-102 (22G)` … 共 8 个卷 LV（VMID 100–107），逻辑分配合计约 200G，thin 实占 32.1G（利用率 9.2%）。

### A.3 单盘为什么必须知道这些

- LVM-thin **没有任何冗余**：NVMe 一坏，8 个容器全灭，备份是唯一防线。
- thin-pool 的超额订阅是特性不是 bug（348G 逻辑 / 实际物理 475G），但要看住水位：`lvs -a` 里 `Data%` 超过 ~90% 前必须清理。
- current snapshot 数：**0**（LVM-thin 无 ZFS 式原生快照文化，卷快照靠 `lvcreate -s`，本机未用）

## B. Roadmap：迁移到 ZFS 镜像（规划，未实施）

> 目标：两块同容量盘组 mirror，获得块级冗余 + 原生快照 + 去重压缩。
> 前提：装上第二块 512G+ SSD/NVMe（OptiPlex 3090 有 M.2 + SATA 位）。
> ⚠️ 本文为**计划文档**，本机当前无任何 ZFS 池（`zpool list` = no pools）。

### B.1 前置检查（动手前全部跑一遍）

```bash
zpool list                          # 应显示 no pools（起点确认）
lsblk -o NAME,SIZE,SERIAL           # 确认新盘已识别
smartctl -a /dev/nvme1n1 | grep -E 'overall|percentage_used'   # 新盘体检
pvesm status                        # 记录当前水位（迁移前基线）
pct list; qm list                   # 记录当前负载
```

### B.2 方案选择

两个可行路径，推荐 B2：

| | B1. 池内迁移（原盘保留） | B2. 新盘重建 + 搬迁（推荐） |
|---|---|---|
| 思路 | 新盘加入后做 zfs send/recv | 新盘建 mirror 池 → 容器逐个 move/restore |
| 原数据 | 保留在 LVM-thin 直到手动清理 | 保留（回滚保险） |
| 停机 | 每容器几分钟 | 每容器几分钟 |
| 风险 | 中（原盘变 mirror 一腿，边迁边有冗余） | 低（原 LVM 全程不动，随时回滚） |

### B.3 推荐路径 B2 的执行序（供未来照做）

```bash
# 1) 新盘上创建 mirror 池（单腿起步：先一块盘也能建 pool）
zpool create -o ashift=12 tank mirror /dev/disk/by-id/nvme-A /dev/disk/by-id/nvme-B
#    （此时第二块盘到位后 attach：
#     zpool attach tank /dev/disk/by-id/nvme-A /dev/disk/by-id/nvme-B）
# 2) 建 PVE 存储与数据集
zfs create -o mountpoint=/tank-local tank/local
pvesm add zfspool tank --datastore tank --content images rootdir
# 3) 容器搬迁（每台：两个选项）
#    a. vzdump 备份 + 恢复到新池：
pct set 101 -rootfs tank:vm-101-disk-0,size=26G    # 示例
#    b. 或磁盘 move（VM 内换新家，无 vzdump 一步到位）
pct resize 101 rootfs +0G                         # 校验大小一致
# 4) 全部迁完、观察一周后，才可考虑撤掉 LVM-thin（保留 pvmove 选择权）
```

### B.4 ZFS 池的日常（未来的你用）

```bash
zpool status -v                    # 看 mirror 两腿、错误计数（巡检第一眼）
zpool list -o name,size,alloc,free,frag,cap
zfs list -o name,used,avail,mountpoint
# 调优（稳态后）：
zfs set compression=lz4 tank       # 通用稳妥
zfs set atime=off tank             # 减写放大
zpool set autotrim=on tank         # SSD 必开
# 快照文化（LVM 没有的）：
zfs snapshot -r tank@$(date +%F)
zfs list -t snapshot | tail
```

### B.5 顺带的备份思路（单盘期间尤其重要）

- `vzdump` 每周全量到 `local`（dir, 84G 可用，放得下 8 个容器逻辑 ~200G / thin 实占 ~32G，约 2-3 个全量轮转）：
  Datacenter → Backup → Add: mode snapshot, storage local, schedule 如 `sun 03:00`。
- 重要的两个工作目录（`/mnt/shared-projects`）建议 git/rsync 出机外。
- 探查脚本同款思路做巡检：`bash tools/pve_probe.sh` 留档对比。
