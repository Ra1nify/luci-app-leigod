#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Shared pre-uninstall tasks for both APK and IPK packaging paths.
[ -n "${IPKG_INSTROOT}" ] && exit 0

if [ -x /etc/init.d/leigod ]; then
	/etc/init.d/leigod stop 2>/dev/null || true
	/etc/init.d/leigod disable 2>/dev/null || true
fi

# Remove LAN discovery/control rules we added to /etc/config/firewall.
if command -v uci >/dev/null 2>&1; then
	if uci -q get firewall.leigod_api_tcp >/dev/null 2>&1 || uci -q get firewall.leigod_discovery_udp >/dev/null 2>&1; then
		uci -q delete firewall.leigod_api_tcp 2>/dev/null || true
		uci -q delete firewall.leigod_discovery_udp 2>/dev/null || true
		uci commit firewall 2>/dev/null || true
	fi
fi
exit 0
