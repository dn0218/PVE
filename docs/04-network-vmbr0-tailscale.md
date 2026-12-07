# 04 · 网络：vmbr0 单网桥 + Tailscale 组网

## A. as-built：物理/桥接层（实测 /etc/network/interfaces 原文）

```conf
auto lo
iface lo inet loopback

iface nic0 inet manual          # Realtek RTL8111 板载千兆

auto vmbr0
iface vmbr0 inet static
	address 192.168.100.65/24
	gateway 192.168.100.1
	bridge-ports nic0
	bridge-stp off
	bridge-fd 0

iface nic1 inet manual          # 预留（当前无 second port line）
```

网络位图（实测 bridge link + ip -br a）：

```
192.168.100.0/24  (LAN, GW .1)
├─ .65  vmbr0 = pve1 宿主机管理 IP
├─ .67  CT100 pve-admin (stopped)
├─ .68  CT101 pve-coder        ── Tailscale 100.92.122.95
├─ .69  CT102 kl-restaurant-bots (+.75 别名)
├─ .70  CT103 MT5-bot (stopped)
├─ .71  CT104 openwebui (stopped)
├─ .73  CT106 InvestClaw
├─ .83  CT107 Myprofile
└─ .84+ 预留给新容器
Tailscale 100.x:
├─ pve1         100.122.197.44（宿主机）
├─ pve-coder    100.92.122.95
├─ desktop-n2hrinf-home  100.103.96.56 (Windows, 直连 192.168.100.30:41641)
├─ laptop-eabtpqhm      100.83.34.89 (Windows, 直连)
└─ mt5-bot      100.116.13.72 (offline 4d)
```

### A.1 DNS 的一个实现细节

宿主机 `/etc/resolv.conf` 被 Tailscale 接管（MagicDNS 开启）：

```
nameserver 100.100.100.100
search tailfc12b3.ts.net local
```

这是 tailscaled 的标准行为（`tailscale up --accept-dns=true`）。如果不想要，`tailscale up --accept-dns=false`。

## B. as-built：Tailscale 组网（本部署的 overlay 主体）

当前部署 **没有 WireGuard 原生配置**（宿主机 `/etc/wireguard/` 为空、`wg-quick@` 未 enable；各容器无 wg）。
组网全部由 Tailscale 完成（底层同样是 WireGuard，但密钥/对等点由协调服务器管理）：

| 节点 | TS IP | 角色 |
|---|---|---|
| pve1（宿主机） | 100.122.197.44 | subnet router（advertise-routes 已配） |
| pve-coder（CT101） | 100.92.122.95 | 独立节点（agent 工作容器） |
| desktop / laptop | 100.103.96.56 / 100.83.34.89 | 客户端 |
| mt5-bot | 100.116.13.72 | 离线 4 天（容器 stopped，与 CT103 stopped 吻合） |

安装（当时流程，可复现）：

```bash
# 宿主机（Debian trixie）
curl -fsSL https://pkgs.tailscale.com/stable/debian/repo...   # 或按官网指引
apt install tailscale
tailscale up --accept-dns=true
# 宿主机做子网路由器（让外面的 TS 客户端直接访问 192.168.100.0/24）：
tailscale up --advertise-routes=192.168.100.0/24 --accept-dns=true
# 然后在 Tailscale 管理台勾选 approve 该路由
```

### B.1 ⚠️ 已知问题：子网路由不生效（实测 health check 原文）

```
# Health check:
#     - Subnet routing is enabled, but IP forwarding is disabled.
```

宿主机广播了 192.168.100.0/24，但**内核 IP 转发未开**，报文到宿主机就丢了。修复：

```bash
# 修复（幂等）：
sysctl -w net.ipv4.ip_forward=1
echo 'net.ipv4.ip_forward=1' > /etc/sysctl.d/99-tailscale.conf
sysctl --system
tailscale status | grep -i health   # 复查
# 验证：外部 TS 客户端 ping 192.168.100.68（CT101 LAN IP）应通
```

> 注：PVE 自身的 vmbr0 不需要 ip_forward 也能给容器用；这条只影响「TS 外部客户端 → LAN 直达」。

### B.2 装在 LXC 里的 Tailscale（pve-coder 同款）

容器内 Tailscale 需要 tun 设备透传（已配 `dev0: /dev/net/tun`）。装法：

```bash
# 容器内（Ubuntu）
curl -fsSL https://tailscale.com/install.sh | sh
tailscale up --accept-dns=false    # 容器内建议关 DNS 接管，避免覆盖容器 resolv.conf
```

> 实测提示：CT101 health check 有一条 `Some peers are advertising routes but --accept-routes is false`——
> 意思是 pve-coder 没有接受 pve1 的子网路由（容器本来就在 LAN 内，不需要 accept-routes，可忽略）。

## C. Roadmap：WireGuard 原生部署（规划，未实施）

> 场景：若未来想脱离 Tailscale 协调服务器、点对点直连（或对延迟敏感），加原生 WireGuard 层。
> 本机当前**未部署任何 wg 接口**（`wg show` 空、无 conf、无 systemd unit）。

宿主机侧（规划命令，供未来照做）：

```bash
apt install wireguard
umask 077
wg genkey | tee /etc/wireguard/pve1.key | wg pubkey > /etc/wireguard/pve1.pub
# 手写 /etc/wireguard/wg0.conf（私钥只存这文件，权限 600；公钥交换给 peer）
cat > /etc/wireguard/wg0.conf <<'EOF'
[Interface]
Address = 10.10.10.1/24
ListenPort = 51820
PrivateKey = <pve1 私钥>

[Peer]                      # 每个客户端一段
PublicKey = <peer 公钥>
AllowedIPs = 10.10.10.2/32
EOF
systemctl enable --now wg-quick@wg0
```

LXC 容器内同样需要 `dev0: /dev/net/tun`（pve-coder/MT5-bot 已预留）。
密钥管理纪律：私钥永不入 git；文档只出现公钥与端口。
