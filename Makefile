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

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
