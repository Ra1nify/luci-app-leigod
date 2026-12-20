# luci-app-leigod

OpenWrt 22.03–25.12（`fw4` / `nftables`，`APK` 与 `opkg`）LuCI2 管理应用，对接雷神路由器加速引擎（`acc-gw.router`）。不支持 `fw3` / `iptables-legacy`。

## 截图

截图已脱敏。

<img src="docs/screenshots/overview.png" width="900" alt="概览">

<img src="docs/screenshots/mode.png" width="900" alt="模式">

<img src="docs/screenshots/devices.png" width="900" alt="设备">

<img src="docs/screenshots/settings.png" width="900" alt="设置">

## 功能

| 功能 | 说明 |
| :--- | :--- |
| 概览与控制 | 加速启停、计时暂停/恢复、核心状态、剩余时长（秒） |
| 模式与引擎 | 模拟模式（PC 账号）/伴侣模式（手机 App）、官方核心/OSS 核心、TPROXY / TUN 数据面 |
| 游戏库与线路 | 8300+ 游戏、区服筛选、路由器 ping 测速、游戏预设、累计加速时长 |
| 设备预设 | DHCP/MAC 发现局域网设备、预设保存与切换 |
| 空闲与启动守护 | 两段式空闲停机（先警告后停止）、启动守卫、残留规则清理 |
| 分流与回退 | `smart` / `geoip` / `global`、内置白名单、`hosts=` 处理、自定义加速/绕行域名、TCP 阻断回退 |
| 依赖与日志 | 三层依赖/驱动检查、运行日志查看 |

附带：Nikki 绕行 `fwmark 0x99`；崩溃循环退避；官方核心包 SHA-256 对照 `manifest.sha256` 校验（`core-installer.sh`）。

## 架构

- **前端**：纯 LuCI2 客户端 JavaScript（`overview.js`、`mode.js`、`devices.js`、`settings.js`、`deps.js`、`logs.js`）；无 Lua / `luci-compat` 依赖。
- **PC 模式客户端**（`/usr/lib/leigod/client.uc`）：纯 `ucode`，二维码登录、计时暂停/恢复、目录/线路查询；PC 与手机凭据分开保存。
- **配置同步**（`/usr/lib/leigod/common.sh`）：统一写 `/etc/config/leigod`、`acc_firewall.ini`、核心 JSON 配置。
- **看门狗**（`/usr/lib/leigod/watchdog.sh`）：监督所选核心；官方 `acc` procd 路径禁用。
- **仅 fw4**：全程 `nftables`；TPROXY（`iptables-nft` / 原生 nftables）或可选 TUN；无 `iptables-legacy`。

## 依赖模型（三层）

### 第一层：APK 硬依赖（用户态，避 vermagic）

声明于 `Makefile`（`LUCI_DEPENDS`）与 `build_apk.py`（`.PKGINFO`）：

```
luci-base rpcd curl libpcap1 ip-full conntrack ucode
```

### 第二层：固件构建期驱动（OpenWrt 25.12 `defconfig`）

内核模块（`kmod-*`）绑定内核 `vermagic`，固件构建时选入：

- **TPROXY（`iptables-nft`，默认）**：`iptables-nft`、`iptables-mod-tproxy`、`kmod-ipt-tproxy`、`kmod-nft-tproxy`、`kmod-nft-compat`、`ipset`、`kmod-ipt-ipset`
- **TPROXY（原生 `nftables`）**：`kmod-nft-tproxy`、`kmod-nft-socket`、`nftables-json`
- **TUN**：`kmod-tun`、`ip-full`、`iptables-nft`、`ipset`、`kmod-ipt-ipset`、`kmod-ipt-nat`
- **手机 App 发现**：`luci-app-upnp`、`miniupnpd-nftables`

不要求、不探测 `iptables-legacy`。

### 第三层：运行期能力校验

`/usr/lib/leigod/deps-check.sh` 经 `/sys/module`、`modprobe`、`/proc/config.gz` 校验内核模块；能力缺失时阻止切到对应模式。

## Nikki / Mihomo 共存

- TPROXY 模式下加速流量标记 `fwmark 0x99`（表 `99` 或 `100`，`pref 99`）；Nikki 使用 `0x80` / `0x81`（`mask 0xff`，`pref 1024` / `1025`），不冲突。
- 将 `0x99` 加入 Nikki `bypass_fwmark`（`uci add_list nikki.proxy.bypass_fwmark='0x99'`）；在 Nikki 规则中直连 `route-turn.xxghh.biz`、`*.xxghh.biz`、`*.leigod.com`、`*.leigod.cn`、`*.leigodtech.com`、`*.nn.com`、`119.3.40.126`。

## 构建包（无需 SDK）

```sh
# OpenWrt 25.12+（APK v2）
python3 build_apk.py --format apk

# OpenWrt 22.03-24.10 fw4（opkg IPK）
python3 build_apk.py --format ipk

# 两种格式
python3 build_apk.py --format both
```

部署到 OpenWrt 25.12（`apk`）：

```sh
scp dist/luci-app-leigod_2.5.5_noarch.apk root@<router-ip>:/tmp/
ssh root@<router-ip> 'apk add --allow-untrusted /tmp/luci-app-leigod_2.5.5_noarch.apk'
```

部署到 OpenWrt 22.03–24.10 `fw4`（`opkg`）：

```sh
scp dist/luci-app-leigod_2.5.5-1_all.ipk root@<router-ip>:/tmp/
ssh root@<router-ip> 'opkg install /tmp/luci-app-leigod_2.5.5-1_all.ipk'
```

本地专用官方核心配套包（`dist/private/`，已 gitignore，不外发）：

```sh
python3 build_apk.py --build-core-apk --core-arch arm64
```

## 许可证

Apache License 2.0。见 [LICENSE](LICENSE)。
