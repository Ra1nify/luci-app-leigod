#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Sole supervisor watchdog for luci-app-leigod.
# Responsibilities:
#   1. Supervise acc-gw.router.<arch> (-r daemon) and acc_upgrade_monitor (-r upgrade)
#   2. Enforce exponential backoff + rule cleanup circuit breaker on crash loops
#   3. Respect /tmp/acc/upgrade_flag during engine self-upgrade
#   4. Debounced SmileLife idle residual cleanup (prevent linkdown tun / ipset blackholes)
#   5. NSS conntrack flow eviction whenever a new client IP enters acceleration

# shellcheck source=/dev/null
. /usr/lib/leigod/common.sh

INTERVAL="${LEIGOD_WATCHDOG_INTERVAL:-10}"
# Idle threshold as a sustained byte rate. Platform background traffic
# (EA/Steam/etc.) alone measures ~1-4KB/s on accelerated devices, so the
# old fixed 1500B/tick never fired; game traffic is well above this rate.
IDLE_RATE_BPS="${LEIGOD_IDLE_RATE_BPS:-6400}"
START_GUARD_SEEN_BYTES=524288
# A tick counts as idle only when total ACC rate is low AND UDP ACC traffic
# is essentially absent (<1KB/tick). Lobby presence/signaling keeps small
# UDP flows alive, which distinguishes "in lobby" from "away".
UDP_QUIET_TICK_BYTES=1024
UDP_STARTED_TICK_BYTES=8192
STATE_FILE="/tmp/leigod_watchdog.state"
ACC_IPS_FILE="/tmp/leigod_active_ips.state"
PC_STATE_FILE="/tmp/leigod_pc_state.json"
IDLE_METER_FILE="/tmp/leigod_idle_meter.state"
START_GUARD_FILE="/tmp/leigod_start_guard.state"
IDLE_TICKS=0
KEEPALIVE_TICKS=0
TUNNEL_IDLE_SECS=0
LAST_TUNNEL_BYTES=-1
LAST_UDP_BYTES=-1
IDLE_WARNED=0
METER_IPS_SIG=""
RESTART_COUNT=0
WINDOW_START=0
BACKOFF_SEC=0
STABLE_SINCE=0

_cleanup_pid() {
	rm -f "$LEIGOD_WATCHDOG_PID" 2>/dev/null || true
}

# Singleton lock
if [ -f "$LEIGOD_WATCHDOG_PID" ]; then
	old_pid=$(cat "$LEIGOD_WATCHDOG_PID" 2>/dev/null)
	if [ -n "$old_pid" ] && [ "$old_pid" != "$$" ] && kill -0 "$old_pid" 2>/dev/null; then
		exit 0
	fi
fi
mkdir -p "$(dirname "$LEIGOD_WATCHDOG_PID")" 2>/dev/null || true
echo "$$" > "$LEIGOD_WATCHDOG_PID"
trap '_cleanup_pid; exit 0' INT TERM EXIT

_rotate_log() {
	local f="$1" max="${2:-131072}" sz
	[ -f "$f" ] || return 0
	sz=$(wc -c < "$f" 2>/dev/null)
	if [ -n "$sz" ] && [ "$sz" -gt "$max" ]; then
		mv -f "$f" "${f}.1" 2>/dev/null || : > "$f"
	fi
}

_start_daemon() {
	local bin mode backend tproxy_ip args nohup_cmd=""
	bin=$(leigod_core_bin)
	[ -x "$bin" ] || {
		leigod_log err "Core binary missing: ${bin}"
		return 1
	}

	mode=$(leigod_get_configured_mode)
	backend=$(leigod_get_configured_backend "$mode")

	if ! leigod_sync_mode_config "$mode" "$backend" 0; then
		leigod_log err "Mode config sync failed (mode=${mode}, backend=${backend}); skipping launch"
		return 1
	fi

	leigod_ensure_modules "$mode" "$backend"
	tproxy_ip=$(leigod_read_ini tproxy_ip "$LEIGOD_FIREWALL_INI")

	args="-r daemon -m ${mode} -p 5588"
	if [ "$mode" = "tproxy" ] && [ -n "$tproxy_ip" ]; then
		args="${args} -l ${tproxy_ip}"
	fi

	command -v nohup >/dev/null 2>&1 && nohup_cmd="nohup"
	leigod_log info "Launching core daemon: ${bin} ${args}"
	# shellcheck disable=SC2086  # args is an intentionally word-split option string
	${nohup_cmd} "$bin" ${args} >> "$LEIGOD_DAEMON_OUT" 2>&1 &
	return 0
}

_start_upgrade_monitor() {
	local upg="${LEIGOD_SBIN_DIR}/acc_upgrade_monitor" nohup_cmd=""
	[ -x "$upg" ] || return 0
	command -v nohup >/dev/null 2>&1 && nohup_cmd="nohup"
	${nohup_cmd} "$upg" -r upgrade >> "$LEIGOD_UPGRADE_OUT" 2>&1 &
	leigod_log info "Launched acc_upgrade_monitor"
}

_record_restart_and_backoff() {
	local now
	now=$(date +%s 2>/dev/null || echo 0)

	if [ "$WINDOW_START" -eq 0 ] || [ $((now - WINDOW_START)) -gt 120 ]; then
		WINDOW_START="$now"
		RESTART_COUNT=1
		BACKOFF_SEC=0
	else
		RESTART_COUNT=$((RESTART_COUNT + 1))
	fi

	STABLE_SINCE=0

	if [ "$RESTART_COUNT" -ge 5 ]; then
		if [ "$BACKOFF_SEC" -eq 0 ]; then
			BACKOFF_SEC=15
		else
			BACKOFF_SEC=$((BACKOFF_SEC * 2))
			[ "$BACKOFF_SEC" -gt 300 ] && BACKOFF_SEC=300
		fi
		leigod_log err "Crash loop detected (${RESTART_COUNT} restarts in 120s); cleaning rules to protect LAN and backing off ${BACKOFF_SEC}s"
		leigod_clean_rules full
	fi

	printf 'restarts=%s\nbackoff=%s\nwindow_start=%s\n' "$RESTART_COUNT" "$BACKOFF_SEC" "$WINDOW_START" > "$STATE_FILE" 2>/dev/null || true
}

_check_nss_flush() {
	local nss_enabled
	nss_enabled=$(uci -q get leigod.base.nss_flush 2>/dev/null)
	[ "$nss_enabled" = "0" ] && return 0

	local cur_ips="" s ip
	if command -v ipset >/dev/null 2>&1; then
		for s in $(ipset list -n 2>/dev/null); do
			case "$s" in
				target_*)
					cur_ips="${cur_ips} $(ipset list "$s" 2>/dev/null | awk '/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/{print $1}')"
					;;
			esac
		done
	fi

	if command -v nft >/dev/null 2>&1 && nft list table inet tproxy_table >/dev/null 2>&1; then
		local nft_ips
		nft_ips=$(nft list table inet tproxy_table 2>/dev/null | awk '/elements = \{/{flag=1} flag{print} /\}/{flag=0}' | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}')
		[ -n "$nft_ips" ] && cur_ips="${cur_ips} ${nft_ips}"
	fi

	local tmp_ips="${ACC_IPS_FILE}.tmp.$$"
	: > "$tmp_ips"
	for ip in $cur_ips; do
		echo "$ip" >> "$tmp_ips"
	done
	sort -u "$tmp_ips" -o "$tmp_ips" 2>/dev/null || true

	if [ -s "$tmp_ips" ]; then
		while read -r ip; do
			[ -n "$ip" ] || continue
			if [ ! -f "$ACC_IPS_FILE" ] || ! grep -qx "$ip" "$ACC_IPS_FILE" 2>/dev/null; then
				leigod_flush_nss_conntrack "$ip"
			fi
		done < "$tmp_ips"
	fi

	mv -f "$tmp_ips" "$ACC_IPS_FILE" 2>/dev/null || rm -f "$tmp_ips"
}

_check_idle_residual() {
	if leigod_has_active_acceleration; then
		IDLE_TICKS=0
		return 0
	fi

	IDLE_TICKS=$((IDLE_TICKS + 1))
	# Require 2 consecutive idle ticks (~20s) to avoid racing an active startAcc transition
	if [ "$IDLE_TICKS" -ge 2 ]; then
		local need_clean=0 dev s
		for dev in tun_Phone tun_PC tun_Game tun_Unknown tun_Handheld; do
			[ -d "/sys/class/net/${dev}" ] && need_clean=1
		done
		if [ "$need_clean" -eq 0 ] && command -v ipset >/dev/null 2>&1; then
			for s in $(ipset list -n 2>/dev/null); do
				case "$s" in
					target_*|direct_*) need_clean=1; break ;;
				esac
			done
		fi
		if [ "$need_clean" -eq 0 ]; then
			if ip rule show 2>/dev/null | grep -qE 'fwmark 0x10[1-5]'; then
				need_clean=1
			fi
		fi

		if [ "$need_clean" -eq 1 ]; then
			leigod_log info "Idle residual state detected with zero active workers; cleaning stale ipsets/routes/tun"
			leigod_clean_rules idle
		fi
		IDLE_TICKS=0
	fi
}

_check_tun_linkup() {
	local mode
	mode=$(leigod_get_configured_mode)
	[ "$mode" = "tun" ] || return 0
	[ -n "$(leigod_get_worker_pids)" ] || return 0

	local pair dev tbl idx mark state
	for pair in "tun_Phone:101:1" "tun_PC:102:2" "tun_Game:103:3" "tun_Unknown:104:4" "tun_Handheld:105:5"; do
		dev="${pair%%:*}"
		tbl="${pair#*:}"; tbl="${tbl%%:*}"
		idx="${pair##*:}"
		mark="0x${tbl}"
		[ -d "/sys/class/net/${dev}" ] || continue
		state=$(cat "/sys/class/net/${dev}/operstate" 2>/dev/null || echo "down")
		if [ "$state" = "down" ] || ! ip rule show 2>/dev/null | grep -q "fwmark ${mark} "; then
			ip addr replace "10.10.${idx}.1/30" dev "$dev" 2>/dev/null || true
			ip link set "$dev" up 2>/dev/null || true
			ip route replace default dev "$dev" table "$tbl" 2>/dev/null || true
			if ! ip rule show 2>/dev/null | grep -q "fwmark ${mark} "; then
				ip rule add fwmark "$mark" pref "$tbl" lookup "$tbl" 2>/dev/null || true
			fi
			sysctl -w "net.ipv4.conf.${dev}.rp_filter=0" >/dev/null 2>&1 || true
			leigod_log info "Repaired TUN interface ${dev} (up, table ${tbl}, fwmark ${mark})"
		fi
	done
}

_reset_tunnel_meter() {
	TUNNEL_IDLE_SECS=0
	LAST_TUNNEL_BYTES=-1
	LAST_UDP_BYTES=-1
	IDLE_WARNED=0
	METER_IPS_SIG=""
	rm -f "$IDLE_METER_FILE" 2>/dev/null || true
	if command -v nft >/dev/null 2>&1; then
		nft delete table inet leigod_meter 2>/dev/null || true
	fi
}

_read_idle_cfg() {
	local en to
	en=$(uci -q get leigod.base.idle_stop 2>/dev/null || echo "0")
	[ "$en" = "1" ] || return 1
	to=$(uci -q get leigod.base.idle_timeout 2>/dev/null || echo "300")
	case "$to" in
		""|*[!0-9]*) to=300 ;;
	esac
	[ "$to" -lt 15 ] && to=15
	printf '%s' "$to"
}

# Shared byte-delta evaluator for both Stock nft meter and OSS Core counters.
# Args: total_bytes udp_bytes(or "") idle_timeout label fallback
# Two-stage: warn at idle_timeout, stop at 3x idle_timeout. A tick only
# counts toward idle when the total ACC rate is low AND (when known) UDP
# ACC traffic is essentially absent, so lobby presence keeps it alive.
_eval_idle_autostop() {
	local cur_bytes="$1" cur_udp="$2" idle_timeout="$3" label="$4" fallback="$5" delta udp_delta=0 udp_known=0 warn_stop
	case "$cur_bytes" in
		""|*[!0-9]*) return 0 ;;
	esac

	if [ "$LAST_TUNNEL_BYTES" -lt 0 ] || [ "$cur_bytes" -lt "$LAST_TUNNEL_BYTES" ]; then
		delta=0
	else
		delta=$((cur_bytes - LAST_TUNNEL_BYTES))
	fi
	LAST_TUNNEL_BYTES="$cur_bytes"

	case "$cur_udp" in
		""|*[!0-9]*) ;;
		*)
			udp_known=1
			if [ "$LAST_UDP_BYTES" -ge 0 ] && [ "$cur_udp" -ge "$LAST_UDP_BYTES" ]; then
				udp_delta=$((cur_udp - LAST_UDP_BYTES))
			fi
			LAST_UDP_BYTES="$cur_udp"
			;;
	esac

	if [ "$delta" -lt $((IDLE_RATE_BPS * INTERVAL)) ] && { [ "$udp_known" -eq 0 ] || [ "$udp_delta" -lt "$UDP_QUIET_TICK_BYTES" ]; }; then
		TUNNEL_IDLE_SECS=$((TUNNEL_IDLE_SECS + INTERVAL))
	else
		TUNNEL_IDLE_SECS=0
		IDLE_WARNED=0
	fi

	warn_stop=$((idle_timeout * 3))
	if [ "$TUNNEL_IDLE_SECS" -ge "$idle_timeout" ] && [ "$IDLE_WARNED" -eq 0 ] && [ "$TUNNEL_IDLE_SECS" -lt "$warn_stop" ]; then
		IDLE_WARNED=1
		leigod_log warn "${label}: idle for ${TUNNEL_IDLE_SECS}s (threshold ${idle_timeout}s); will stop at ${warn_stop}s if still no game traffic"
	fi

	printf 'bytes=%s\ndelta=%s\nidle_secs=%s\ntimeout=%s\ninterval=%s\nwarn=%s\nudp_delta=%s\n' "$cur_bytes" "$delta" "$TUNNEL_IDLE_SECS" "$idle_timeout" "$INTERVAL" "$IDLE_WARNED" "$udp_delta" > "$IDLE_METER_FILE" 2>/dev/null || true

	if [ "$TUNNEL_IDLE_SECS" -ge "$warn_stop" ]; then
		leigod_log warn "${label}: no game traffic for ${TUNNEL_IDLE_SECS}s (stop threshold ${warn_stop}s); stopping acceleration and pausing timer"
		_reset_tunnel_meter
		if command -v ucode >/dev/null 2>&1 && [ -f "${LEIGOD_LIB_DIR}/client.uc" ]; then
			printf '{"auto_pause":true}\n' | ucode "${LEIGOD_LIB_DIR}/client.uc" stop_acc >/dev/null 2>&1 || true
		elif [ "$fallback" = "oss" ]; then
			"${LEIGOD_LIB_DIR}/oss.sh" stop >/dev/null 2>&1 || true
		else
			leigod_clean_rules full
			leigod_graceful_kill_core
		fi
	fi
}

_check_idle_traffic_autostop() {
	local idle_timeout
	idle_timeout=$(_read_idle_cfg) || {
		[ -n "$METER_IPS_SIG" ] && _reset_tunnel_meter
		return 0
	}

	if [ -z "$(leigod_get_worker_pids)" ] || [ ! -s "$LEIGOD_CORE_CONF_TMP" ]; then
		[ -n "$METER_IPS_SIG" ] && _reset_tunnel_meter
		return 0
	fi

	command -v nft >/dev/null 2>&1 || return 0

	local ips
	ips=$(grep -oE '@[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+:[0-9]+' "$LEIGOD_CORE_CONF_TMP" 2>/dev/null | tr -d '@' | cut -d: -f1 | sort -u | tr '\n' ',' | sed 's/,$//')
	[ -n "$ips" ] || return 0

	if [ "$ips" != "$METER_IPS_SIG" ] || ! nft list table inet leigod_meter >/dev/null 2>&1; then
		nft delete table inet leigod_meter 2>/dev/null || true
		nft "add table inet leigod_meter; add counter inet leigod_meter tunnel_bytes; add chain inet leigod_meter out { type filter hook output priority 0; policy accept; ip daddr { ${ips} } counter name tunnel_bytes; }; add chain inet leigod_meter in { type filter hook input priority 0; policy accept; ip saddr { ${ips} } counter name tunnel_bytes; }" >/dev/null 2>&1 || return 0
		METER_IPS_SIG="$ips"
		LAST_TUNNEL_BYTES=0
		LAST_UDP_BYTES=-1
		TUNNEL_IDLE_SECS=0
		IDLE_WARNED=0
		printf 'bytes=0\ndelta=0\nidle_secs=0\ntimeout=%s\ninterval=%s\nwarn=0\nudp_delta=0\n' "$idle_timeout" "$INTERVAL" > "$IDLE_METER_FILE" 2>/dev/null || true
		return 0
	fi

	local cur_bytes
	cur_bytes=$(nft list counter inet leigod_meter tunnel_bytes 2>/dev/null | awk '/bytes/{for(i=1;i<=NF;i++) if($i=="bytes") print $(i+1)}' | head -n 1)
	_eval_idle_autostop "$cur_bytes" "" "$idle_timeout" "Stock Core" "stock"
}

_check_oss_idle_autostop() {
	local idle_timeout
	idle_timeout=$(_read_idle_cfg) || {
		[ -n "$METER_IPS_SIG" ] && _reset_tunnel_meter
		return 0
	}

	if [ "$("${LEIGOD_LIB_DIR}/oss.sh" status 2>/dev/null)" != "running" ]; then
		[ -n "$METER_IPS_SIG" ] && _reset_tunnel_meter
		return 0
	fi

	METER_IPS_SIG="oss"
	local cur_bytes cur_udp
	cur_bytes=$("${LEIGOD_LIB_DIR}/oss.sh" bytes 2>/dev/null || echo "0")
	cur_udp=$("${LEIGOD_LIB_DIR}/oss.sh" udp_bytes 2>/dev/null)
	_eval_idle_autostop "${cur_bytes:-0}" "$cur_udp" "$idle_timeout" "OSS Core" "oss"
}

# Startup guard: if the game produces no traffic within start_timeout seconds
# after acceleration starts, stop acceleration and pause the account timer.
_read_start_guard_cfg() {
	local en to
	en=$(uci -q get leigod.base.start_guard 2>/dev/null)
	[ "$en" = "1" ] || return 1
	to=$(uci -q get leigod.base.start_timeout 2>/dev/null)
	case "$to" in ""|*[!0-9]*) to=600 ;; esac
	[ "$to" -lt 15 ] && to=15
	[ "$to" -gt 7200 ] && to=7200
	printf '%s' "$to"
}

_guard_bytes() {
	if leigod_is_oss_mode; then
		"${LEIGOD_LIB_DIR}/oss.sh" bytes 2>/dev/null
	else
		nft list counter inet leigod_meter tunnel_bytes 2>/dev/null | awk '/bytes/{for(i=1;i<=NF;i++) if($i=="bytes") print $(i+1)}' | head -n 1
	fi
}

_guard_udp_bytes() {
	if leigod_is_oss_mode; then
		"${LEIGOD_LIB_DIR}/oss.sh" udp_bytes 2>/dev/null
	fi
}

_check_start_guard() {
	local timeout armed seen last last_udp acc_lines started sess_start cur cur_udp udp_delta=0 lines now active=0 cur_start
	timeout=$(_read_start_guard_cfg) || { rm -f "$START_GUARD_FILE"; return 0; }
	[ "$(leigod_get_control_mode)" = "emulate" ] || { rm -f "$START_GUARD_FILE"; return 0; }

	if leigod_is_oss_mode; then
		[ "$("${LEIGOD_LIB_DIR}/oss.sh" status 2>/dev/null)" = "running" ] && active=1
	else
		leigod_is_running && active=1
	fi
	if [ "$active" -eq 0 ]; then
		rm -f "$START_GUARD_FILE"
		return 0
	fi

	armed=0; seen=0; last=-1; last_udp=-1; acc_lines=-1; started=0; sess_start=0
	if [ -f "$START_GUARD_FILE" ]; then
		armed=$(sed -n 's/^armed_at=//p' "$START_GUARD_FILE" 2>/dev/null | head -n1)
		seen=$(sed -n 's/^seen=//p' "$START_GUARD_FILE" 2>/dev/null | head -n1)
		last=$(sed -n 's/^last_bytes=//p' "$START_GUARD_FILE" 2>/dev/null | head -n1)
		last_udp=$(sed -n 's/^last_udp_bytes=//p' "$START_GUARD_FILE" 2>/dev/null | head -n1)
		acc_lines=$(sed -n 's/^acc_lines=//p' "$START_GUARD_FILE" 2>/dev/null | head -n1)
		started=$(sed -n 's/^started=//p' "$START_GUARD_FILE" 2>/dev/null | head -n1)
		sess_start=$(sed -n 's/^sess_start=//p' "$START_GUARD_FILE" 2>/dev/null | head -n1)
	fi
	case "$armed" in ""|*[!0-9]*) armed=0 ;; esac
	case "$seen" in ""|*[!0-9]*) seen=0 ;; esac
	case "$last" in ""|*[!0-9]*) last=-1 ;; esac
	case "$last_udp" in ""|*[!0-9]*) last_udp=-1 ;; esac
	case "$acc_lines" in ""|*[!0-9]*) acc_lines=-1 ;; esac
	case "$started" in ""|*[!0-9]*) started=0 ;; esac
	case "$sess_start" in ""|*[!0-9]*) sess_start=0 ;; esac

	now=$(date +%s 2>/dev/null || echo 0)

	# Re-arm when a new acceleration session has started.
	cur_start=$(jsonfilter -i "$PC_STATE_FILE" -e '@.started_at' 2>/dev/null)
	case "$cur_start" in ""|*[!0-9]*) cur_start=0 ;; esac
	if [ "$cur_start" -gt 0 ] && [ "$cur_start" -gt "$sess_start" ]; then
		armed=$now; seen=0; last=-1; last_udp=-1; acc_lines=-1; started=0; sess_start=$cur_start
	fi

	[ "$started" -eq 1 ] && return 0
	[ "$armed" -gt 0 ] || armed=$now

	cur=$(_guard_bytes)
	case "$cur" in ""|*[!0-9]*) cur="" ;; esac
	cur_udp=$(_guard_udp_bytes)
	case "$cur_udp" in ""|*[!0-9]*) cur_udp="" ;; esac
	local tick_delta=0
	if [ -n "$cur" ]; then
		if [ "$last" -ge 0 ] && [ "$cur" -ge "$last" ]; then
			tick_delta=$((cur - last))
			seen=$((seen + tick_delta))
		fi
		last=$cur
		if [ -n "$cur_udp" ]; then
			if [ "$last_udp" -ge 0 ] && [ "$cur_udp" -ge "$last_udp" ]; then
				udp_delta=$((cur_udp - last_udp))
			fi
			last_udp=$cur_udp
		fi
	else
		# No byte counter (stock core without the idle meter): treat a burst
		# of new ACC log lines as evidence that game traffic has started.
		lines=$(grep -c 'is_acc(1)' /tmp/acc/log/acc_PC.log 2>/dev/null)
		case "$lines" in ""|*[!0-9]*) lines=0 ;; esac
		if [ "$acc_lines" -lt 0 ] || [ "$lines" -lt "$acc_lines" ]; then
			acc_lines=$lines
		elif [ "$lines" -gt "$acc_lines" ]; then
			seen=$((seen + (lines - acc_lines) * 1024))
			if [ $((lines - acc_lines)) -ge 16 ]; then
				started=1
			fi
			acc_lines=$lines
		fi
	fi

	# Started = one tick at game-traffic rate, enough cumulative bytes, or
	# a tick with meaningful UDP ACC traffic (in-game/lobby presence).
	# Background platform traffic alone stays below all thresholds.
	if [ "$tick_delta" -ge $((IDLE_RATE_BPS * INTERVAL)) ]; then
		started=1
	fi
	if [ "$udp_delta" -ge "$UDP_STARTED_TICK_BYTES" ]; then
		started=1
	fi
	[ "$seen" -ge "$START_GUARD_SEEN_BYTES" ] && started=1

	if [ "$started" -eq 0 ] && [ $((now - armed)) -ge "$timeout" ]; then
		leigod_log warn "Startup guard: no game traffic within ${timeout}s; stopping acceleration and pausing timer"
		rm -f "$START_GUARD_FILE"
		if command -v ucode >/dev/null 2>&1 && [ -f "${LEIGOD_LIB_DIR}/client.uc" ]; then
			printf '{"auto_pause":true}\n' | ucode "${LEIGOD_LIB_DIR}/client.uc" stop_acc >/dev/null 2>&1 || true
		fi
		return 0
	fi

	printf 'armed_at=%s\nseen=%s\nlast_bytes=%s\nlast_udp_bytes=%s\nacc_lines=%s\nstarted=%s\nsess_start=%s\ntimeout=%s\n' \
		"$armed" "$seen" "$last" "$last_udp" "$acc_lines" "$started" "$sess_start" "$timeout" > "$START_GUARD_FILE" 2>/dev/null || true
}

_check_pc_keepalive() {
	[ -f "$PC_STATE_FILE" ] || { KEEPALIVE_TICKS=0; return 0; }
	local is_oss=0
	leigod_is_oss_mode && is_oss=1
	if [ "$is_oss" -eq 1 ]; then
		[ "$("${LEIGOD_LIB_DIR}/oss.sh" status 2>/dev/null)" = "running" ] || return 0
	else
		[ -n "$(leigod_get_worker_pids)" ] || return 0
	fi
	KEEPALIVE_TICKS=$((KEEPALIVE_TICKS + 1))
	# Every 2 ticks (~20s) sync dynamic MAC -> IP mappings into active sets (stock emulate only; OSS matches MAC directly)
	if [ "$is_oss" -eq 0 ] && [ $((KEEPALIVE_TICKS % 2)) -eq 0 ] && command -v ucode >/dev/null 2>&1 && [ -f "${LEIGOD_LIB_DIR}/client.uc" ]; then
		ucode "${LEIGOD_LIB_DIR}/client.uc" sync_active_devices >/dev/null 2>&1 || true
	fi
	# Every 12 ticks (~120s) send Windows-protocol speedtoken keepalive
	if [ "$KEEPALIVE_TICKS" -ge 12 ]; then
		KEEPALIVE_TICKS=0
		if command -v ucode >/dev/null 2>&1 && [ -f "${LEIGOD_LIB_DIR}/client.uc" ]; then
			ucode "${LEIGOD_LIB_DIR}/client.uc" keepalive >/dev/null 2>&1 || true
		fi
	fi
}

leigod_disable_legacy_procd_acc
leigod_log info "Watchdog started (pid=$$, interval=${INTERVAL}s)"

while true; do
	_rotate_log "$LEIGOD_WATCHDOG_LOG"
	_rotate_log "$LEIGOD_DAEMON_OUT"
	_check_start_guard

	if leigod_is_oss_mode; then
		_check_oss_idle_autostop
		_check_pc_keepalive
		sleep "$INTERVAL"
		continue
	fi

	if leigod_upgrade_in_progress; then
		leigod_log info "Engine upgrade flag active; pausing supervision"
		sleep "$INTERVAL"
		continue
	fi

	if ! leigod_is_running; then
		_record_restart_and_backoff
		if [ "$BACKOFF_SEC" -gt 0 ]; then
			sleep "$BACKOFF_SEC"
		fi
		_start_daemon
		sleep 3
	else
		now=$(date +%s 2>/dev/null || echo 0)
		if [ "$STABLE_SINCE" -eq 0 ]; then
			STABLE_SINCE="$now"
		elif [ $((now - STABLE_SINCE)) -ge 120 ] && [ "$RESTART_COUNT" -gt 0 ]; then
			RESTART_COUNT=0
			BACKOFF_SEC=0
			WINDOW_START=0
			printf 'restarts=0\nbackoff=0\nwindow_start=0\n' > "$STATE_FILE" 2>/dev/null || true
		fi
	fi

	if [ -z "$(leigod_find_pids acc_upgrade_monitor)" ]; then
		_start_upgrade_monitor
	fi

	_check_tun_linkup
	_check_nss_flush
	_check_idle_residual
	_check_idle_traffic_autostop
	_check_pc_keepalive

	sleep "$INTERVAL"
done
