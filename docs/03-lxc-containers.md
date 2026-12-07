# 03 · LXC 容器（as-built）

## 1. 容器总览（pct list 实测 2026-12-07）

| VMID | Name | 状态 | vCPU | RAM | Swap | Rootfs | IP (vmbr0) | 特殊配置 |
|---|---|---|---|---|---|---|---|---|
| 100 | pve-admin | stopped | 1 | 1G | 512M | 12G | 192.168.100.67 | onboot=1 |
| 101 | **pve-coder** | **running** | 6 | 4G | 2G | 26G | 192.168.100.68 | nesting/keyctl, **dev0=/dev/net/tun, mp0=shared-projects, Tailscale** |
| 102 | kl-restaurant-bots | **running** | 2 | 2G | 1G | 22G | 192.168.100.69 (+.75 别名) | mp0=shared-projects |
| 103 | MT5-bot | stopped | 2 | 2G | 1G | 22G | 192.168.100.70 | dev0=/dev/net/tun, TS 主机名 mt5-bot（离线 4d） |
| 104 | openwebui | stopped | 2 | 2G | 2G | 22G | 192.168.100.71 | — |
| 105 | nginx-proxy | stopped | 2 | 2G | ? | 22G | 截断* | — |
| 106 | **InvestClaw** | **running** | 2 | 2G | ? | 62G | 192.168.100.73 | — |
| 107 | Myprofile | **running** | 2 | 2G | ? | 12G | 192.168.100.83 | — |

\* 审计报告 12000 字节截断，105 的 net0 未采到；在宿主机 `pct config 105` 即可补齐（106/107 的 swap 同理）。107 的运行时 IP 实测为 192.168.100.83（见报告 exec 段）。

创建方式：全部为 [community-scripts/ProxmoxVE](https://github.com/community-scripts/ProxmoxVE) 的 Ubuntu LXC 脚本创建（每份 conf 头部有该脚本 banner），模板 Ubuntu + timezone Asia/Kuala_Lumpur。

## 2. 通用模板（新容器照此配）

以 pve-coder（101）为参考——一台能跑 Docker/agent 的标准工作容器：

```bash
# 模板下载（宿主机）
pveam update && pveam available --section system
pveam download local debian-13-standard_13.x_amd64.tar.zst   # 或 ubuntu 模板

# 创建（unprivileged + nesting/keyctl 是跑 systemd/docker 的底线）
pct create 108 local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst \
  --hostname new-ct --cores 2 --memory 2048 --swap 1024 \
  --net0 name=eth0,bridge=vmbr0,ip=192.168.100.84/24,gw=192.168.100.1 \
  --rootfs local-lvm:vm-108-disk-0,size=22G \
  --unprivileged 1 --features nesting=1,keyctl=1 \
  --timezone Asia/Kuala_Lumpur --onboot 1 --start 1

# 需要 VPN/Tailscale 的容器（如 101/103）加 tun 设备透传：
pct set 108 --dev0 /dev/net/tun

# 共享目录（bind mount，101/102 同款）：
pct set 108 --mp0 /mnt/shared-projects,mp=/mnt/shared-projects
```

## 3. 关键设计决策（为什么这么配）

- **全 unprivileged**：LXC 默认路径，安全性最好，跨容器共享目录用 mp0 bind-mount 实现，不需要特权容器。
- **nesting=1,keyctl=1**：容器内跑 systemd 服务与 Docker（pve-coder 里跑 Claude Code / cptr 等 agent 工具链必备）。
- **dev0=/dev/net/tun**：pve-coder 要自建 Tailscale（见 04 网络篇）；MT5-bot 同样留了 tun。
- **onboot=1 全体**：宿主机重启后自动拉起（运维要的就是无人在场恢复）。
- **静态 IP 段规划**：`.65` 宿主机、`.67-.83` 容器，新增往 `.84+` 排，永不与网关 `.1` 及 DHCP 池冲突（网关侧 DHCP 范围请自行确认，避开即可）。

## 4. 生命周期速查

```bash
pct start/stop/reboot <vmid>      # 开关机
pct enter <vmid>                  # 直接进容器 shell
pct exec <vmid> -- <cmd>          # 免进入执行命令（探查脚本同款手段）
pct push <vmid> <src> <dst>       # 宿主机 → 容器 推文件
pct pull <vmid> <src> <dst>       # 容器 → 宿主机 拉文件
pct config <vmid>                 # 查看完整配置
pct resize <vmid> rootfs +8G      # 在线扩容（lvm-thin 的日常福利）
```
