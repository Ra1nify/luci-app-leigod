#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Shared post-install tasks for both APK and IPK packaging paths.
# Invoked by the package postinst wrapper after the payload is unpacked.
[ -n "${IPKG_INSTROOT}" ] && exit 0

chmod 0755 /etc/init.d/leigod /etc/uci-defaults/99-luci-app-leigod /usr/libexec/rpcd/luci.leigod \
	/usr/lib/leigod/watchdog.sh /usr/lib/leigod/oss.sh /usr/lib/leigod/core-installer.sh /usr/lib/leigod/client.uc \
	/etc/hotplug.d/firewall/99-leigod 2>/dev/null || true
ln -sf /tmp/leigod_qr.jpg /www/luci-static/resources/leigod/qr.jpg 2>/dev/null || true
rm -f /www/luci-static/resources/view/leigod/control.js /usr/lib/leigod/revanced.sh /usr/lib/leigod/leigod-rv-bridge 2>/dev/null || true

if command -v uci >/dev/null 2>&1; then
	cm=$(uci -q get leigod.base.control_mode 2>/dev/null || true)
	case "$cm" in
		revanced) uci set leigod.base.control_mode='emulate'; uci set leigod.base.core_engine='oss'; uci commit leigod 2>/dev/null || true ;;
		pc_luci) uci set leigod.base.control_mode='emulate'; uci commit leigod 2>/dev/null || true ;;
		mobile_app|"") uci set leigod.base.control_mode='companion'; uci commit leigod 2>/dev/null || true ;;
	esac
fi

if [ -f /usr/lib/leigod/common.sh ]; then
	# shellcheck disable=SC1091  # target path only exists on the router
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
	for sid in $(ubus call session list 2>/dev/null | jsonfilter -e '@[*].ubus_rpc_session' 2>/dev/null); do
		[ "$sid" = "00000000000000000000000000000000" ] && continue
		ubus call session grant "{\"ubus_rpc_session\":\"$sid\",\"scope\":\"ubus\",\"objects\":[[\"luci.leigod\",\"*\"]]}" >/dev/null 2>&1 || true
	done
fi
exit 0
