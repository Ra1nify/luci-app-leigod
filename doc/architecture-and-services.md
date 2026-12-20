# 架构、服务进程与双模式说明（v2.3.3）

本文档说明 `luci-app-leigod` 在 OpenWrt 22.03–25.12（`fw4` / `nftables`）上的服务进程架构、多账号与预设体系、MAC 主键动态 IP 映射与热追踪，以及 **Companion Mode（伴侣模式）** 与 **Emulate Mode（模拟模式）** 的边界设计。

---

## 一、核心服务进程架构

插件通过唯一启动入口 `/etc/init.d/leigod`（`START=99`）托管守护链，不再使用官方自带的 `/etc/init.d/acc` 影子服务（安装及启动时自动禁用 legacy `/etc/init.d/acc`）：

```text
/etc/init.d/leigod (START=99)
  └─ /usr/lib/leigod/watchdog.sh (单实例看门狗，每 10s 巡检一次)
       ├─ acc-gw.router.<arch> -r daemon -m <tproxy|tun> -p 5588 [-l <lan_ip>]
       │    ├─ -r web (监听 TCP 5588 控制接口 + UDP 6066 局域网发现)
       │    └─ -r acc (存在活跃加速任务时动态拉起的加速工作进程)
       └─ acc_upgrade_monitor -r upgrade (仅当存在该辅助组件时拉起)
```

### 看门狗（`watchdog.sh`）职责
1. **崩溃熔断与规则自愈**：若 `acc-gw` 在 120s 内异常重启 ≥ 5 次，触发指数退避（15s–300s）并调用 `leigod_clean_rules full`，防止残留规则把局域网变成断网黑洞。
2. **TUN 链路修复（`_check_tun_linkup`）**：在 OpenWrt 25.12 上 `acc-gw` 创建 `tun_PC` 等虚拟网卡后常处于 `down` 且缺少策略路由，看门狗自动补齐 `10.10.x.1/30`、`UP` 状态与 `fwmark 0x101..0x105 -> table 101..105`。
3. **Qualcomm NSS 加速驱逐（`_check_nss_flush`）**：当设备新加入加速集合且系统加载了 `ecm` 模块时，自动执行 `conntrack -D` 驱逐旧直连连接，确保新连接立即切入加速路径。
4. **空闲残留回收（`_check_idle_residual`）**：当确认无活跃加速 worker 连续超过 20s，自动清理孤立 `tun_*`、空 `ipset` 和残留策略路由。
5. **无流量自动停止（`_check_idle_traffic_autostop`）**：开启 `idle_stop` 后，按隧道字节速率判定空闲（阈值 `6400 B/s`，高于 EA/Steam 等平台后台流量速率），超过设定时长无游戏流量则自动停止加速并暂停计时。启动守卫（`_check_start_guard`）同理：以单 tick 速率或累计 512KiB 判定游戏已启动，超时未启动则停机并暂停计时。
6. **设备预设 MAC→IP 热同步（`sync_active_devices`）**：模拟模式加速运行期间，每 ~20s 按活跃设备预设中的 MAC 地址复核实时 ARP / DHCP 租约；一旦离线设备上线或 DHCP 改派新 IP，直接向活跃 `target_*` `ipset` / `inet tproxy_table target_src_ips_` 热注入新 IP 并驱逐旧 conntrack。

---

## 二、页面职责与常用操作分工

| 页签 | 路径 | 核心职责 |
| :--- | :--- | :--- |
| **概览（Overview）** | `admin/services/leigod/overview` | 纯文本指示服务模式与数据面；模拟模式激活前可切游戏预设/设备预设、一键启停加速与计时，激活中锁定为只读；伴侣模式隔离账号与加速控件，仅展示绑定/发现/手机端状态及服务开关；精简版隧道出口回调（隐藏具体 IP）。 |
| **模式（Mode）** | `admin/services/leigod/mode` | 一键反转控制模式（伴侣 ↔ 模拟）；单下拉切换 3 种透明代理数据面（`TPROXY iptables-nft` / `TPROXY Native nftables` / `TUN`）并附对比 Tip；模拟模式下支持多账号实例管理（独立 `hardware_id` + `/client/pause/status` 鉴权 Ping 探活，失效打 `[无效]`/`[INVALID]` 前缀）与游戏预设增删改查。 |
| **设备（Devices）** | `admin/services/leigod/devices` | 管理全局设备预设（增删改、切换激活、手动添加自定义离线 MAC）；3 列精简设备表（勾选 / 设备名称 / MAC），MAC 为唯一主键。 |
| **设置（Settings）** | `admin/services/leigod/settings` | 开机自启、自动恢复/暂停计时、无流量自动停止与超时分钟数、NSS Conntrack 驱逐、日志级别。 |
| **依赖（Dependencies）** | `admin/services/leigod/deps` | 表格化展示模式就绪与驱动检查、Layer 1 用户态工具、Layer 2 内核驱动、Layer 3 发现与 Proxy 共存诊断，以及统一的核心管理与故障维护（核心安装/重装/卸载 + 清理残留规则）。 |
| **日志（Logs）** | `admin/services/leigod/logs` | 实时查看/过滤 Watchdog/引擎/`logread` 日志，并在第二张卡片展示完整隧道出口节点 IP:Port、备选节点池及近期加速目标 IP 与域名明细。 |

---

## 三、双控制模式与多预设机制

| 维度 | Companion Mode（伴侣模式，默认） | Emulate Mode（模拟模式） |
| :--- | :--- | :--- |
| **控制入口** | 手机端雷神 App 通过 LAN 发现（UDP 6066）与控制端口（TCP 5588）下发加速 | 路由器 LuCI 直接以官方 Windows 协议登录并驱动本地 `acc-gw` |
| **凭证存储** | 路由器绑定状态存于 `/etc/config/accelerator` | 多账号实例与独立 `hardware_id`、游戏预设、设备预设统一存于 `/etc/leigod/session.json` |
| **预设与离线设备** | 空闲时可在概览切换设备预设（激活中只读） | 启动加速严格读取当前激活的 **游戏预设 + 设备预设**；预设线路失效自动回退为 `Auto`；设备按 MAC 4 级解析 IP（ARP → DHCP 租约 → UCI 静态租约 → 历史 `last_ip`），离线照常加速并热追踪 |
| **模式切换影响** | 两套凭证独立保存，互不覆盖 | 在「模式」页一键反转切换，切换回伴侣模式时自动停掉活跃模拟加速（按设置决定是否暂停计时）并保活 5588/6066 |
