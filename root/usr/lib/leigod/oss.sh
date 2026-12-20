#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# OSS Core & TUN Frontend Engine Manager for luci-app-leigod.
# - TPROXY mode: runs standalone leigod-oss-core (-mode tproxy), zero external proxy core.
# - TUN mode   : runs leigod-oss-core (-mode bridge) + selected TUN frontend (mihomo | sing-box | clash-rs).

OSS_DIR="/tmp/leigod_oss"
OSS_LOG="${OSS_DIR}/core.log"
OSS_NFT="${OSS_DIR}/rules.nft"
OSS_CORE_PID="/var/run/leigod_oss_core.pid"
OSS_TUN_PID="/var/run/leigod_oss_tun.pid"
OSS_TUN_CONF="${OSS_DIR}/tun_config"
OSS_RULES_JSON="/tmp/leigod_oss_rules.json"
OSS_CN_NFT="/etc/leigod/cn_ip.nft"
OSS_TPROXY_PORT=17893
OSS_SOCKS5_PORT=17894
OSS_API_ADDR="127.0.0.1:19093"
OSS_TUN_DEV="tun_lg_oss"
OSS_MARK="0x99"
OSS_MARK_DEC=153
OSS_RULE_PREF=50
OSS_RT_TABLE=199
OSS_GEOIP_DEFAULT_URLS="https://cdn.jsdelivr.net/gh/17mon/china_ip_list@master/china_ip_list.txt https://fastly.jsdelivr.net/gh/17mon/china_ip_list@master/china_ip_list.txt https://raw.githubusercontent.com/17mon/china_ip_list/master/china_ip_list.txt"

oss_find_bin() {
	local name="$1" p
	if [ -x "/usr/bin/${name}" ]; then
		echo "/usr/bin/${name}"
		return 0
	fi
	p=$(command -v "$name" 2>/dev/null || true)
	if [ -n "$p" ] && [ -x "$p" ]; then
		echo "$p"
		return 0
	fi
	if [ -x "/usr/libexec/leigod/${name}" ]; then
		echo "/usr/libexec/leigod/${name}"
		return 0
	fi
	return 1
}

oss_bin_source() {
	local name="$1" p
	if [ -x "/usr/bin/${name}" ]; then
		echo "system:/usr/bin/${name}"
		return 0
	fi
	p=$(command -v "$name" 2>/dev/null || true)
	if [ -n "$p" ] && [ -x "$p" ]; then
		echo "system:${p}"
		return 0
	fi
	if [ -x "/usr/libexec/leigod/${name}" ]; then
		echo "plugin:/usr/libexec/leigod/${name}"
		return 0
	fi
	echo "missing:"
	return 0
}

oss_bin_version() {
	local name="$1" bin
	bin=$(oss_find_bin "$name") || { echo ""; return 0; }
	case "$name" in
		leigod-oss-core) "$bin" -version 2>/dev/null | head -n 1 ;;
		mihomo)          "$bin" -v 2>/dev/null | head -n 1 ;;
		sing-box)        "$bin" version 2>/dev/null | head -n 1 ;;
		clash-rs)        "$bin" -V 2>/dev/null | head -n 1 ;;
	esac
}

oss_core_version() {
	oss_bin_version "leigod-oss-core"
}

oss_get_lan_if() {
	local dev
	dev=$(uci -q get network.lan.device 2>/dev/null)
	[ -n "$dev" ] && echo "$dev" || echo "br-lan"
}

oss_is_running() {
	local pid
	[ -f "$OSS_CORE_PID" ] || return 1
	pid=$(cat "$OSS_CORE_PID" 2>/dev/null)
	[ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || return 1
	if [ -f "$OSS_TUN_PID" ]; then
		local tpid
		tpid=$(cat "$OSS_TUN_PID" 2>/dev/null)
		[ -n "$tpid" ] && kill -0 "$tpid" 2>/dev/null || return 1
	fi
	return 0
}

oss_get_bytes() {
	# Prefer the core's ACC-only byte counter (/status acc_bytes): the nft
	# oss_bytes counter also counts bypassed traffic (downloads/video dialed
	# direct by the core), which would defeat idle detection. Older cores
	# without acc_bytes fall back to the nft counter.
	local b=""
	if command -v curl >/dev/null 2>&1 && command -v jsonfilter >/dev/null 2>&1; then
		b=$(curl -s --max-time 2 "http://${OSS_API_ADDR}/status" 2>/dev/null | jsonfilter -e '@.acc_bytes' 2>/dev/null)
	fi
	case "$b" in
		""|*[!0-9]*) ;;
		*) echo "$b"; return 0 ;;
	esac
	command -v nft >/dev/null 2>&1 || { echo "0"; return 0; }
	b=$(nft list counter inet leigod_oss oss_bytes 2>/dev/null | awk '/bytes/{for(i=1;i<=NF;i++) if($i=="bytes") print $(i+1)}' | head -n 1)
	case "$b" in
		""|*[!0-9]*) echo "0" ;;
		*) echo "$b" ;;
	esac
}

# UDP-only ACC bytes from /status (empty when the core has no such counter).
oss_get_udp_bytes() {
	command -v curl >/dev/null 2>&1 || return 0
	command -v jsonfilter >/dev/null 2>&1 || return 0
	local b
	b=$(curl -s --max-time 2 "http://${OSS_API_ADDR}/status" 2>/dev/null | jsonfilter -e '@.udp_acc_bytes' 2>/dev/null)
	case "$b" in
		""|*[!0-9]*) ;;
		*) echo "$b" ;;
	esac
}

oss_stop() {
	local pf pid killed=0
	for pf in "$OSS_TUN_PID" "$OSS_CORE_PID"; do
		if [ -f "$pf" ]; then
			pid=$(cat "$pf" 2>/dev/null)
			if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
				kill "$pid" 2>/dev/null || true
				killed=1
			fi
			rm -f "$pf" 2>/dev/null || true
		fi
	done
	if [ "$killed" -eq 1 ]; then
		usleep 150000 2>/dev/null || sleep 1
	fi

	local p cmd
	for p in /proc/[0-9]*; do
		[ -r "${p}/cmdline" ] || continue
		cmd=$(tr '\0' ' ' < "${p}/cmdline" 2>/dev/null) || continue
		case "$cmd" in
			*"leigod-oss-core"*|*"${OSS_DIR}"*)
				kill -9 "${p#/proc/}" 2>/dev/null || true
				;;
		esac
	done

	if command -v nft >/dev/null 2>&1; then
		nft delete table inet leigod_oss 2>/dev/null || true
		# Clean up legacy table name if upgrading from v1.6.x
		nft delete table inet leigod_revanced 2>/dev/null || true
	fi
	if command -v ip >/dev/null 2>&1; then
		local lan_if _pref spec
		lan_if=$(oss_get_lan_if)
		# Remove only our own pref 50 rule (fwmark 0x99 -> table 199).
		# Never delete unrelated policy-routing rules that share pref 50.
		ip rule del pref "$OSS_RULE_PREF" iif "$lan_if" fwmark "$OSS_MARK" lookup "$OSS_RT_TABLE" 2>/dev/null || true
		ip rule show 2>/dev/null | grep "^${OSS_RULE_PREF}:" | grep -E "fwmark ${OSS_MARK}(/|[[:space:]])" | grep -E "lookup ${OSS_RT_TABLE}([[:space:]]|$)" | while read -r _pref spec; do
			# shellcheck disable=SC2086
			ip rule del ${spec} 2>/dev/null || true
		done
		ip route flush table "$OSS_RT_TABLE" 2>/dev/null || true
		ip link del "$OSS_TUN_DEV" 2>/dev/null || true
	fi

	rm -f "$OSS_NFT" "${OSS_TUN_CONF}.yaml" "${OSS_TUN_CONF}.json" "${OSS_DIR}/exit_geo.json" 2>/dev/null || true
	return 0
}

_oss_write_nft() {
	local mode="$1" lan_if="$2" macs_csv="$3" bypass_ips_csv="$4" routing_mode="${5:-smart}"
	local mac_elems="" bypass_elems="" m ip has_cn=0

	for m in $(echo "$macs_csv" | tr ',' ' '); do
		[ -n "$m" ] || continue
		[ -n "$mac_elems" ] && mac_elems="${mac_elems}, "
		mac_elems="${mac_elems}${m}"
	done
	[ -n "$mac_elems" ] || return 1

	bypass_elems="0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/4, 240.0.0.0/4"
	for ip in $(echo "$bypass_ips_csv" | tr ',' ' '); do
		[ -n "$ip" ] || continue
		bypass_elems="${bypass_elems}, ${ip}/32"
	done

	{
		echo "table inet leigod_oss {"
		echo "	counter oss_bytes {}"
		echo "	set acc_macs {"
		echo "		type ether_addr"
		echo "		elements = { ${mac_elems} }"
		echo "	}"
		echo "	set bypass_ipv4 {"
		echo "		type ipv4_addr"
		echo "		flags interval"
		echo "		auto-merge"
		echo "		elements = { ${bypass_elems} }"
		echo "	}"
		if [ "$routing_mode" != "global" ] && [ -s "$OSS_CN_NFT" ]; then
			echo "	set china_ip {"
			echo "		type ipv4_addr"
			echo "		flags interval"
			echo "		auto-merge"
			sed -n '/elements = {/,/}/p' "$OSS_CN_NFT"
			echo "	}"
			has_cn=1
		fi
		echo "	chain prerouting {"
		echo "		type filter hook prerouting priority mangle - 5; policy accept;"
		echo "		iifname != \"${lan_if}\" return"
		echo "		meta mark ${OSS_MARK} return"
		echo "		ip daddr @bypass_ipv4 return"
		if [ "$has_cn" -eq 1 ]; then
			echo "		ip daddr @china_ip return"
		fi
		case "$routing_mode" in
			smart)
				# Bypass DNS/DHCP/NTP/QUIC(udp/443) and Fake-IP UDP so browser QUIC & lower Proxy work cleanly
				echo "		udp dport { 53, 67, 68, 123, 443, 853 } return"
				echo "		meta l4proto udp ip daddr 198.18.0.0/15 return"
				echo "		tcp dport { 22, 53, 853, 7680 } return"
				echo "		meta l4proto tcp tcp dport != { 80, 443 } ip daddr 198.18.0.0/15 return"
				;;
			geoip)
				# Bypass Fake-IP pool (198.18.0.0/15) and system UDP ports
				echo "		ip daddr 198.18.0.0/15 return"
				echo "		udp dport { 53, 67, 68, 123, 853 } return"
				;;
			global)
				echo "		udp dport { 53, 67, 68, 123 } return"
				;;
		esac
		if [ "$mode" = "tun" ]; then
			echo "		ether saddr @acc_macs meta l4proto { tcp, udp } meta mark set ${OSS_MARK} counter name oss_bytes accept"
		else
			echo "		ether saddr @acc_macs meta l4proto { tcp, udp } meta mark set ${OSS_MARK} tproxy ip to :${OSS_TPROXY_PORT} counter name oss_bytes accept"
		fi
		echo "	}"
		echo "}"
	} > "$OSS_NFT"

	nft delete table inet leigod_oss 2>/dev/null || true
	nft -f "$OSS_NFT"
}

_oss_write_tun_config() {
	local engine="$1" log_lvl="$2"
	case "$engine" in
		mihomo|clash-rs)
			{
				echo "mode: rule"
				echo "log-level: ${log_lvl}"
				echo "allow-lan: true"
				echo "ipv6: false"
				if [ "$engine" = "mihomo" ]; then
					echo "find-process-mode: off"
					echo "geo-auto-update: false"
					echo "profile:"
					echo "  store-selected: false"
					echo "  store-fake-ip: false"
				fi
				echo "routing-mark: ${OSS_MARK_DEC}"
				echo "tun:"
				echo "  enable: true"
				echo "  device: ${OSS_TUN_DEV}"
				echo "  stack: gvisor"
				echo "  auto-route: false"
				echo "  auto-detect-interface: true"
				echo "  mtu: 1400"
				echo "  inet4-address:"
				echo "    - 198.19.0.1/30"
				echo "proxies:"
				echo "  - name: leigod-oss"
				echo "    type: socks5"
				echo "    server: \"127.0.0.1\""
				echo "    port: ${OSS_SOCKS5_PORT}"
				echo "    udp: true"
				echo "proxy-groups:"
				echo "  - name: LEIGOD"
				echo "    type: select"
				echo "    proxies:"
				echo "      - leigod-oss"
				echo "rules:"
				echo "  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve"
				echo "  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve"
				echo "  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve"
				echo "  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve"
				echo "  - IP-CIDR,224.0.0.0/4,DIRECT,no-resolve"
				echo "  - MATCH,LEIGOD"
			} > "${OSS_TUN_CONF}.yaml"
			;;
		sing-box)
			local sb_log="\"level\": \"${log_lvl}\""
			[ "$log_lvl" = "silent" ] && sb_log="\"disabled\": true"
			cat > "${OSS_TUN_CONF}.json" <<EOF
{
  "log": { ${sb_log} },
  "inbounds": [
    {
      "type": "tun",
      "tag": "tun-in",
      "interface_name": "${OSS_TUN_DEV}",
      "address": ["198.19.0.1/30"],
      "mtu": 1400,
      "auto_route": false,
      "stack": "gvisor"
    }
  ],
  "outbounds": [
    {
      "type": "socks",
      "tag": "leigod-oss",
      "server": "127.0.0.1",
      "server_port": ${OSS_SOCKS5_PORT},
      "version": "5",
      "routing_mark": ${OSS_MARK_DEC}
    },
    {
      "type": "direct",
      "tag": "direct",
      "routing_mark": ${OSS_MARK_DEC}
    }
  ],
  "route": {
    "final": "leigod-oss",
    "rules": [
      { "ip_is_private": true, "outbound": "direct" }
    ]
  }
}
EOF
			;;
		*)
			return 1
			;;
	esac
}

# Usage:
#   oss.sh start <mode:tproxy|tun> <tun_engine:mihomo|sing-box|clash-rs> <speed_ip> <port> <user> <pass> <macs_csv> <ips_csv> [spare_csv]
oss_start() {
	local mode="${1:-tproxy}" tun_engine="${2:-mihomo}" speed_ip="$3" port="${4:-5438}"
	local user="$5" pass="$6" macs_csv="$7" ips_csv="$8" spare_csv="$9"
	local core_bin tun_bin lan_if log_lvl nohup_cmd="" bypass_ips=""

	core_bin=$(oss_find_bin "leigod-oss-core") || { echo "leigod-oss-core not installed; install it in Dependencies tab"; return 1; }
	if [ -z "$speed_ip" ] || [ -z "$user" ] || [ -z "$pass" ]; then
		echo "Missing Leigod 5438 credentials"
		return 1
	fi
	[ -n "$macs_csv" ] || { echo "No device MAC addresses provided"; return 1; }
	command -v nft >/dev/null 2>&1 || { echo "nftables (nft) not found"; return 1; }

	if [ "$mode" = "tun" ]; then
		tun_bin=$(oss_find_bin "$tun_engine") || { echo "TUN engine '${tun_engine}' not installed; install it in Dependencies tab"; return 1; }
	fi

	oss_stop
	mkdir -p "$OSS_DIR"

	lan_if=$(oss_get_lan_if)
	log_lvl=$(uci -q get leigod.base.log_level 2>/dev/null || echo "info")
	local log_sink="$OSS_LOG"
	case "$log_lvl" in
		none|silent) log_lvl="silent"; log_sink="/dev/null" ;;
		debug|info|warning|error) ;;
		warn) log_lvl="warning" ;;
		err)  log_lvl="error" ;;
		*)    log_lvl="info" ;;
	esac

	bypass_ips="$speed_ip"
	local entry sip
	for entry in $(echo "$spare_csv" | tr ',' ' '); do
		[ -n "$entry" ] || continue
		sip="${entry%:*}"
		if [ -z "$sip" ] || [ "$sip" = "$speed_ip" ]; then
			continue
		fi
		bypass_ips="${bypass_ips},${sip}"
	done

	# Rotate log if > 256KB
	if [ -f "$OSS_LOG" ]; then
		local sz
		sz=$(wc -c < "$OSS_LOG" 2>/dev/null || echo 0)
		if [ "${sz:-0}" -gt 262144 ]; then
			mv -f "$OSS_LOG" "${OSS_LOG}.1" 2>/dev/null || true
		fi
	fi

	command -v nohup >/dev/null 2>&1 && nohup_cmd="nohup"

	local core_mode="tproxy"
	[ "$mode" = "tun" ] && core_mode="bridge"

	local routing_mode tcp_fb tcp_fb_flag="true" rules_arg="" verbose_arg="" wrapper_args=""
	local base_allow_mode="off" hosts_mode="ignore"
	routing_mode=$(uci -q get leigod.base.oss_routing_mode 2>/dev/null || echo "smart")
	case "$routing_mode" in
		smart|geoip|global) ;;
		*) routing_mode="smart" ;;
	esac
	base_allow_mode=$(uci -q get leigod.base.base_allow_mode 2>/dev/null || echo "off")
	case "$base_allow_mode" in
		off|fallback|always) ;;
		*) base_allow_mode="off" ;;
	esac
	hosts_mode=$(uci -q get leigod.base.hosts_mode 2>/dev/null || echo "ignore")
	case "$hosts_mode" in
		ignore|bypass|block) ;;
		*) hosts_mode="ignore" ;;
	esac
	tcp_fb=$(uci -q get leigod.base.oss_tcp_fallback 2>/dev/null || echo "1")
	if [ "$tcp_fb" = "0" ] || [ "$tcp_fb" = "false" ]; then tcp_fb_flag="false"; fi
	[ "$log_lvl" = "debug" ] && verbose_arg="-verbose"
	[ -s "$OSS_RULES_JSON" ] && rules_arg="$OSS_RULES_JSON"
	# Older leigod-oss-core builds reject unknown flags; only pass the
	# wrapper-translation options when the binary advertises them.
	wrapper_args=""
	if "$core_bin" -h 2>&1 | grep -q -- '-base-allow'; then
		wrapper_args="-base-allow $base_allow_mode -hosts-mode $hosts_mode"
	fi

	[ "$log_sink" != "/dev/null" ] && printf '[%s] Starting OSS Core (%s, mode=%s, routing=%s, tcp_fallback=%s, base_allow=%s, hosts=%s, tun_engine=%s, node=%s:%s)\n' \
		"$(date '+%Y-%m-%d %H:%M:%S')" "$core_bin" "$mode" "$routing_mode" "$tcp_fb_flag" "$base_allow_mode" "$hosts_mode" "$tun_engine" "$speed_ip" "$port" >> "$OSS_LOG"

	# shellcheck disable=SC2086  # wrapper_args/verbose_arg are intentional word-split option strings
	${nohup_cmd} "$core_bin" \
		-mode "$core_mode" \
		-routing "$routing_mode" \
		-tcp-fallback="$tcp_fb_flag" \
		${wrapper_args} \
		${rules_arg:+-rules "$rules_arg"} \
		${verbose_arg} \
		-tproxy "0.0.0.0:${OSS_TPROXY_PORT}" \
		-socks5 "127.0.0.1:${OSS_SOCKS5_PORT}" \
		-api "$OSS_API_ADDR" \
		-upstream "${speed_ip}:${port}" \
		-spare "$spare_csv" \
		-user "$user" \
		-pass "$pass" \
		-mark "$OSS_MARK_DEC" >> "$log_sink" 2>&1 &
	local cpid=$!
	echo "$cpid" > "$OSS_CORE_PID"

	local w=0 ready=0
	while [ "$w" -lt 40 ]; do
		kill -0 "$cpid" 2>/dev/null || break
		if curl -sf --max-time 1 "http://${OSS_API_ADDR}/version" >/dev/null 2>&1; then
			ready=1
			break
		fi
		w=$((w + 1))
		usleep 100000 2>/dev/null || sleep 1
	done

	if ! kill -0 "$cpid" 2>/dev/null || [ "$ready" -ne 1 ]; then
		echo "leigod-oss-core did not become ready; check ${OSS_LOG}"
		oss_stop
		return 1
	fi

	if [ "$mode" = "tun" ]; then
		_oss_write_tun_config "$tun_engine" "$log_lvl" || { oss_stop; echo "Unsupported TUN engine: ${tun_engine}"; return 1; }
		case "$tun_engine" in
			mihomo)
				${nohup_cmd} "$tun_bin" -d "$OSS_DIR" -f "${OSS_TUN_CONF}.yaml" >> "$log_sink" 2>&1 &
				;;
			clash-rs)
				${nohup_cmd} "$tun_bin" -d "$OSS_DIR" -c "${OSS_TUN_CONF}.yaml" >> "$log_sink" 2>&1 &
				;;
			sing-box)
				${nohup_cmd} "$tun_bin" run -c "${OSS_TUN_CONF}.json" >> "$log_sink" 2>&1 &
				;;
		esac
		local tpid=$!
		echo "$tpid" > "$OSS_TUN_PID"

		w=0; ready=0
		while [ "$w" -lt 25 ]; do
			kill -0 "$tpid" 2>/dev/null || break
			if [ -d "/sys/class/net/${OSS_TUN_DEV}" ]; then
				ready=1
				break
			fi
			w=$((w + 1))
			sleep 1
		done
		if ! kill -0 "$tpid" 2>/dev/null || [ "$ready" -ne 1 ]; then
			echo "TUN engine (${tun_engine}) failed to create ${OSS_TUN_DEV}; check ${OSS_LOG}"
			oss_stop
			return 1
		fi
		ip link set "$OSS_TUN_DEV" up 2>/dev/null || true
		sysctl -w "net.ipv4.conf.${OSS_TUN_DEV}.rp_filter=0" >/dev/null 2>&1 || true
		ip route replace default dev "$OSS_TUN_DEV" table "$OSS_RT_TABLE" || { oss_stop; echo "Failed to add TUN route"; return 1; }
	else
		ip route replace local 0.0.0.0/0 dev lo table "$OSS_RT_TABLE" || { oss_stop; echo "Failed to add TPROXY local route"; return 1; }
	fi

	ip rule add pref "$OSS_RULE_PREF" iif "$lan_if" fwmark "$OSS_MARK" lookup "$OSS_RT_TABLE" || { oss_stop; echo "Failed to add ip rule"; return 1; }

	if ! _oss_write_nft "$mode" "$lan_if" "$macs_csv" "$bypass_ips" "$routing_mode"; then
		oss_stop
		echo "Failed to apply nftables rules"
		return 1
	fi

	# Evict stale conntrack/NSS flows for accelerated LAN devices
	local nss_en ip
	nss_en=$(uci -q get leigod.base.nss_flush 2>/dev/null)
	if [ "$nss_en" != "0" ] && command -v conntrack >/dev/null 2>&1; then
		for ip in $(echo "$ips_csv" | tr ',' ' '); do
			[ -n "$ip" ] || continue
			conntrack -D -s "$ip" >/dev/null 2>&1 || true
			conntrack -D -d "$ip" >/dev/null 2>&1 || true
		done
	fi

	return 0
}

oss_reload_fw() {
	oss_is_running || return 0
	[ -s "$OSS_NFT" ] || return 0
	nft list table inet leigod_oss >/dev/null 2>&1 && return 0
	nft -f "$OSS_NFT" 2>/dev/null || true
}

# Convert CIDR list (.txt/.cidr) or existing .nft elements into /etc/leigod/cn_ip.nft
oss_geoip_import() {
	local src="$1" tmp="/tmp/leigod_cn_import.nft" cnt=0
	[ -s "$src" ] || { echo "Source GeoIP file missing or empty: ${src}"; return 1; }
	mkdir -p /etc/leigod
	if grep -q 'elements = {' "$src" 2>/dev/null; then
		sed -n '/elements = {/,/}/p' "$src" > "$tmp"
		cnt=$(grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(/[0-9]+)?' "$tmp" | wc -l)
	else
		{
			echo "elements = {"
			awk '
				/^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
				/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(\/[0-9]+)?$/ {
					if (n > 0) printf ",\n"
					printf "\t%s", $1
					n++
				}
				END { if (n > 0) printf "\n" }
			' "$src"
			echo "}"
		} > "$tmp"
		cnt=$(grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(/[0-9]+)?' "$tmp" | wc -l)
	fi
	if [ "${cnt:-0}" -lt 10 ]; then
		rm -f "$tmp"
		echo "Invalid GeoIP file: parsed only ${cnt} IPv4 CIDR entries"
		return 1
	fi
	mv -f "$tmp" "$OSS_CN_NFT"
	chmod 0644 "$OSS_CN_NFT"
	echo "Imported ${cnt} China IPv4 CIDR entries to ${OSS_CN_NFT}"
	return 0
}

oss_geoip_fetch() {
	local custom_url="$1" tmp="/tmp/leigod_cn_dl.txt" urls="" u ok=0
	rm -f "$tmp"
	if [ -n "$custom_url" ]; then
		urls="$custom_url"
	else
		urls="$OSS_GEOIP_DEFAULT_URLS"
	fi
	for u in $urls; do
		if curl -fsSL --connect-timeout 10 --max-time 30 "$u" -o "$tmp" 2>/dev/null && [ -s "$tmp" ]; then
			ok=1
			break
		fi
		rm -f "$tmp"
	done
	if [ "$ok" -ne 1 ]; then
		echo "Failed to download China IP list from all mirrors"
		return 1
	fi
	oss_geoip_import "$tmp"
	local rc=$?
	rm -f "$tmp"
	return "$rc"
}

oss_geoip_status() {
	if [ -s "$OSS_CN_NFT" ]; then
		local cnt mtime
		cnt=$(grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(/[0-9]+)?' "$OSS_CN_NFT" 2>/dev/null | wc -l)
		mtime=$(date -r "$OSS_CN_NFT" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo "")
		printf 'installed|%s|%s\n' "${cnt:-0}" "$mtime"
	else
		echo "missing|0|"
	fi
}

oss_engines_json() {
	local out="{" first=1 name raw src path inst ver
	for name in leigod-oss-core mihomo sing-box clash-rs; do
		raw=$(oss_bin_source "$name" 2>/dev/null || echo "missing:")
		src="${raw%%:*}"
		path="${raw#*:}"
		ver=""
		if [ "$src" != "missing" ]; then
			inst="true"
			ver=$(oss_bin_version "$name" 2>/dev/null || echo "")
		else
			inst="false"
		fi
		ver=$(printf '%s' "$ver" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n' ' ')
		path=$(printf '%s' "$path" | sed 's/\\/\\\\/g; s/"/\\"/g')
		[ "$first" -eq 0 ] && out="${out},"
		first=0
		out="${out}\"${name}\":{\"installed\":${inst},\"source\":\"${src}\",\"path\":\"${path}\",\"version\":\"${ver}\"}"
	done
	printf '%s}' "$out"
}

case "$1" in
	start)        shift; oss_start "$@" ;;
	stop)         oss_stop ;;
	status)       oss_is_running && echo "running" || echo "stopped" ;;
	bytes)        oss_get_bytes ;;
	udp_bytes)    oss_get_udp_bytes ;;
	version)      oss_core_version ;;
	reload_fw)    oss_reload_fw ;;
	find_bin)     oss_find_bin "$2" ;;
	bin_source)   oss_bin_source "$2" ;;
	bin_version)  oss_bin_version "$2" ;;
	engines_json) oss_engines_json ;;
	geoip_fetch)  oss_geoip_fetch "$2" ;;
	geoip_import) oss_geoip_import "$2" ;;
	geoip_status) oss_geoip_status ;;
	*)
		echo "Usage: $0 {start <mode> [tun_engine] <speed_ip> <port> <user> <pass> <macs> <ips> [spares]|stop|status|bytes|version|reload_fw|find_bin|bin_source|bin_version|engines_json|geoip_fetch|geoip_import|geoip_status}" >&2
		exit 1
		;;
esac
