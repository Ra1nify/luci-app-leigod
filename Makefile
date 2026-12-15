# SPDX-License-Identifier: Apache-2.0
#
# OpenWrt 25.12 LuCI application for Leigod Router Accelerator.
#
# Layer 1 (Hard APK/Buildroot runtime depends, pure user-space, vermagic-safe):
#   luci-base, rpcd, curl, libpcap1, ip-full, conntrack
#
# Layer 2 (Recommended firmware build-time drivers; never uses iptables-legacy):
#   TPROXY (iptables-nft): iptables-nft iptables-mod-tproxy kmod-ipt-tproxy
#                          kmod-nft-tproxy kmod-nft-compat ipset kmod-ipt-ipset
#   TPROXY (native nft)  : kmod-nft-tproxy kmod-nft-socket nftables-json
#   TUN                  : kmod-tun ip-full iptables-nft ipset kmod-ipt-ipset kmod-ipt-nat
#   Discovery (App bind) : luci-app-upnp miniupnpd-nftables

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-leigod
PKG_VERSION:=2.1.4
PKG_RELEASE:=1
PKG_LICENSE:=Apache-2.0

LUCI_TITLE:=LuCI support for Leigod Accelerator (OpenWrt 22.03-25.12 / fw4)
LUCI_DEPENDS:=+luci-base +rpcd +curl +libpcap1 +ip-full +conntrack +ucode \
	+PACKAGE_luci-app-leigod_INCLUDE_OSS_CORE:leigod-oss-core \
	+PACKAGE_luci-app-leigod_INCLUDE_MIHOMO:mihomo \
	+PACKAGE_luci-app-leigod_INCLUDE_SINGBOX:sing-box \
	+PACKAGE_luci-app-leigod_INCLUDE_CLASHRS:clash-rs
LUCI_PKGARCH:=all

define Package/luci-app-leigod/config
config PACKAGE_luci-app-leigod_INCLUDE_OSS_CORE
	bool "Include leigod-oss-core (Standalone TPROXY + 5438 Bridge)"
	default y

config PACKAGE_luci-app-leigod_INCLUDE_MIHOMO
	bool "Include mihomo (Optional TUN frontend)"
	default n

config PACKAGE_luci-app-leigod_INCLUDE_SINGBOX
	bool "Include sing-box (Optional TUN frontend)"
	default n

config PACKAGE_luci-app-leigod_INCLUDE_CLASHRS
	bool "Include clash-rs (Optional Rust TUN frontend)"
	default n
endef

PKG_CONFIG_DEPENDS:= \
	CONFIG_PACKAGE_luci-app-leigod_INCLUDE_OSS_CORE \
	CONFIG_PACKAGE_luci-app-leigod_INCLUDE_MIHOMO \
	CONFIG_PACKAGE_luci-app-leigod_INCLUDE_SINGBOX \
	CONFIG_PACKAGE_luci-app-leigod_INCLUDE_CLASHRS

define Package/luci-app-leigod/conffiles
/etc/config/leigod
/etc/leigod/
endef

define Build/Prepare/luci-app-leigod
	chmod 0755 \
		$(PKG_BUILD_DIR)/root/etc/init.d/leigod \
		$(PKG_BUILD_DIR)/root/etc/uci-defaults/99-luci-app-leigod \
		$(PKG_BUILD_DIR)/root/usr/libexec/rpcd/luci.leigod \
		$(PKG_BUILD_DIR)/root/usr/lib/leigod/watchdog.sh \
		$(PKG_BUILD_DIR)/root/usr/lib/leigod/oss.sh \
		$(PKG_BUILD_DIR)/root/usr/lib/leigod/core-installer.sh \
		$(PKG_BUILD_DIR)/root/usr/lib/leigod/client.uc
endef

define Package/luci-app-leigod/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
chmod 0755 /etc/init.d/leigod /etc/uci-defaults/99-luci-app-leigod /usr/libexec/rpcd/luci.leigod \
	/usr/lib/leigod/watchdog.sh /usr/lib/leigod/oss.sh /usr/lib/leigod/core-installer.sh /usr/lib/leigod/client.uc 2>/dev/null || true
ln -sf /tmp/leigod_qr.jpg /www/luci-static/resources/leigod/qr.jpg 2>/dev/null || true
rm -f /www/luci-static/resources/view/leigod/control.js /usr/lib/leigod/revanced.sh /usr/lib/leigod/leigod-rv-bridge 2>/dev/null || true
if command -v uci >/dev/null 2>&1; then
	cm=$$(uci -q get leigod.base.control_mode 2>/dev/null || true)
	case "$$cm" in
		revanced) uci set leigod.base.control_mode='emulate'; uci set leigod.base.core_engine='oss'; uci commit leigod 2>/dev/null || true ;;
		pc_luci) uci set leigod.base.control_mode='emulate'; uci commit leigod 2>/dev/null || true ;;
		mobile_app|"") uci set leigod.base.control_mode='companion'; uci commit leigod 2>/dev/null || true ;;
	esac
fi
if [ -f /usr/lib/leigod/common.sh ]; then
	. /usr/lib/leigod/common.sh
	leigod_disable_legacy_procd_acc
	leigod_ensure_accelerator_uci
	leigod_ensure_firewall_ports
fi
/etc/init.d/leigod enable 2>/dev/null || true
rm -f /tmp/luci-indexcache.* 2>/dev/null || true
rm -rf /tmp/luci-modulecache/ 2>/dev/null || true
if [ -x /etc/init.d/rpcd ]; then
	/etc/init.d/rpcd restart 2>/dev/null || /etc/init.d/rpcd reload 2>/dev/null || killall -HUP rpcd 2>/dev/null || true
else
	killall -HUP rpcd 2>/dev/null || true
fi
if command -v ubus >/dev/null 2>&1 && command -v jsonfilter >/dev/null 2>&1; then
	for sid in $$(ubus call session list 2>/dev/null | jsonfilter -e '@[*].ubus_rpc_session' 2>/dev/null); do
		[ "$$sid" = "00000000000000000000000000000000" ] && continue
		ubus call session grant "{\"ubus_rpc_session\":\"$$sid\",\"scope\":\"ubus\",\"objects\":[[\"luci.leigod\",\"*\"]]}" >/dev/null 2>&1 || true
	done
fi
exit 0
endef

define Package/luci-app-leigod/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
if [ -x /etc/init.d/leigod ]; then
	/etc/init.d/leigod stop 2>/dev/null || true
	/etc/init.d/leigod disable 2>/dev/null || true
fi
exit 0
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
