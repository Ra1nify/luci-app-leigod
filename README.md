# luci-app-leigod

OpenWrt 22.03–25.12 (`fw4` / `nftables`, `APK` and `opkg`) LuCI2 management application for the Leigod router game acceleration engine (`acc-gw.router`). Legacy `fw3` / `iptables-legacy` firmware is intentionally unsupported.

## Architecture

- **Frontend**: Pure LuCI2 client-side JavaScript (`overview.js`, `mode.js`, `devices.js`, `settings.js`, `deps.js`, `logs.js`) with monochrome inline SVG icons and compiled `.lmo` Chinese translations; zero Lua / `luci-compat` dependency.
- **Native PC-Mode Client & Mobile Coexistence (`/usr/lib/leigod/client.uc`)**: Pure OpenWrt `ucode` client implementing Windows-client QR login (`micro_qrcode`), timer pause/resume, 8,300+ PC game & server catalog search, line listing + router-side ICMP ping probe, 1-click quick-launch favorites, and seamless switching between **LuCI PC Direct Mode** and **Mobile Companion App Mode** while preserving both credential sets.
- **Single Source of Truth Config Sync (`/usr/lib/leigod/common.sh`)**: Atomically synchronizes mode and firewall backend across `/etc/config/leigod`, `/etc/config/accelerator` (bootstrapped with official `release` schema without overwriting bind tokens), `/etc/config/acc_firewall.ini`, and `/tmp/acc/acc_core_conf.json`. Never writes the placeholder IP `10.20.30.40`.
- **Single Watchdog (`/etc/init.d/leigod` -> `/usr/lib/leigod/watchdog.sh`)**: Disables the official `procd` `/etc/init.d/acc` shadow path, supervises `acc-gw.router.<arch>` and `acc_upgrade_monitor` via `/proc/*/cmdline`, handles crash-loop exponential backoff (up to 300s) with LAN-protecting rule cleanup, respects `/tmp/acc/upgrade_flag`, performs debounced idle residual cleanup (`target_*`/`direct_*` ipsets, policy rules `0x101..0x105`, tables `101..105`, orphan `tun_*`), and evicts pre-existing NSS/conntrack flows (`conntrack -D -s/-d <ip>`) when a client enters acceleration.
- **fw4 Adaptation**: Runs strictly on `fw4`/`nftables` without `iptables-legacy`. Supports `TPROXY` via `iptables-nft` (default) or native `NftableMgr` (`backend=nftables`), plus optional `TUN` mode (forces `backend=iptables`). Automatically opens LAN `TCP 5588` / `UDP 6066` in UCI firewall and installs `/etc/hotplug.d/firewall/99-leigod` (30s debounce).
- **Embedded Core Installer (`/usr/lib/leigod/core-installer.sh`)**: Fetches only the proprietary `acc-bundle-<arch>.tar.gz` from official CDN (or local offline cache `/etc/leigod/cache/`) with mandatory SHA-256 verification against `/usr/share/leigod/manifest.sha256`; installs without a pinned hash for the target arch are refused (`--skip-verify` only for trusted local bundles). This repository contains no proprietary binaries.

## Dependency Model (3 Layers)

### Layer 1: Hard APK Runtime Dependencies (vermagic-safe user-space)
Declared in `Makefile` (`LUCI_DEPENDS`) and `build_apk.py` (`.PKGINFO`):
```
luci-base rpcd curl libpcap1 ip-full conntrack ucode
```

### Layer 2: Firmware Build-Time Drivers (OpenWrt 25.12 `defconfig`)
Kernel modules (`kmod-*`) bind to exact kernel `vermagic` and should be selected during firmware build:

- **TPROXY (`iptables-nft`, default)**: `iptables-nft`, `iptables-mod-tproxy`, `kmod-ipt-tproxy`, `kmod-nft-tproxy`, `kmod-nft-compat`, `ipset`, `kmod-ipt-ipset`
- **TPROXY (native `nftables`)**: `kmod-nft-tproxy`, `kmod-nft-socket`, `nftables-json`
- **TUN**: `kmod-tun`, `ip-full`, `iptables-nft`, `ipset`, `kmod-ipt-ipset`, `kmod-ipt-nat`
- **Mobile App Discovery**: `luci-app-upnp`, `miniupnpd-nftables`

`iptables-legacy` is never required or probed.

### Layer 3: Runtime Capability Verification
`/usr/lib/leigod/deps-check.sh` verifies kernel modules via `/sys/module`, `modprobe`, and `/proc/config.gz`, and blocks switching to a mode whose capabilities are missing.

## Nikki / Mihomo Coexistence

- In `TPROXY` mode, Leigod marks accelerated traffic with `fwmark 0x99` (table `99` or `100`, `pref 99`), which does not collide with Nikki's `0x80`/`0x81` (`mask 0xff`, `pref 1024`/`1025`).
- Add `0x99` to Nikki `bypass_fwmark` (`uci add_list nikki.proxy.bypass_fwmark='0x99'`) and direct-route `route-turn.xxghh.biz`, `*.xxghh.biz`, `*.leigod.com`, `*.leigod.cn`, `*.leigodtech.com`, `*.nn.com`, and `119.3.40.126` in Nikki rules.

## Building Packages (Zero SDK)

```sh
# OpenWrt 25.12+ (APK v2)
python3 build_apk.py --format apk

# OpenWrt 22.03-24.10 fw4 (opkg IPK)
python3 build_apk.py --format ipk

# Both formats
python3 build_apk.py --format both
```

Deploy to OpenWrt 25.12 (`apk`):
```sh
scp dist/luci-app-leigod_2.3.3_noarch.apk root@<router-ip>:/tmp/
ssh root@<router-ip> 'apk add --allow-untrusted /tmp/luci-app-leigod_2.3.3_noarch.apk'
```

Deploy to OpenWrt 22.03–24.10 `fw4` (`opkg`):
```sh
scp dist/luci-app-leigod_2.3.3-1_all.ipk root@<router-ip>:/tmp/
ssh root@<router-ip> 'opkg install /tmp/luci-app-leigod_2.3.3-1_all.ipk'
```

Optional local-only proprietary core companion package (gitignored under `dist/private/`, do not redistribute):
```sh
python3 build_apk.py --build-core-apk --core-arch arm64
```

## License

Apache License 2.0. See [LICENSE](LICENSE).
