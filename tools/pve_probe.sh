#!/usr/bin/env bash
# =============================================================================
# pve_probe.sh — Proxmox VE 宿主机只读审计脚本
# 目标   : 在 PVE1 (bare-metal) 上以 root 执行
# 产物   : 单个文本文件（默认 /root/pve_audit_pve1.txt）
# 覆盖   : 主机/版本、集群、CPU/内存、磁盘、SMART、ZFS 镜像池、
#           PVE storage、LXC 容器、QEMU VM、网络/网桥、
#           WireGuard / Tailscale（宿主机 + 每个运行中的 LXC）、引导/内核
# 安全性 : 纯只读；绝不输出私钥（不 cat /etc/wireguard/*.conf、不碰
#           /etc/pve/priv/*，wg show 只含公钥）；结尾统一脱敏；
#           只覆写自己的输出文件 → 可重复执行（幂等）。
# 用法   : bash pve_probe.sh                 # -> /root/pve_audit_pve1.txt
#          bash pve_probe.sh /tmp/report.txt # 自定义输出路径
# =============================================================================
set -u
OUT="${1:-/root/pve_audit_pve1.txt}"

# ---- 环境闸门：必须在 PVE 宿主机上以 root 运行 ----
if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: 请在 PVE 宿主机上以 root 运行本脚本" >&2
  exit 1
fi
if ! command -v pct >/dev/null 2>&1; then
  echo "ERROR: 找不到 pct —— 你似乎不在 PVE 宿主机上（当前主机: $(hostname)）" >&2
  exit 1
fi
umask 077   # 报告含内网/隧道 IP，落盘权限 600，上传前再人工复核

# ---- 小节执行器：标题 + 有超时、有输出上限、工具缺失不中断 ----
sec() {
  local t="$1"; shift
  {
    echo; echo "### $t"
    timeout 25 bash -c "$*" 2>&1 | head -c 12000
    echo
  } >> "$OUT"
}

# ---- 报告头（每次运行覆写 → 幂等）----
{
  echo "===== PVE HOST AUDIT REPORT ====="
  echo "generated : $(date -Is)"
  echo "hostname  : $(hostname)"
  echo "kernel    : $(uname -r)"
  echo "arch      : $(uname -m)"
  echo "virt      : $(systemd-detect-virt 2>/dev/null || echo unknown)  (bare-metal 应为 none)"
} > "$OUT"

# ---- 1. 主机与 PVE 版本 ----
sec "OS / PVE version" "cat /etc/os-release; pveversion"
sec "Uptime & load" "uptime"
sec "Cluster status" "pvecm status 2>/dev/null || echo 'standalone node (未组集群)'"
sec "Cluster config (corosync)" "test -f /etc/pve/corosync.conf && cat /etc/pve/corosync.conf || echo none"
sec "PVE nodes known" "ls -1 /etc/pve/nodes 2>/dev/null"

# ---- 2. 硬件 ----
sec "CPU" "lscpu | sed -n '1,25p'"
sec "Memory" "free -h; echo; dmidecode -t memory 2>/dev/null | grep -E 'Size|Type:|Speed|Locator' | head -40"
sec "Board / chassis" "dmidecode -t system 2>/dev/null | grep -E 'Manufacturer|Product|Serial' | head -6"
sec "PCI (network/storage controllers)" "lspci 2>/dev/null | grep -Ei 'ethernet|sata|sas|nvme|raid|controller' | head -20"

# ---- 3. 磁盘与 SMART ----
sec "Block devices" "lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINT,SERIAL"
sec "Disk by-id (稳定路径/序列号)" "ls -l /dev/disk/by-id/ 2>/dev/null | grep -v ' part' | head -40"
{
  echo; echo "### SMART health per disk"
  if command -v smartctl >/dev/null 2>&1; then
    for d in $(ls -1 /dev/disk/by-id/ 2>/dev/null | grep -v part | head -12); do
      echo "--- $d"
      timeout 20 smartctl -H -i "/dev/disk/by-id/$d" 2>&1 \
        | grep -Ei 'result|overall|model|capacity|serial|rotation|firmware' | head -8
    done
  else
    echo "(smartctl 未安装: apt install smartmontools)"
  fi
} >> "$OUT"

# ---- 4. ZFS ----
sec "ZFS pools" "zpool list 2>&1"
sec "ZFS pool status (镜像成员 / 错误 / bootfs)" "zpool status -v 2>&1 | sed -n '1,120p'"
sec "ZFS pool props" "zpool get bootfs,autoexpand,autotrim -H 2>&1"
sec "ZFS datasets" "zfs list -o name,type,avail,used,mountpoint 2>&1 | head -40"
{
  echo; echo "### ZFS snapshots (计数 + 前15个)"
  timeout 25 bash -c "zfs list -t snapshot -H -o name,used 2>&1 | tee /tmp/.zs.\$\$ | wc -l; head -15 /tmp/.zs.\$\$; rm -f /tmp/.zs.\$\$"
} >> "$OUT"

# ---- 5. PVE 存储 / 容器 / VM ----
sec "PVE storage.cfg" "cat /etc/pve/storage.cfg 2>&1"
sec "PVE storage status" "pvesm status 2>&1"
sec "LXC containers" "pct list 2>&1"
sec "LXC configs" "for f in /etc/pve/lxc/*.conf; do [ -f \"\$f\" ] && { echo \"--- \$f\"; cat \"\$f\"; }; done"
sec "QEMU VMs" "qm list 2>&1"
sec "VM configs" "for f in /etc/pve/qemu-server/*.conf; do [ -f \"\$f\" ] && { echo \"--- \$f\"; cat \"\$f\"; }; done"

# ---- 6. 网络 ----
sec "Network interfaces" "ip -br a; echo; ip r"
sec "/etc/network/interfaces (网桥/bond 定义)" "cat /etc/network/interfaces 2>&1; echo '--- .new:'; cat /etc/network/interfaces.new 2>&1"
sec "Bridge members" "bridge link 2>&1 | head -30"
sec "DNS & hosts" "cat /etc/resolv.conf 2>&1; echo; head -20 /etc/hosts"

# ---- 7. 引导与内核 ----
sec "Boot / bootloader" "proxmox-boot-tool status 2>&1; echo '--- /boot:'; ls -1 /boot 2>/dev/null | head -15; echo '--- kernels:'; ls -1 /boot/vmlinuz-* 2>/dev/null | tail -5; echo '--- efibootmgr:'; efibootmgr 2>/dev/null | head -12"
sec "APT sources (订阅源选择)" "grep -v '^#' /etc/apt/sources.list 2>/dev/null | head -15; echo '--- list.d:'; grep -H . /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources 2>/dev/null | head -20"

# ---- 8. WireGuard（宿主机侧；只看 wg show，绝不读 conf）----
sec "WireGuard (host)" "command -v wg && wg show 2>&1; echo '--- wg-quick units:'; systemctl list-unit-files 'wg-quick@*' --no-legend 2>/dev/null; echo '--- /etc/wireguard (仅文件名):'; ls -1 /etc/wireguard 2>/dev/null"

# ---- 9. Tailscale（宿主机侧）----
sec "Tailscale (host)" "command -v tailscale && { tailscale status 2>&1 | head -25; echo '--- tailscale ip:'; tailscale ip 2>&1; }; systemctl is-active tailscaled 2>&1"

# ---- 10. 每个运行中的 LXC 内部的 WG / Tailscale ----
{
  echo; echo "### WireGuard / Tailscale inside each LXC"
  for vmid in $(pct list 2>/dev/null | tail -n +2 | awk '{print $1}'); do
    st=$(pct status "$vmid" 2>/dev/null | awk -F': *' '{print $2}')
    name=$(pct config "$vmid" 2>/dev/null | awk -F': *' '/^hostname/{print $2}')
    echo "--- CT $vmid (${name:-?}, $st)"
    if [ "$st" = "running" ]; then
      timeout 20 pct exec "$vmid" -- sh -c \
        'echo "hostname: $(hostname)"; ip -br a | head -6; command -v wg >/dev/null && wg show 2>&1 || echo "wg: not installed"; command -v tailscale >/dev/null && tailscale status 2>&1 | head -8 || echo "tailscale: not installed"' 2>&1
    else
      echo "(未运行，跳过 exec)"
    fi
  done
} >> "$OUT"

# ---- 脱敏（防御性二次兜底）----
sed -i -E \
  -e 's/(private[_ -]?key[^=]*=)[[:space:]]*.*/\1 <REDACTED>/I' \
  -e 's/(password[^=]*=)[[:space:]]*.*/\1 <REDACTED>/I' \
  "$OUT" 2>/dev/null || true

# ---- 报告尾 ----
{
  echo
  echo "===== END OF REPORT ====="
  echo "bytes : $(wc -c < "$OUT")"
  echo "回传  : pct push \$(pct list | grep -w pve-coder | awk '{print \$1}') $OUT $OUT"
} >> "$OUT"

echo "完成 -> $OUT ($(wc -c < "$OUT") bytes)"
