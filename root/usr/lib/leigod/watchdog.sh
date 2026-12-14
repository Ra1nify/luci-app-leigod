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
STATE_FILE="/tmp/leigod_watchdog.state"
ACC_IPS_FILE="/tmp/leigod_active_ips.state"
IDLE_TICKS=0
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
					target_*|direct_*|proxy_*) need_clean=1; break ;;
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

leigod_disable_legacy_procd_acc
leigod_log info "Watchdog started (pid=$$, interval=${INTERVAL}s)"

while true; do
	_rotate_log "$LEIGOD_WATCHDOG_LOG"
	_rotate_log "$LEIGOD_DAEMON_OUT"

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

	_check_nss_flush
	_check_idle_residual

	sleep "$INTERVAL"
done
