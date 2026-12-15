#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Capability-driven 3-layer dependency and driver verification for luci-app-leigod.
# Never probes or requires iptables-legacy.

# shellcheck source=/dev/null
. /usr/lib/leigod/common.sh

leigod_detect_pkg_mgr() {
	if command -v apk >/dev/null 2>&1 || [ -f /lib/apk/db/installed ]; then
		echo "apk"
	elif command -v opkg >/dev/null 2>&1 || [ -f /usr/lib/opkg/status ] || [ -f /lib/opkg/status ]; then
		echo "opkg"
	else
		echo "none"
	fi
}

_pkg_installed() {
	local pkg="$1" mgr
	mgr=$(leigod_detect_pkg_mgr)

	if [ "$mgr" = "apk" ]; then
		if command -v apk >/dev/null 2>&1; then
			apk info -e "$pkg" >/dev/null 2>&1 && return 0
		fi
		if [ -f /lib/apk/db/installed ]; then
			grep -qx "P:${pkg}" /lib/apk/db/installed 2>/dev/null && return 0
		fi
		return 1
	fi

	if [ "$mgr" = "opkg" ]; then
		local sf
		for sf in /usr/lib/opkg/status /lib/opkg/status; do
			[ -f "$sf" ] || continue
			if awk -v p="$pkg" '$1=="Package:" && $2==p {found=1} found && $1=="Status:" && /installed/ {ok=1; exit} /^$/ {found=0} END {exit !ok}' "$sf" 2>/dev/null; then
				return 0
			fi
		done
		[ -f "/usr/lib/opkg/info/${pkg}.control" ] || [ -f "/lib/opkg/info/${pkg}.control" ] && return 0
		if command -v opkg >/dev/null 2>&1; then
			opkg list-installed "$pkg" 2>/dev/null | grep -q "^${pkg} " && return 0
		fi
	fi
	return 1
}

# 4-level kernel capability probe:
#   1. /sys/module/<mod> or lsmod
#   2. modprobe <mod>
#   3. /proc/config.gz CONFIG_<kconfig>=(y|m)
#   4. APK / OPKG package database fallback
leigod_check_kmod_cap() {
	local mod="$1" kconfig="$2" pkg="$3"
	if leigod_is_module_loaded "$mod"; then
		return 0
	fi
	if modprobe "$mod" >/dev/null 2>&1 && leigod_is_module_loaded "$mod"; then
		return 0
	fi
	if [ -n "$kconfig" ] && [ -r /proc/config.gz ]; then
		zcat /proc/config.gz 2>/dev/null | grep -qE "^CONFIG_${kconfig}=(y|m)$" && return 0
	fi
	if [ -n "$pkg" ] && _pkg_installed "$pkg"; then
		return 0
	fi
	return 1
}

leigod_cap_iptables_nft() {
	command -v iptables >/dev/null 2>&1 || return 1
	iptables -V 2>/dev/null | grep -qi "nf_tables"
}

leigod_cap_xt_tproxy_user() {
	[ -f /usr/lib/xtables/libxt_TPROXY.so ] || _pkg_installed "iptables-mod-tproxy"
}

leigod_cap_tun_dev() {
	[ -c /dev/net/tun ] || leigod_check_kmod_cap "tun" "TUN" "kmod-tun"
}

leigod_cap_ip_full() {
	command -v ip >/dev/null 2>&1 || return 1
	ip tuntap help >/dev/null 2>&1 && return 0
	_pkg_installed "ip-full"
}

leigod_cap_libpcap() {
	ls /usr/lib/libpcap.so* /lib/libpcap.so* >/dev/null 2>&1 && return 0
	_pkg_installed "libpcap1" || _pkg_installed "libpcap"
}

leigod_cap_conntrack() {
	command -v conntrack >/dev/null 2>&1 || _pkg_installed "conntrack"
}

leigod_cap_ipset() {
	command -v ipset >/dev/null 2>&1 || _pkg_installed "ipset"
}

leigod_cap_curl() {
	command -v curl >/dev/null 2>&1 || _pkg_installed "curl"
}

leigod_cap_nft() {
	command -v nft >/dev/null 2>&1
}

leigod_cap_upnp() {
	command -v miniupnpd >/dev/null 2>&1 || _pkg_installed "miniupnpd-nftables" || _pkg_installed "luci-app-upnp"
}

# Check missing capabilities for a target mode + backend before switching or starting.
# Outputs comma-separated missing items; empty string means ready.
leigod_check_mode_ready() {
	local mode="${1:-tproxy}" backend="${2:-iptables}" missing=""

	add_miss() {
		[ -n "$missing" ] && missing="${missing}, "
		missing="${missing}$1"
	}

	leigod_cap_libpcap || add_miss "libpcap1"
	leigod_cap_curl || add_miss "curl"

	if [ "$mode" = "tun" ]; then
		leigod_cap_tun_dev || add_miss "kmod-tun (/dev/net/tun)"
		leigod_cap_ip_full || add_miss "ip-full (ip tuntap)"
		leigod_cap_iptables_nft || add_miss "iptables-nft"
		leigod_cap_ipset || add_miss "ipset"
		leigod_check_kmod_cap "ip_set" "IP_SET" "kmod-ipt-ipset" || add_miss "kmod-ipt-ipset"
		leigod_check_kmod_cap "nft_compat" "NFT_COMPAT" "kmod-nft-compat" || add_miss "kmod-nft-compat"
	else
		if [ "$backend" = "nftables" ]; then
			leigod_cap_nft || add_miss "nftables"
			leigod_check_kmod_cap "nft_tproxy" "NFT_TPROXY" "kmod-nft-tproxy" || add_miss "kmod-nft-tproxy"
			leigod_check_kmod_cap "nft_socket" "NFT_SOCKET" "kmod-nft-socket" || add_miss "kmod-nft-socket"
		else
			leigod_cap_iptables_nft || add_miss "iptables-nft"
			leigod_cap_xt_tproxy_user || add_miss "iptables-mod-tproxy"
			leigod_check_kmod_cap "nft_tproxy" "NFT_TPROXY" "kmod-nft-tproxy" || \
				leigod_check_kmod_cap "xt_TPROXY" "NETFILTER_XT_TARGET_TPROXY" "kmod-ipt-tproxy" || \
				add_miss "kmod-nft-tproxy/kmod-ipt-tproxy"
			leigod_check_kmod_cap "nft_compat" "NFT_COMPAT" "kmod-nft-compat" || add_miss "kmod-nft-compat"
			leigod_cap_ipset || add_miss "ipset"
			leigod_check_kmod_cap "ip_set" "IP_SET" "kmod-ipt-ipset" || add_miss "kmod-ipt-ipset"
		fi
	fi

	printf '%s' "$missing"
}

# Inspect Proxy coexistence status (Nikki/OpenClash/HomeProxy/Passwall/SSR+/dae).
leigod_proxy_coexist_json() {
	local present="false" engines="" tun_mark="" bypass="" mode needed_mark ok="true"
	local nikki_present="false" nikki_ok="true"
	mode=$(leigod_get_configured_mode)
	[ "$mode" = "tproxy" ] && needed_mark="0x99" || needed_mark="0x102"

	add_eng() {
		[ -n "$engines" ] && engines="${engines},"
		engines="${engines}\"$1\""
	}

	if [ -f /etc/config/nikki ]; then
		present="true"
		nikki_present="true"
		add_eng "nikki"
		tun_mark=$(uci -q get nikki.routing.tun_fw_mark 2>/dev/null)
		bypass=$(uci -q get nikki.proxy.bypass_fwmark 2>/dev/null)
		case " $bypass " in
			*" $needed_mark "*) nikki_ok="true" ;;
			*) nikki_ok="false"; ok="false" ;;
		esac
	fi
	[ -f /etc/config/openclash ] && { present="true"; add_eng "openclash"; }
	[ -f /etc/config/homeproxy ] && { present="true"; add_eng "homeproxy"; }
	[ -f /etc/config/passwall ] && { present="true"; add_eng "passwall"; }
	[ -f /etc/config/passwall2 ] && { present="true"; add_eng "passwall2"; }
	[ -f /etc/config/shadowsocksr ] && { present="true"; add_eng "shadowsocksr"; }
	[ -f /etc/config/dae ] && { present="true"; add_eng "dae"; }
	[ -f /etc/config/daed ] && { present="true"; add_eng "daed"; }

	printf '{"present":%s,"engines":[%s],"nikki_present":%s,"nikki_ok":%s,"tun_mark":"%s","bypass_fwmark":"%s","needed_mark":"%s","coexist_ok":%s}' \
		"$present" "$engines" "$nikki_present" "$nikki_ok" \
		"$(leigod_json_escape "$tun_mark")" "$(leigod_json_escape "$bypass")" "$needed_mark" "$ok"
}

_dep_entry() {
	local id="$1" pkg="$2" layer="$3" ok="$4" installable="$5" note="$6"
	printf '{"id":"%s","pkg":"%s","layer":"%s","ok":%s,"installable":%s,"note":"%s"}' \
		"$id" "$pkg" "$layer" "$ok" "$installable" "$(leigod_json_escape "$note")"
}

# Output full structured JSON for LuCI deps.js view.
leigod_deps_report_json() {
	local b_curl="false" b_pcap="false" b_ct="false" b_ipfull="false" b_ipset="false"
	local b_iptnft="false" b_xtuser="false" b_nft="false" b_upnp="false"
	local k_nft_tp="false" k_ipt_tp="false" k_nft_sock="false" k_nft_comp="false" k_ipset="false" k_tun="false" k_nss="false"
	local fw_ports="false"

	leigod_cap_curl && b_curl="true"
	leigod_cap_libpcap && b_pcap="true"
	leigod_cap_conntrack && b_ct="true"
	leigod_cap_ip_full && b_ipfull="true"
	leigod_cap_ipset && b_ipset="true"
	leigod_cap_iptables_nft && b_iptnft="true"
	leigod_cap_xt_tproxy_user && b_xtuser="true"
	leigod_cap_nft && b_nft="true"
	leigod_cap_upnp && b_upnp="true"

	leigod_check_kmod_cap "nft_tproxy" "NFT_TPROXY" "kmod-nft-tproxy" && k_nft_tp="true"
	leigod_check_kmod_cap "xt_TPROXY" "NETFILTER_XT_TARGET_TPROXY" "kmod-ipt-tproxy" && k_ipt_tp="true"
	leigod_check_kmod_cap "nft_socket" "NFT_SOCKET" "kmod-nft-socket" && k_nft_sock="true"
	leigod_check_kmod_cap "nft_compat" "NFT_COMPAT" "kmod-nft-compat" && k_nft_comp="true"
	leigod_check_kmod_cap "ip_set" "IP_SET" "kmod-ipt-ipset" && k_ipset="true"
	leigod_cap_tun_dev && k_tun="true"
	leigod_is_module_loaded "ecm" && k_nss="true"

	if uci -q get firewall.leigod_api_tcp >/dev/null 2>&1 && uci -q get firewall.leigod_discovery_udp >/dev/null 2>&1; then
		fw_ports="true"
	fi

	local t1_miss t2_miss tun_miss
	t1_miss=$(leigod_check_mode_ready "tproxy" "iptables")
	t2_miss=$(leigod_check_mode_ready "tproxy" "nftables")
	tun_miss=$(leigod_check_mode_ready "tun" "iptables")

	printf '{'
	printf '"pkg_mgr":"%s",' "$(leigod_detect_pkg_mgr)"
	printf '"nss_active":%s,' "$k_nss"
	printf '"fw_ports_ok":%s,' "$fw_ports"
	printf '"mode_ready":{"tproxy_iptables":%s,"tproxy_nftables":%s,"tun":%s},' \
		"$([ -z "$t1_miss" ] && echo true || echo false)" \
		"$([ -z "$t2_miss" ] && echo true || echo false)" \
		"$([ -z "$tun_miss" ] && echo true || echo false)"
	printf '"mode_missing":{"tproxy_iptables":"%s","tproxy_nftables":"%s","tun":"%s"},' \
		"$(leigod_json_escape "$t1_miss")" \
		"$(leigod_json_escape "$t2_miss")" \
		"$(leigod_json_escape "$tun_miss")"
	printf '"proxy":%s,' "$(leigod_proxy_coexist_json)"
	printf '"items":['
	_dep_entry "curl" "curl" "userspace" "$b_curl" "true" "CDN download and API checks"
	printf ','
	_dep_entry "libpcap1" "libpcap1" "userspace" "$b_pcap" "true" "Required shared library for acc-gw"
	printf ','
	_dep_entry "conntrack" "conntrack" "userspace" "$b_ct" "true" "NSS/conntrack flow flush on acceleration start"
	printf ','
	_dep_entry "ip-full" "ip-full" "userspace" "$b_ipfull" "true" "Full iproute2 (ip tuntap / policy routing)"
	printf ','
	_dep_entry "iptables-nft" "iptables-nft" "userspace" "$b_iptnft" "true" "nf_tables translation layer (no iptables-legacy)"
	printf ','
	_dep_entry "iptables-mod-tproxy" "iptables-mod-tproxy" "userspace" "$b_xtuser" "true" "User-space TPROXY target for iptables-nft"
	printf ','
	_dep_entry "ipset" "ipset" "userspace" "$b_ipset" "true" "Address sets for iptables-nft TPROXY and TUN"
	printf ','
	_dep_entry "nftables" "nftables-json" "userspace" "$b_nft" "true" "Native nftables CLI for fw4 / NftableMgr"
	printf ','
	_dep_entry "kmod-nft-tproxy" "kmod-nft-tproxy" "kernel" "$k_nft_tp" "false" "Kernel nft_tproxy module (firmware build-time)"
	printf ','
	_dep_entry "kmod-ipt-tproxy" "kmod-ipt-tproxy" "kernel" "$k_ipt_tp" "false" "Kernel xt_TPROXY module for iptables-nft (firmware build-time)"
	printf ','
	_dep_entry "kmod-nft-socket" "kmod-nft-socket" "kernel" "$k_nft_sock" "false" "Kernel nft_socket module for native NftableMgr (firmware build-time)"
	printf ','
	_dep_entry "kmod-nft-compat" "kmod-nft-compat" "kernel" "$k_nft_comp" "false" "Kernel nft_compat bridge for iptables-nft (firmware build-time)"
	printf ','
	_dep_entry "kmod-ipt-ipset" "kmod-ipt-ipset" "kernel" "$k_ipset" "false" "Kernel ip_set modules (firmware build-time)"
	printf ','
	_dep_entry "kmod-tun" "kmod-tun" "kernel" "$k_tun" "false" "Kernel TUN device /dev/net/tun (firmware build-time)"
	printf ','
	_dep_entry "upnp" "luci-app-upnp" "coexist" "$b_upnp" "true" "SSDP discovery required for mobile App binding"
	printf ']}\n'
}
