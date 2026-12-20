#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Embedded core installer and uninstaller for luci-app-leigod.
# Downloads only the proprietary binary bundle (with SHA-256 verification and offline
# cache fallback) while keeping all init, watchdog, hotplug, and UCI control inside
# luci-app-leigod.

# shellcheck source=/dev/null
. /usr/lib/leigod/common.sh

DEFAULT_CDN_BASE="${DOWNLOAD_BASE_URL:-http://119.3.40.126/router_plugin_new}"
OFFLINE_CACHE_DIRS="/etc/leigod/cache /tmp/leigod-offline"

_ilog() {
	printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*" | tee -a "$LEIGOD_INSTALL_LOG"
}

_manifest_hash() {
	local key="$1"
	[ -f "$LEIGOD_MANIFEST" ] || return 1
	awk -v k="$key" '$1 !~ /^#/ && $2 == k {print $1; exit}' "$LEIGOD_MANIFEST"
}

_verify_sha256() {
	local file="$1" expected="$2" actual
	[ -n "$expected" ] || return 1
	if ! command -v sha256sum >/dev/null 2>&1; then
		_ilog "Error: sha256sum not available; refusing to install unverified core"
		return 1
	fi
	actual=$(sha256sum "$file" 2>/dev/null | awk '{print $1}')
	if [ "$actual" != "$expected" ]; then
		_ilog "SHA-256 mismatch for ${file}: expected=${expected}, actual=${actual}"
		return 1
	fi
	_ilog "SHA-256 verified: ${file}"
	return 0
}

_write_accelerator_ini() {
	local out="$LEIGOD_ACC_INI" tmp="${LEIGOD_ACC_INI}.tmp.$$"
	mkdir -p "$LEIGOD_CONFIG_DIR" 2>/dev/null || return 1
	cat > "$tmp" <<'EOF'
[base]
url="https://opapi.xxghh.biz/speed/router/plug/check"
channel="2"
appid="nnMobile_d0k3duup"
heart="https://opapi.xxghh.biz/speed/router/heartbeat"
base_url="https://opapi.xxghh.biz/speed"
env_mode=release

[update]
domain="https://opapi.xxghh.biz/nn-version/version/plug/upgrade"

[device]
EOF
	mv -f "$tmp" "$out"
}

_deploy_runtime_uninstaller() {
	local dst="${LEIGOD_SBIN_DIR}/leigod_uninstall.sh"
	cat > "$dst" <<'EOF'
#!/bin/sh
# Invoked by acc-gw HttpApiHandler uninstallEngine; delegates to luci-app-leigod.
exec /usr/lib/leigod/core-installer.sh uninstall
EOF
	chmod 0755 "$dst"
}

do_install() {
	local offline_path="" skip_verify=0
	while [ $# -gt 0 ]; do
		case "$1" in
			--offline)
				offline_path="$2"
				shift 2
				;;
			--skip-verify)
				skip_verify=1
				shift
				;;
			*)
				shift
				;;
		esac
	done

	: > "$LEIGOD_INSTALL_LOG"
	local arch bundle_name tmp_tar tmp_extract avail
	arch=$(leigod_get_arch)
	case "$arch" in
		arm64|amd64|arm|mipsel) ;;
		*)
			_ilog "Unsupported architecture: ${arch}"
			return 1
			;;
	esac

	avail=$(df -k /usr 2>/dev/null | awk 'NR==2{print $4}')
	if [ -n "$avail" ] && [ "$avail" -lt 15360 ]; then
		_ilog "Insufficient flash space on /usr: ${avail}KB available (need >= 15360KB)"
		return 1
	fi

	bundle_name="acc-bundle-${arch}.tar.gz"
	tmp_tar="/tmp/${bundle_name}"
	tmp_extract="/tmp/leigod_extract.$$"

	# 1. Resolve bundle from explicit offline path, cache dirs, or official CDN
	local source_tar=""
	if [ -n "$offline_path" ] && [ -f "$offline_path" ]; then
		source_tar="$offline_path"
		_ilog "Using explicit offline bundle: ${source_tar}"
	else
		local d
		for d in $OFFLINE_CACHE_DIRS; do
			if [ -f "${d}/${bundle_name}" ]; then
				source_tar="${d}/${bundle_name}"
				_ilog "Using cached offline bundle: ${source_tar}"
				break
			fi
		done
	fi

	if [ -n "$source_tar" ]; then
		cp -f "$source_tar" "$tmp_tar" || {
			_ilog "Failed to copy offline bundle"
			return 1
		}
	else
		command -v curl >/dev/null 2>&1 || {
			_ilog "curl is required for online core installation"
			return 1
		}
		local url="${DEFAULT_CDN_BASE%/}/${bundle_name}"
		_ilog "Downloading ${url}"
		if ! curl -fSL --connect-timeout 5 --max-time 120 --retry 2 -o "$tmp_tar" "$url" 2>>"$LEIGOD_INSTALL_LOG"; then
			rm -f "$tmp_tar"
			_ilog "Download failed. Place ${bundle_name} in /etc/leigod/cache/ for offline installation."
			return 1
		fi
	fi

	# 2. Verify pinned SHA-256 (mandatory unless --skip-verify is explicit)
	if [ "$skip_verify" -eq 0 ]; then
		local expected_hash
		expected_hash=$(_manifest_hash "$bundle_name")
		if [ -z "$expected_hash" ]; then
			rm -f "$tmp_tar"
			_ilog "No pinned SHA-256 in manifest for ${bundle_name}; refusing unverified install (use --skip-verify only for a trusted local bundle)"
			return 1
		fi
		if ! _verify_sha256 "$tmp_tar" "$expected_hash"; then
			rm -f "$tmp_tar"
			return 1
		fi
	fi

	# 3. Stop running service cleanly before replacing binary
	if [ -x /etc/init.d/leigod ]; then
		/etc/init.d/leigod stop >/dev/null 2>&1 || true
	fi
	leigod_disable_legacy_procd_acc

	# 4. Reject unsafe archive members, then extract into a private directory
	rm -rf "$tmp_extract"
	mkdir -p "$tmp_extract" "$LEIGOD_SBIN_DIR" "$LEIGOD_CONFIG_DIR" || return 1
	chmod 0700 "$tmp_extract" 2>/dev/null || true
	local members
	if ! members=$(tar -tzf "$tmp_tar" 2>>"$LEIGOD_INSTALL_LOG"); then
		rm -rf "$tmp_extract" "$tmp_tar"
		_ilog "Failed to list ${bundle_name}"
		return 1
	fi
	if printf '%s\n' "$members" | grep -Eq '(^/|(^|/)\.\.(/|$))'; then
		rm -rf "$tmp_extract" "$tmp_tar"
		_ilog "Bundle contains unsafe member paths; refusing to extract"
		return 1
	fi
	if ! tar -xzf "$tmp_tar" -C "$tmp_extract" 2>>"$LEIGOD_INSTALL_LOG"; then
		rm -rf "$tmp_extract" "$tmp_tar"
		_ilog "Failed to extract ${bundle_name}"
		return 1
	fi
	rm -f "$tmp_tar"

	local bin_src="${tmp_extract}/${LEIGOD_BINARY_PREFIX}.${arch}"
	local xdb_src="${tmp_extract}/ipdatacloud_country.xdb"
	if [ ! -f "$bin_src" ] || [ ! -f "$xdb_src" ] || [ -L "$bin_src" ] || [ -L "$xdb_src" ]; then
		rm -rf "$tmp_extract"
		_ilog "Bundle incomplete: missing binary or ipdatacloud_country.xdb"
		return 1
	fi

	if [ "$skip_verify" -eq 0 ]; then
		local xdb_hash
		xdb_hash=$(_manifest_hash "ipdatacloud_country.xdb")
		if [ -n "$xdb_hash" ] && ! _verify_sha256 "$xdb_src" "$xdb_hash"; then
			rm -rf "$tmp_extract"
			return 1
		fi
	fi

	mv -f "$bin_src" "${LEIGOD_SBIN_DIR}/${LEIGOD_BINARY_PREFIX}.${arch}"
	chmod 0755 "${LEIGOD_SBIN_DIR}/${LEIGOD_BINARY_PREFIX}.${arch}"
	ln -sf "${LEIGOD_SBIN_DIR}/${LEIGOD_BINARY_PREFIX}.${arch}" "${LEIGOD_SBIN_DIR}/acc_upgrade_monitor"

	mv -f "$xdb_src" "${LEIGOD_CONFIG_DIR}/ipdatacloud_country.xdb"
	chmod 0644 "${LEIGOD_CONFIG_DIR}/ipdatacloud_country.xdb"
	rm -rf "$tmp_extract"

	# 5. Deploy managed uninstaller, ini files, UCI, and firewall ports
	_deploy_runtime_uninstaller
	_write_accelerator_ini

	local ver
	ver=$("${LEIGOD_SBIN_DIR}/${LEIGOD_BINARY_PREFIX}.${arch}" -v 2>/dev/null | awk '{print $NF}' | head -n 1)
	[ -n "$ver" ] || ver="1.2.2.70"
	cat > "$LEIGOD_VERSION_INI" <<EOF
[info]
version=${ver}
program_name=${LEIGOD_BINARY_PREFIX}.${arch}
EOF

	local mode backend
	mode=$(leigod_get_configured_mode)
	backend=$(leigod_get_configured_backend "$mode")
	leigod_sync_mode_config "$mode" "$backend" 1 || {
		_ilog "Failed to synchronize mode config"
		return 1
	}
	leigod_ensure_firewall_ports

	_ilog "Core installation complete (arch=${arch}, version=${ver}, mode=${mode}, backend=${backend})"
	return 0
}

do_uninstall() {
	: > "$LEIGOD_INSTALL_LOG"
	_ilog "Uninstalling Leigod core binary and runtime files"

	if [ -x /etc/init.d/leigod ]; then
		/etc/init.d/leigod stop >/dev/null 2>&1 || true
	fi
	leigod_disable_legacy_procd_acc
	leigod_graceful_kill_core

	rm -rf "$LEIGOD_SBIN_DIR"
	rm -f "$LEIGOD_ACC_INI" "$LEIGOD_FIREWALL_INI" "$LEIGOD_VERSION_INI" \
	      "$LEIGOD_CORE_CONF_TMP" "$LEIGOD_CORE_CONF_ETC" \
	      "${LEIGOD_CONFIG_DIR}/ipdatacloud_country.xdb"

	_ilog "Core uninstall complete (UCI /etc/config/leigod preserved)"
	return 0
}

case "${1:-}" in
	install)
		shift
		do_install "$@"
		;;
	uninstall)
		do_uninstall
		;;
	*)
		echo "Usage: $0 {install [--offline <bundle.tar.gz>] [--skip-verify]|uninstall}" >&2
		exit 1
		;;
esac
