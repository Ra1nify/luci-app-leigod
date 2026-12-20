#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Common runtime, config synchronization, and cleanup helpers for luci-app-leigod.
# shellcheck disable=SC2034  # constants are consumed by callers that source this file

LEIGOD_SBIN_DIR="/usr/sbin/leigod"
LEIGOD_LIB_DIR="/usr/lib/leigod"
LEIGOD_CONFIG_DIR="/etc/config"
LEIGOD_BINARY_PREFIX="acc-gw.router"
LEIGOD_FIREWALL_INI="/etc/config/acc_firewall.ini"
LEIGOD_VERSION_INI="/etc/config/acc_version.ini"
LEIGOD_ACC_INI="/etc/config/accelerator.ini"
LEIGOD_CORE_CONF_TMP="/tmp/acc/acc_core_conf.json"
LEIGOD_CORE_CONF_ETC="/etc/config/acc_core_conf.json"
LEIGOD_MANIFEST="/usr/share/leigod/manifest.sha256"
LEIGOD_UPGRADE_FLAG="/tmp/acc/upgrade_flag"
LEIGOD_WATCHDOG_PID="/var/run/leigod-watchdog.pid"
LEIGOD_WATCHDOG_LOG="/tmp/leigod_watchdog.log"
LEIGOD_INSTALL_LOG="/tmp/leigod_install.log"
LEIGOD_DAEMON_OUT="/usr/sbin/leigod/acc_daemon.out"
LEIGOD_UPGRADE_OUT="/usr/sbin/leigod/acc_upgrade_monitor.out"

# Persist UCI / config files only when a value actually changes.
# Watchdog restarts re-apply identical configuration, which must not wear flash.
LEIGOD_UCI_DIRTY=0

_leigod_uci_set() {
	local key="$1" val="$2" cur
	cur=$(uci -q get "$key" 2>/dev/null)
	[ "$cur" = "$val" ] && return 0
	if uci set "${key}=${val}" 2>/dev/null; then
		LEIGOD_UCI_DIRTY=1
		return 0
	fi
	return 1
}

_leigod_uci_commit() {
	local cfg="$1"
	if [ "$LEIGOD_UCI_DIRTY" -eq 1 ]; then
		uci commit "$cfg" 2>/dev/null || true
		LEIGOD_UCI_DIRTY=0
	fi
}

_leigod_write_if_changed() {
	local target="$1" content="$2" tmp
	if [ -f "$target" ] && [ "$(cat "$target" 2>/dev/null)" = "$content" ]; then
		return 0
	fi
	tmp="${target}.tmp.$$"
	printf '%s\n' "$content" > "$tmp" || { rm -f "$tmp"; return 1; }
	mv -f "$tmp" "$target"
}

_leigod_lvl_num() {
	case "$1" in
		debug) echo 0 ;;
		info)  echo 1 ;;
		warn)  echo 2 ;;
		err)   echo 3 ;;
		none)  echo 99 ;;
		*)     echo 1 ;;
	esac
}

leigod_log() {
	local level="$1" cfg_lvl
	shift
	cfg_lvl=$(uci -q get leigod.base.log_level 2>/dev/null || echo "info")
	[ "$cfg_lvl" = "none" ] && return 0
	[ "$(_leigod_lvl_num "$level")" -lt "$(_leigod_lvl_num "$cfg_lvl")" ] && return 0
	logger -t "luci-app-leigod" -p "daemon.${level}" "$*" 2>/dev/null || true
	printf '[%s] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$level" "$*" >> "$LEIGOD_WATCHDOG_LOG" 2>/dev/null || true
}

leigod_get_arch() {
	local raw endian
	raw=$(uname -m 2>/dev/null)
	case "$raw" in
		x86_64)                         echo "amd64" ;;
		aarch64|aarch64_be)             echo "arm64" ;;
		mips|mips64|mipsel)
			# uname -m is "mips" for both endiannesses; inspect the ELF header.
			endian=$(od -An -t u1 -j 5 -N 1 /bin/busybox 2>/dev/null | tr -d ' ')
			case "$endian" in
				1) echo "mipsel" ;;
				2) echo "mips" ;;
				*) case "$raw" in mips64) echo "mips" ;; *) echo "mipsel" ;; esac ;;
			esac
			;;
		armv7l|armv7hl|armv6l|armv5tel) echo "arm" ;;
		*)                              echo "$raw" ;;
	esac
}

leigod_core_bin() {
	echo "${LEIGOD_SBIN_DIR}/${LEIGOD_BINARY_PREFIX}.$(leigod_get_arch)"
}

leigod_is_installed() {
	[ -x "$(leigod_core_bin)" ]
}

# Match processes via pgrep -f (fast C path) with /proc/<pid>/cmdline fallback
# because 19-char names such as acc-gw.router.arm64 exceed the 15-char comm limit.
leigod_find_pids() {
	local pattern="$1" p cmdline
	if command -v pgrep >/dev/null 2>&1; then
		pgrep -f "$pattern" 2>/dev/null | grep -vx "$$" || true
		return 0
	fi
	for p in /proc/[0-9]*; do
		[ -r "${p}/cmdline" ] || continue
		cmdline=$(tr '\0' ' ' < "${p}/cmdline" 2>/dev/null) || continue
		case "$cmdline" in
			*"$pattern"*) echo "${p#/proc/}" ;;
		esac
	done
}

leigod_find_pids_dual() {
	local p1="$1" p2="$2" p cmdline
	if command -v pgrep >/dev/null 2>&1; then
		for p in $(pgrep -f "$p1" 2>/dev/null); do
			[ "$p" = "$$" ] && continue
			[ -r "/proc/${p}/cmdline" ] || continue
			cmdline=$(tr '\0' ' ' < "/proc/${p}/cmdline" 2>/dev/null) || continue
			case "$cmdline" in
				*"$p2"*) echo "$p" ;;
			esac
		done
		return 0
	fi
	for p in /proc/[0-9]*; do
		[ -r "${p}/cmdline" ] || continue
		cmdline=$(tr '\0' ' ' < "${p}/cmdline" 2>/dev/null) || continue
		case "$cmdline" in
			*"$p1"*)
				case "$cmdline" in
					*"$p2"*) echo "${p#/proc/}" ;;
				esac
				;;
		esac
	done
}

leigod_get_daemon_pid() {
	local arch
	arch=$(leigod_get_arch)
	leigod_find_pids_dual "${LEIGOD_BINARY_PREFIX}.${arch}" "-r daemon" | head -n 1
}

leigod_get_web_pid() {
	local arch
	arch=$(leigod_get_arch)
	leigod_find_pids_dual "${LEIGOD_BINARY_PREFIX}.${arch}" "-r web" | head -n 1
}

leigod_get_worker_pids() {
	local arch
	arch=$(leigod_get_arch)
	leigod_find_pids_dual "${LEIGOD_BINARY_PREFIX}.${arch}" "-r acc"
}

leigod_get_watchdog_pid() {
	if [ -f "$LEIGOD_WATCHDOG_PID" ]; then
		local pid
		pid=$(cat "$LEIGOD_WATCHDOG_PID" 2>/dev/null)
		if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
			echo "$pid"
			return 0
		fi
	fi
	leigod_find_pids "${LEIGOD_LIB_DIR}/watchdog.sh" | head -n 1
}

leigod_is_running() {
	local pid
	pid=$(leigod_get_daemon_pid)
	[ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

leigod_is_watchdog_running() {
	local pid
	pid=$(leigod_get_watchdog_pid)
	[ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

leigod_read_ini() {
	local field="$1" file="${2:-$LEIGOD_FIREWALL_INI}"
	[ -f "$file" ] || return 1
	grep "^${field}=" "$file" 2>/dev/null | head -n 1 | cut -d'=' -f2- | tr -d '\r\n"'
}

leigod_get_lan_ip() {
	local ip=""
	ip=$(uci -q get network.lan.ipaddr 2>/dev/null | awk '{print $1}' | cut -d'/' -f1)
	if [ -z "$ip" ] && command -v ubus >/dev/null 2>&1 && command -v jsonfilter >/dev/null 2>&1; then
		ip=$(ubus call network.interface.lan status 2>/dev/null | jsonfilter -e '@["ipv4-address"][0].address' 2>/dev/null)
	fi
	if [ -z "$ip" ]; then
		ip=$(ip -4 -o addr show dev br-lan 2>/dev/null | awk '{print $4}' | cut -d'/' -f1 | head -n 1)
	fi
	case "$ip" in
		""|"10.20.30.40"|"0.0.0.0"|"127."*)
			return 1
			;;
		*.*.*.*)
			echo "$ip"
			return 0
			;;
		*)
			return 1
			;;
	esac
}

leigod_get_configured_mode() {
	local m
	m=$(uci -q get leigod.base.mode 2>/dev/null)
	case "$m" in
		tproxy|tun) echo "$m"; return 0 ;;
	esac
	m=$(leigod_read_ini mode "$LEIGOD_FIREWALL_INI")
	case "$m" in
		tproxy|tun) echo "$m"; return 0 ;;
	esac
	echo "tproxy"
}

leigod_get_configured_backend() {
	local mode="$1" b
	[ -z "$mode" ] && mode=$(leigod_get_configured_mode)
	# acc-gw TUN mode only supports backend=iptables (NftableMgr has no TUN path)
	if [ "$mode" = "tun" ]; then
		echo "iptables"
		return 0
	fi
	b=$(uci -q get leigod.base.fw_backend 2>/dev/null)
	case "$b" in
		iptables|nftables) echo "$b"; return 0 ;;
	esac
	echo "iptables"
}

leigod_get_control_mode() {
	local cm
	cm=$(uci -q get leigod.base.control_mode 2>/dev/null)
	case "$cm" in
		emulate|revanced) echo "emulate" ;;
		*)                echo "companion" ;;
	esac
}

leigod_get_core_engine() {
	local cm ce
	cm=$(uci -q get leigod.base.control_mode 2>/dev/null)
	if [ "$cm" = "revanced" ]; then
		echo "oss"
		return 0
	fi
	if [ "$(leigod_get_control_mode)" != "emulate" ]; then
		echo "stock"
		return 0
	fi
	ce=$(uci -q get leigod.base.core_engine 2>/dev/null)
	case "$ce" in
		oss) echo "oss" ;;
		*)   echo "stock" ;;
	esac
}

leigod_get_tun_engine() {
	local te
	te=$(uci -q get leigod.base.tun_engine 2>/dev/null)
	case "$te" in
		sing-box|clash-rs) echo "$te" ;;
		*)                 echo "mihomo" ;;
	esac
}

leigod_is_oss_mode() {
	[ "$(leigod_get_control_mode)" = "emulate" ] && [ "$(leigod_get_core_engine)" = "oss" ]
}

leigod_get_running_mode() {
	local pid cmd
	pid=$(leigod_get_daemon_pid)
	if [ -n "$pid" ] && [ -r "/proc/${pid}/cmdline" ]; then
		cmd=$(tr '\0' ' ' < "/proc/${pid}/cmdline" 2>/dev/null)
		case "$cmd" in
			*"-m tun "*|*"-m tun")       echo "tun"; return 0 ;;
			*"-m tproxy "*|*"-m tproxy") echo "tproxy"; return 0 ;;
		esac
	fi
	leigod_get_configured_mode
}

# Idempotently bootstrap /etc/config/accelerator using official release schema.
# Never overwrites existing bind tokens, user_id, or hardware device records.
leigod_ensure_accelerator_uci() {
	local mode="${1:-$(leigod_get_configured_mode)}"
	local tun_val="0" sec

	[ "$mode" = "tun" ] && tun_val="1"
	[ -f /etc/config/accelerator ] || touch /etc/config/accelerator

	LEIGOD_UCI_DIRTY=0
	_leigod_uci_set accelerator.base 'system'
	_leigod_uci_set accelerator.base.url 'https://opapi.xxghh.biz/speed/router/plug/check'
	_leigod_uci_set accelerator.base.heart 'https://opapi.xxghh.biz/speed/router/heartbeat'
	_leigod_uci_set accelerator.base.base_url 'https://opapi.xxghh.biz/speed'
	_leigod_uci_set accelerator.base.channel '2'
	_leigod_uci_set accelerator.base.appid 'nnMobile_d0k3duup'
	_leigod_uci_set accelerator.base.env_mode 'release'
	_leigod_uci_set accelerator.base.tun "$tun_val"

	_leigod_uci_set accelerator.bind 'bind'
	_leigod_uci_set accelerator.device 'hardware'

	for sec in Phone PC Game Unknown Handheld; do
		_leigod_uci_set "accelerator.${sec}" 'acceleration'
	done
	_leigod_uci_commit accelerator
}

# Idempotently allow LAN -> router TCP 5588 (App API) and UDP 6066 (LAN discovery).
leigod_ensure_firewall_ports() {
	local changed=0

	if ! uci -q get firewall.leigod_api_tcp >/dev/null 2>&1; then
		uci set firewall.leigod_api_tcp='rule'
		uci set firewall.leigod_api_tcp.name='Leigod_API_TCP'
		uci set firewall.leigod_api_tcp.src='lan'
		uci set firewall.leigod_api_tcp.proto='tcp'
		uci set firewall.leigod_api_tcp.dest_port='5588'
		uci set firewall.leigod_api_tcp.target='ACCEPT'
		changed=1
	fi

	if ! uci -q get firewall.leigod_discovery_udp >/dev/null 2>&1; then
		uci set firewall.leigod_discovery_udp='rule'
		uci set firewall.leigod_discovery_udp.name='Leigod_Discovery_UDP'
		uci set firewall.leigod_discovery_udp.src='lan'
		uci set firewall.leigod_discovery_udp.proto='udp'
		uci set firewall.leigod_discovery_udp.dest_port='6066'
		uci set firewall.leigod_discovery_udp.target='ACCEPT'
		changed=1
	fi

	if [ "$changed" -eq 1 ]; then
		uci commit firewall 2>/dev/null || true
		/etc/init.d/firewall reload >/dev/null 2>&1 || true
	fi
}

_leigod_write_core_conf_file() {
	local target="$1" acc_mode="$2" tproxy_ip="$3" reset_acc="${4:-0}"
	local dir content acc_json="[]" owner_type="1"

	dir=$(dirname "$target")
	mkdir -p "$dir" 2>/dev/null || return 1

	if [ "$reset_acc" = "0" ] && [ -s "$target" ] && command -v jsonfilter >/dev/null 2>&1; then
		local existing_acc existing_owner
		existing_acc=$(jsonfilter -i "$target" -e '@.acceleration' 2>/dev/null)
		existing_owner=$(jsonfilter -i "$target" -e '@.owner_type' 2>/dev/null)
		[ -n "$existing_acc" ] && acc_json="$existing_acc"
		[ -n "$existing_owner" ] && owner_type="$existing_owner"
	fi

	content=$(printf '{"acc_mode":%s,"acceleration":%s,"owner_type":%s,"tproxy_ip":"%s"}' \
		"$acc_mode" "$acc_json" "$owner_type" "$tproxy_ip")
	_leigod_write_if_changed "$target" "$content"
}

# Single source of truth for synchronizing mode & firewall backend across:
#   1. UCI /etc/config/leigod
#   2. UCI /etc/config/accelerator
#   3. /etc/config/acc_firewall.ini
#   4. /tmp/acc/acc_core_conf.json (and /etc/config/acc_core_conf.json if present)
leigod_sync_mode_config() {
	local mode="${1:-$(leigod_get_configured_mode)}"
	local backend="${2:-$(leigod_get_configured_backend "$mode")}"
	local reset_acc="${3:-0}"
	local lan_ip="" tproxy_ip="" acc_mode="2"

	case "$mode" in
		tproxy|tun) ;;
		*) return 1 ;;
	esac

	if [ "$mode" = "tun" ]; then
		backend="iptables"
		acc_mode="1"
		tproxy_ip=""
	else
		acc_mode="2"
		case "$backend" in
			iptables|nftables) ;;
			*) backend="iptables" ;;
		esac
		lan_ip=$(leigod_get_lan_ip) || {
			leigod_log err "Cannot resolve valid LAN IPv4 address for tproxy mode; refusing fallback to 10.20.30.40"
			return 1
		}
		tproxy_ip="$lan_ip"
	fi

	# 1. Manager UCI
	[ -f /etc/config/leigod ] || touch /etc/config/leigod
	LEIGOD_UCI_DIRTY=0
	_leigod_uci_set leigod.base 'leigod'
	_leigod_uci_set leigod.base.mode "$mode"
	_leigod_uci_set leigod.base.fw_backend "$backend"
	_leigod_uci_commit leigod

	# 2. Official engine UCI
	leigod_ensure_accelerator_uci "$mode"

	# 3. acc_firewall.ini (atomic write, only when content changes)
	mkdir -p "$LEIGOD_CONFIG_DIR" 2>/dev/null || true
	_leigod_write_if_changed "$LEIGOD_FIREWALL_INI" "[firewall]
backend=${backend}
mode=${mode}
tproxy_ip=${tproxy_ip}" || return 1

	# 4. acc_core_conf.json (runtime truth read by daemon before init args)
	_leigod_write_core_conf_file "$LEIGOD_CORE_CONF_TMP" "$acc_mode" "$tproxy_ip" "$reset_acc" || return 1
	if [ -f "$LEIGOD_CORE_CONF_ETC" ]; then
		_leigod_write_core_conf_file "$LEIGOD_CORE_CONF_ETC" "$acc_mode" "$tproxy_ip" "$reset_acc" || true
	fi

	return 0
}

# Disable official procd /etc/init.d/acc shadow path so watchdog.sh is sole supervisor.
leigod_disable_legacy_procd_acc() {
	if [ -f /etc/init.d/acc ]; then
		/etc/init.d/acc stop >/dev/null 2>&1 || true
		/etc/init.d/acc disable >/dev/null 2>&1 || true
	fi
}

leigod_is_module_loaded() {
	[ -d "/sys/module/$1" ] || lsmod 2>/dev/null | grep -q "^$1 "
}

leigod_ensure_modules() {
	local mode="${1:-$(leigod_get_configured_mode)}"
	local backend="${2:-$(leigod_get_configured_backend "$mode")}"
	local modules="" m

	if [ "$mode" = "tproxy" ]; then
		if [ "$backend" = "nftables" ]; then
			modules="nft_tproxy nft_socket"
		else
			modules="nft_tproxy xt_TPROXY nft_compat xt_set ip_set ip_set_hash_net ip_set_list_set"
		fi
	else
		modules="tun nft_compat xt_set ip_set ip_set_hash_net ip_set_list_set iptable_mangle iptable_nat iptable_filter xt_mark"
		mkdir -p /dev/net 2>/dev/null || true
		[ -c /dev/net/tun ] || mknod /dev/net/tun c 10 200 2>/dev/null || true
		chmod 0666 /dev/net/tun 2>/dev/null || true
	fi

	for m in $modules; do
		if ! leigod_is_module_loaded "$m"; then
			modprobe "$m" >/dev/null 2>&1 || true
		fi
	done
}

# Clean accelerator firewall rules, ipsets, policy routes, and orphan tun devices.
# scope:
#   "idle" -> safe cleanup while daemon is running with zero active workers
#   "full" -> complete teardown on stop, mode switch, or uninstall
leigod_clean_rules() {
	local scope="${1:-full}"
	local chain="GAMEACC" tbl built name dev mark table

	if [ "$scope" = "full" ]; then
		if [ -x "${LEIGOD_LIB_DIR}/oss.sh" ]; then
			"${LEIGOD_LIB_DIR}/oss.sh" stop >/dev/null 2>&1 || true
		fi
		for tbl in mangle filter nat; do
			case "$tbl" in
				filter) built="INPUT" ;;
				*)      built="PREROUTING" ;;
			esac
			iptables -t "$tbl" -D "$built" -j "$chain" 2>/dev/null || true
			iptables -t "$tbl" -F "$chain" 2>/dev/null || true
			iptables -t "$tbl" -X "$chain" 2>/dev/null || true
		done

		if command -v nft >/dev/null 2>&1; then
			nft delete table inet tproxy_table 2>/dev/null || true
			nft delete table inet leigod_meter 2>/dev/null || true
		fi
	fi

	if command -v ipset >/dev/null 2>&1; then
		for name in $(ipset list -n 2>/dev/null); do
			# Only Leigod-owned prefixes: never destroy generic proxy_* sets
			# that may belong to another proxy plugin.
			case "$name" in
				direct_*|target_*)
					if [ "$scope" = "full" ]; then
						ipset destroy "$name" 2>/dev/null || ipset flush "$name" 2>/dev/null || true
					else
						ipset flush "$name" 2>/dev/null || true
						ipset destroy "$name" 2>/dev/null || true
					fi
					;;
			esac
		done
	fi

	# Clean stale TUN policy routes (tables 101..105 -> marks 0x101..0x105)
	for table in 101 102 103 104 105; do
		mark="0x${table}"
		while ip rule del fwmark "$mark" lookup "$table" 2>/dev/null; do :; done
		ip route flush table "$table" 2>/dev/null || true
	done

	if [ "$scope" = "full" ]; then
		while ip rule del fwmark 0x99 lookup 99 2>/dev/null; do :; done
		while ip rule del fwmark 0x99 lookup 100 2>/dev/null; do :; done
		ip route flush table 99 2>/dev/null || true
		ip route flush table 100 2>/dev/null || true
	fi

	# Remove dangling tun_* devices
	for dev in tun_Phone tun_PC tun_Game tun_Unknown tun_Handheld; do
		if [ -d "/sys/class/net/${dev}" ]; then
			ip link set "$dev" down 2>/dev/null || true
			ip tuntap del mode tun dev "$dev" 2>/dev/null || true
		fi
	done
}

# Evict pre-existing NSS / conntrack offloaded flows for a newly accelerated client IP.
leigod_flush_nss_conntrack() {
	local ip="$1"
	[ -n "$ip" ] || return 0
	command -v conntrack >/dev/null 2>&1 || return 0
	conntrack -D -s "$ip" >/dev/null 2>&1 || true
	conntrack -D -d "$ip" >/dev/null 2>&1 || true
	leigod_log info "Flushed conntrack/NSS flows for accelerated client ${ip}"
}

# Safe stop order: clean rules first (no blackhole window), SIGUSR1 graceful exit,
# SIGKILL fallback, then second rule sweep.
leigod_graceful_kill_core() {
	local arch pat p found=0
	arch=$(leigod_get_arch)

	leigod_clean_rules full

	for pat in "${LEIGOD_BINARY_PREFIX}.${arch}" "acc_upgrade_monitor"; do
		for p in $(leigod_find_pids "$pat"); do
			kill -USR1 "$p" >/dev/null 2>&1 || true
			found=1
		done
	done

	if [ "$found" -eq 1 ]; then
		sleep 1
		for pat in "${LEIGOD_BINARY_PREFIX}.${arch}" "acc_upgrade_monitor"; do
			for p in $(leigod_find_pids "$pat"); do
				kill -9 "$p" >/dev/null 2>&1 || true
			done
		done
		leigod_clean_rules full
	fi
}

leigod_get_core_version() {
	local ver=""
	ver=$(leigod_read_ini version "$LEIGOD_VERSION_INI")
	if [ -z "$ver" ]; then
		local bin
		bin=$(leigod_core_bin)
		if [ -x "$bin" ]; then
			ver=$("$bin" -v 2>/dev/null | awk '{print $NF}' | head -n 1)
		fi
	fi
	[ -n "$ver" ] && echo "$ver" || echo "unknown"
}

leigod_upgrade_in_progress() {
	local ttl="${LEIGOD_UPGRADE_TTL:-900}"
	[ -f "$LEIGOD_UPGRADE_FLAG" ] || return 1
	local mtime now
	mtime=$(date -r "$LEIGOD_UPGRADE_FLAG" +%s 2>/dev/null)
	now=$(date +%s 2>/dev/null)
	[ -n "$now" ] || return 1
	if [ -z "$mtime" ]; then
		mtime=$(stat -c %Y "$LEIGOD_UPGRADE_FLAG" 2>/dev/null || stat -f %m "$LEIGOD_UPGRADE_FLAG" 2>/dev/null)
	fi
	# If the timestamp cannot be determined, never pause supervision forever.
	[ -n "$mtime" ] || return 1
	[ $((now - mtime)) -lt "$ttl" ]
}

leigod_has_active_acceleration() {
	if [ -n "$(leigod_get_worker_pids)" ]; then
		return 0
	fi
	if [ -s "$LEIGOD_CORE_CONF_TMP" ] && command -v jsonfilter >/dev/null 2>&1; then
		local acc_len
		acc_len=$(jsonfilter -i "$LEIGOD_CORE_CONF_TMP" -e '@.acceleration[0]' 2>/dev/null)
		[ -n "$acc_len" ] && return 0
	fi
	local sec st
	for sec in Phone PC Game Unknown Handheld; do
		st=$(uci -q get "accelerator.${sec}.state" 2>/dev/null)
		[ "$st" = "1" ] && return 0
	done
	return 1
}

leigod_json_escape() {
	printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\r//g' | awk '{printf "%s%s", (NR>1 ? "\\n" : ""), $0}'
}
