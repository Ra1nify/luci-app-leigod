# 透明代理共存原理与多核心兼容性说明

本文档基于 OpenWrt 22.03–25.12（`fw4` / `nftables`）与 `acc-gw` 实机防火墙规则分析，说明 `luci-app-leigod` 与常见路由器代理插件（Mihomo / sing-box / Xray / V2Ray / dae）的兼容条件。

---

## 一、Leigod 核心的流量拦截与标记机制

`acc-gw` 运行时固定使用以下 Netfilter 标记与路由表：

1. **TPROXY 模式（默认，推荐）**
   - `iptables-nft` 后端：在 `mangle` / `nat` / `filter` 表挂载自定义链 **`GAMEACC`**，使用 `TPROXY --tproxy-mark 0x99` 配合 **`table 99`**（`ip rule add fwmark 0x99 pref 99 lookup 99`）把指定 LAN 设备命中白名单/目标特征的流量导流至本地 `acc-gw`，由 `acc-gw` 封装后直连雷神国内外 BGP 中转节点（默认 SOCKS5-like `5438` 端口）。
   - 原生 `nftables` 后端：创建 **`table inet tproxy_table`**，同样打 **`meta mark 0x99`**。
2. **TUN 模式**
   - 按设备类别创建虚拟网卡 `tun_Phone`（`0x101` / `table 101`）、`tun_PC`（`0x102` / `table 102`）、`tun_Game`（`0x103` / `table 103`）、`tun_Unknown`（`0x104` / `table 104`）、`tun_Handheld`（`0x105` / `table 105`）。

---

## 二、常见代理核心兼容性总览

| 代理前端 / 核心 | 底层框架与常见 Mark | 与 Leigod 标记数值冲突？ | 是否自动跳过 `0x99`/`0x102`？ | 兼容结论与建议方案 |
| :--- | :--- | :--- | :--- | :--- |
| **Nikki（Mihomo）** | `nftables`（`table inet nikki`），`0x80` / `0x81` | **无冲突** | **支持配置**（`nikki.proxy.bypass_fwmark`） | **最佳共存**：将 `0x99` 与 `0x102` 加入 `nikki.proxy.bypass_fwmark`，实机可见 `dstnat`/`mangle` 成功放行；注意避免游戏设备被 `lan_dns_hijack` 强制返回 Fake-IP。 |
| **OpenClash（Mihomo）** | `nftables` / `iptables-nft`，常见 `0x162` | **无冲突** | **默认不跳过** | **条件兼容**：在 OpenClash「局域网访问控制」绕过游戏设备，或通过自定义防火墙脚本对 `meta mark { 0x99, 0x102 }` `return`。 |
| **HomeProxy（sing-box）** | `nftables`（`table inet homeproxy`），TPROXY 或 `auto_redirect` TUN | **无冲突** | **默认不跳过** | **条件兼容（推荐按设备分流）**：HomeProxy 无原生 `bypass_fwmark` 开关，应在「访问控制」中把需要雷神加速的终端加入**直连/绕过代理列表**，并保留国内 IP 直连，防止劫持 `acc-gw` 出站或下发 Fake-IP。 |
| **Passwall / Passwall2（Xray / sing-box）** | `nftables`（fw4）TPROXY / REDIRECT，常见 `0x1` / `0xff` | **无冲突** | **默认不跳过** | **条件兼容（推荐按设备分流）**：在「访问控制（ACL）」为游戏设备设置“不代理 / 直连”，防止 TCP/UDP `TPROXY` 与 DNS Hijack 相互覆盖；同路由其他设备正常走 Xray/sing-box。 |
| **SSR Plus+（Xray / V2Ray）** | `nftables` / `iptables-nft` | **无冲突** | **默认不跳过** | **条件兼容**：通过“局域网黑名单/不走代理设备”排除游戏主机/PC。 |
| **dae / daed（eBPF）** | 内核 TC / Socket eBPF（优先级早于或绕开 Netfilter） | — | **不识别 Netfilter mark** | **需显式规则排除**：因为 eBPF 不看 `nftables` mark，必须在 dae 路由规则中显式匹配游戏设备 `sip`/`mac` 并设为 `direct`。 |

---

## 三、通用共存黄金法则

1. **分设备分流优先（最稳定，全核心通用）**：在代理插件的局域网 ACL 中，把 PS5 / Xbox / Switch / 正在开雷神的 PC 设为**绕过代理（直连）**，其余设备继续正常科学上网；两者零交叉，完全不会互相抢 UDP 或污染 DNS。
2. **避免同设备双 TPROXY + Fake-IP**：只要同一台机器同时启用了代理的 `Fake-IP DNS` 和 `UDP TPROXY`，游戏域名解析会变成 `198.18.0.0/15` 假 IP，导致 `acc-gw` 的 Geo/IP 白名单规则失效。
3. **路由器本机出站不要代理国内 IP**：`acc-gw` 连接的雷神入口节点均为国内 BGP IP（如电信/联通/BGP 专线），只要代理核心开启了“绕过中国大陆 IP”，`acc-gw` 到节点 `:5438` 的隧道流量就不会回环进科学代理。
