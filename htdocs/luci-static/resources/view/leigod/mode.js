'use strict';
'require view';
'require rpc';
'require ui';
'require leigod.icons as icons';

var callAccountStatus = rpc.declare({
	object: 'luci.leigod',
	method: 'account_status',
	expect: {}
});

var callGetConfig = rpc.declare({
	object: 'luci.leigod',
	method: 'get_config',
	expect: {}
});

var callSetConfig = rpc.declare({
	object: 'luci.leigod',
	method: 'set_config',
	params: [
		'enabled', 'mode', 'fw_backend', 'tun_engine',
		'oss_routing_mode', 'oss_tcp_fallback', 'oss_custom_allow', 'oss_custom_deny',
		'auto_pause', 'idle_stop', 'idle_timeout', 'start_guard', 'start_timeout',
		'nss_flush', 'log_level', 'base_allow_mode', 'hosts_mode'
	],
	expect: {}
});

var callGetStatus = rpc.declare({
	object: 'luci.leigod',
	method: 'get_status',
	expect: {}
});

var callSetControlMode = rpc.declare({
	object: 'luci.leigod',
	method: 'set_control_mode',
	params: ['control_mode', 'auto_pause'],
	expect: {}
});

var callSetCoreEngine = rpc.declare({
	object: 'luci.leigod',
	method: 'set_core_engine',
	params: ['core_engine', 'tun_engine', 'auto_pause'],
	expect: {}
});

var callQrCreate = rpc.declare({
	object: 'luci.leigod',
	method: 'qr_create',
	expect: {}
});

var callQrPoll = rpc.declare({
	object: 'luci.leigod',
	method: 'qr_poll',
	params: ['qrcode_code'],
	expect: {}
});

var callLoginPassword = rpc.declare({
	object: 'luci.leigod',
	method: 'login_password',
	params: ['country_code', 'mobile_num', 'password_md5'],
	expect: {}
});

var callSmsSend = rpc.declare({
	object: 'luci.leigod',
	method: 'sms_send',
	params: ['country_code', 'mobile_num', 'state', 'rand_str', 'behavior_ticket'],
	expect: {}
});

var callLoginSms = rpc.declare({
	object: 'luci.leigod',
	method: 'login_sms',
	params: ['country_code', 'mobile_num', 'smscode', 'smscode_key', 'state'],
	expect: {}
});

var callPingAccounts = rpc.declare({
	object: 'luci.leigod',
	method: 'ping_accounts',
	params: ['nn_id'],
	expect: {}
});

var callSwitchAccount = rpc.declare({
	object: 'luci.leigod',
	method: 'switch_account',
	params: ['nn_id'],
	expect: {}
});

var callDeleteAccount = rpc.declare({
	object: 'luci.leigod',
	method: 'delete_account',
	params: ['nn_id'],
	expect: {}
});

var callSyncGames = rpc.declare({
	object: 'luci.leigod',
	method: 'sync_games',
	expect: {}
});

var callSearchGames = rpc.declare({
	object: 'luci.leigod',
	method: 'search_games',
	params: ['query', 'limit', 'ids'],
	expect: {}
});

var callRecentGames = rpc.declare({
	object: 'luci.leigod',
	method: 'recent_games',
	expect: {}
});

var callLineList = rpc.declare({
	object: 'luci.leigod',
	method: 'line_list',
	params: ['game_id', 'area_id'],
	expect: {}
});

var callPingLines = rpc.declare({
	object: 'luci.leigod',
	method: 'ping_lines',
	params: ['ips'],
	expect: {}
});

var callSaveGamePreset = rpc.declare({
	object: 'luci.leigod',
	method: 'save_game_preset',
	params: ['id', 'name', 'game_id', 'game_name', 'area_id', 'region', 'line_id', 'line_type', 'line', 'activate'],
	expect: {}
});

var callSpeedStats = rpc.declare({
	object: 'luci.leigod',
	method: 'speed_stats',
	params: ['game_ids'],
	expect: {}
});

var callDeleteGamePreset = rpc.declare({
	object: 'luci.leigod',
	method: 'delete_game_preset',
	params: ['id'],
	expect: {}
});

var callActivateGamePreset = rpc.declare({
	object: 'luci.leigod',
	method: 'activate_game_preset',
	params: ['id'],
	expect: {}
});

function fmtQuota(v) {
	if (v === null || v === undefined || v === '') return '-';
	var s = String(v).trim();
	var secs = null;
	if (/^\d+$/.test(s)) {
		var n = Number(s);
		secs = (n > 1e9) ? Math.max(0, Math.floor(n - Date.now() / 1000)) : n;
	} else {
		var m = s.match(/(?:(\d+)\s*(?:小时|hours?|hrs?|h))?\s*(?:(\d+)\s*(?:分|minutes?|mins?|m))?\s*(?:(\d+)\s*(?:秒|seconds?|secs?|s))?/i);
		if (m && (m[1] !== undefined || m[2] !== undefined || m[3] !== undefined)) {
			secs = (parseInt(m[1], 10) || 0) * 3600 + (parseInt(m[2], 10) || 0) * 60 + (parseInt(m[3], 10) || 0);
		}
	}
	if (secs === null || !isFinite(secs)) return s;
	var h = Math.floor(secs / 3600);
	var mi = Math.floor((secs % 3600) / 60);
	var se = secs % 60;
	return (h > 0 ? (h + '小时') : '') + mi + '分' + se + '秒';
}

function fmtTimestamp(ts) {
	if (!ts) return '-';
	var d = new Date(Number(ts) * 1000);
	if (isNaN(d.getTime())) return '-';
	function pad(n) { return n < 10 ? '0' + n : '' + n; }
	return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) + ' ' +
		pad(d.getHours()) + ':' + pad(d.getMinutes());
}

function md5Hex(str) {
	function cmn(q, a, b, x, s, t) {
		a = (((a + q) | 0) + ((x + t) | 0)) | 0;
		return (((a << s) | (a >>> (32 - s))) + b) | 0;
	}
	function ff(a, b, c, d, x, s, t) { return cmn((b & c) | ((~b) & d), a, b, x, s, t); }
	function gg(a, b, c, d, x, s, t) { return cmn((b & d) | (c & (~d)), a, b, x, s, t); }
	function hh(a, b, c, d, x, s, t) { return cmn(b ^ c ^ d, a, b, x, s, t); }
	function ii(a, b, c, d, x, s, t) { return cmn(c ^ (b | (~d)), a, b, x, s, t); }

	var utf8 = unescape(encodeURIComponent(String(str || '')));
	var n = utf8.length;
	var words = [];
	for (var i = 0; i < n; i++) {
		words[i >> 2] = (words[i >> 2] || 0) | ((utf8.charCodeAt(i) & 0xff) << ((i % 4) * 8));
	}
	words[n >> 2] = (words[n >> 2] || 0) | (0x80 << ((n % 4) * 8));
	var totalWords = (((n + 8) >> 6) + 1) * 16;
	while (words.length < totalWords) words.push(0);
	words[totalWords - 2] = (n * 8) | 0;
	words[totalWords - 1] = (n >>> 29) | 0;

	var a = 1732584193, b = -271733879, c = -1732584194, d = 271733878;
	for (var k = 0; k < totalWords; k += 16) {
		var oa = a, ob = b, oc = c, od = d;
		a = ff(a, b, c, d, words[k + 0], 7, -680876936);
		d = ff(d, a, b, c, words[k + 1], 12, -389564586);
		c = ff(c, d, a, b, words[k + 2], 17, 606105819);
		b = ff(b, c, d, a, words[k + 3], 22, -1044525330);
		a = ff(a, b, c, d, words[k + 4], 7, -176418897);
		d = ff(d, a, b, c, words[k + 5], 12, 1200080426);
		c = ff(c, d, a, b, words[k + 6], 17, -1473231341);
		b = ff(b, c, d, a, words[k + 7], 22, -45705983);
		a = ff(a, b, c, d, words[k + 8], 7, 1770035416);
		d = ff(d, a, b, c, words[k + 9], 12, -1958414417);
		c = ff(c, d, a, b, words[k + 10], 17, -42063);
		b = ff(b, c, d, a, words[k + 11], 22, -1990404162);
		a = ff(a, b, c, d, words[k + 12], 7, 1804603682);
		d = ff(d, a, b, c, words[k + 13], 12, -40341101);
		c = ff(c, d, a, b, words[k + 14], 17, -1502002290);
		b = ff(b, c, d, a, words[k + 15], 22, 1236535329);

		a = gg(a, b, c, d, words[k + 1], 5, -165796510);
		d = gg(d, a, b, c, words[k + 6], 9, -1069501632);
		c = gg(c, d, a, b, words[k + 11], 14, 643717713);
		b = gg(b, c, d, a, words[k + 0], 20, -373897302);
		a = gg(a, b, c, d, words[k + 5], 5, -701558691);
		d = gg(d, a, b, c, words[k + 10], 9, 38016083);
		c = gg(c, d, a, b, words[k + 15], 14, -660478335);
		b = gg(b, c, d, a, words[k + 4], 20, -405537848);
		a = gg(a, b, c, d, words[k + 9], 5, 568446438);
		d = gg(d, a, b, c, words[k + 14], 9, -1019803690);
		c = gg(c, d, a, b, words[k + 3], 14, -187363961);
		b = gg(b, c, d, a, words[k + 8], 20, 1163531501);
		a = gg(a, b, c, d, words[k + 13], 5, -1444681467);
		d = gg(d, a, b, c, words[k + 2], 9, -51403784);
		c = gg(c, d, a, b, words[k + 7], 14, 1735328473);
		b = gg(b, c, d, a, words[k + 12], 20, -1926607734);

		a = hh(a, b, c, d, words[k + 5], 4, -378558);
		d = hh(d, a, b, c, words[k + 8], 11, -2022574463);
		c = hh(c, d, a, b, words[k + 11], 16, 1839030562);
		b = hh(b, c, d, a, words[k + 14], 23, -35309556);
		a = hh(a, b, c, d, words[k + 1], 4, -1530992060);
		d = hh(d, a, b, c, words[k + 4], 11, 1272893353);
		c = hh(c, d, a, b, words[k + 7], 16, -155497632);
		b = hh(b, c, d, a, words[k + 10], 23, -1094730640);
		a = hh(a, b, c, d, words[k + 13], 4, 681279174);
		d = hh(d, a, b, c, words[k + 0], 11, -358537222);
		c = hh(c, d, a, b, words[k + 3], 16, -722521979);
		b = hh(b, c, d, a, words[k + 6], 23, 76029189);
		a = hh(a, b, c, d, words[k + 9], 4, -640364487);
		d = hh(d, a, b, c, words[k + 12], 11, -421815835);
		c = hh(c, d, a, b, words[k + 15], 16, 530742520);
		b = hh(b, c, d, a, words[k + 2], 23, -995338651);

		a = ii(a, b, c, d, words[k + 0], 6, -198630844);
		d = ii(d, a, b, c, words[k + 7], 10, 1126891415);
		c = ii(c, d, a, b, words[k + 14], 15, -1416354905);
		b = ii(b, c, d, a, words[k + 5], 21, -57434055);
		a = ii(a, b, c, d, words[k + 12], 6, 1700485571);
		d = ii(d, a, b, c, words[k + 3], 10, -1894986606);
		c = ii(c, d, a, b, words[k + 10], 15, -1051523);
		b = ii(b, c, d, a, words[k + 1], 21, -2054922799);
		a = ii(a, b, c, d, words[k + 8], 6, 1873313359);
		d = ii(d, a, b, c, words[k + 15], 10, -30611744);
		c = ii(c, d, a, b, words[k + 6], 15, -1560198380);
		b = ii(b, c, d, a, words[k + 13], 21, 1309151649);
		a = ii(a, b, c, d, words[k + 4], 6, -145523070);
		d = ii(d, a, b, c, words[k + 11], 10, -1120210379);
		c = ii(c, d, a, b, words[k + 2], 15, 718787259);
		b = ii(b, c, d, a, words[k + 9], 21, -343485551);

		a = (a + oa) | 0; b = (b + ob) | 0; c = (c + oc) | 0; d = (d + od) | 0;
	}
	function hex32(v) {
		var s = '';
		for (var j = 0; j < 4; j++) {
			s += ('0' + ((v >>> (j * 8)) & 0xff).toString(16)).slice(-2);
		}
		return s;
	}
	return hex32(a) + hex32(b) + hex32(c) + hex32(d);
}

function loadTencentCaptchaScript() {
	if (window.TencentCaptcha)
		return Promise.resolve();
	return new Promise(function(resolve, reject) {
		var existing = document.getElementById('lg-tcaptcha-script');
		if (existing) {
			existing.addEventListener('load', function() { resolve(); }, { once: true });
			existing.addEventListener('error', function() { reject(new Error(_('Failed to load human verification script.'))); }, { once: true });
			return;
		}
		var sc = document.createElement('script');
		sc.id = 'lg-tcaptcha-script';
		sc.src = 'https://turing.captcha.qcloud.com/TCaptcha.js';
		sc.async = true;
		sc.onload = function() { resolve(); };
		sc.onerror = function() {
			try { sc.remove(); } catch (e) {}
			reject(new Error(_('Failed to load human verification script.')));
		};
		document.head.appendChild(sc);
	});
}

function runTencentCaptcha() {
	return loadTencentCaptchaScript().then(function() {
		if (!window.TencentCaptcha)
			throw new Error(_('Human verification component unavailable.'));
		return new Promise(function(resolve, reject) {
			try {
				new window.TencentCaptcha('195788894', function(res) {
					if (res && res.ret === 0 && !res.errorCode && res.ticket) {
						resolve({
							rand_str: res.randstr || '',
							behavior_ticket: res.ticket || ''
						});
					} else {
						reject(new Error(_('Verification cancelled.')));
					}
				}, { needFeedBack: false }).show();
			} catch (e) {
				reject(e);
			}
		});
	});
}

function normMode(cm) {
	if (cm === 'emulate' || cm === 'revanced') return 'emulate';
	return 'companion';
}

function isPcControlMode(cm) {
	return normMode(cm) === 'emulate';
}

return view.extend({
	load: function() {
		return Promise.all([
			callAccountStatus().catch(function() { return {}; }),
			callGetConfig().catch(function() { return {}; }),
			callGetStatus().catch(function() { return {}; })
		]);
	},

	_stopQrPoll: function() {
		if (this._qrTimer) {
			window.clearInterval(this._qrTimer);
			this._qrTimer = null;
		}
	},

	_stopSmsCountdown: function() {
		if (this._smsTimer) {
			window.clearInterval(this._smsTimer);
			this._smsTimer = null;
		}
	},

	_renderModeSettingsCard: function() {
		var self = this;
		var cfg = this._cfg || {};
		var st = this._st || {};
		var cm = normMode((this._acc && this._acc.control_mode) || st.control_mode || cfg.control_mode);
		var coreEng = (cm === 'emulate' && (st.core_engine === 'oss' || (this._acc && this._acc.core_engine === 'oss'))) ? 'oss' : 'stock';
		var tunEng = st.tun_engine || (this._acc && this._acc.tun_engine) || 'mihomo';

		var curAccCombo = ((cfg.mode || 'tproxy') === 'tun')
			? 'tun:iptables'
			: ((cfg.fw_backend === 'nftables') ? 'tproxy:nftables' : 'tproxy:iptables');

		var applyCtrlBtn = null, applyCoreBtn = null, applyAccBtn = null;

		var ctrlModeSel = icons.select([
			{ value: 'companion', label: _('@Deprecated Companion Mode') + ' (' + _('Mobile App') + ')' },
			{ value: 'emulate', label: _('Emulate Mode') + ' (' + _('PC Account') + ')' }
		], cm, function() {
			if (applyCtrlBtn) applyCtrlBtn.disabled = (ctrlModeSel.value === cm);
		}, { 'style': 'min-width:250px;' });

		var coreSel = icons.select([
			{ value: 'stock', label: _('Stock Core') + ' (acc-gw)' },
			{ value: 'oss', label: _('OSS Core') + ' (leigod-oss-core)', disabled: (cm !== 'emulate') }
		], coreEng, function() {
			if (applyCoreBtn) applyCoreBtn.disabled = (coreSel.value === coreEng);
		}, { 'style': 'min-width:250px;' });
		if (cm !== 'emulate') coreSel.disabled = true;

		var accModeSel = icons.select([
			{ value: 'tproxy:iptables', label: 'TPROXY (iptables-nft)' },
			{ value: 'tproxy:nftables', label: 'TPROXY (' + _('Native nftables') + ')' },
			{ value: 'tun:iptables', label: 'TUN (' + _('Virtual NIC') + ')' }
		], curAccCombo, function() {
			if (applyAccBtn) applyAccBtn.disabled = (accModeSel.value === curAccCombo);
		}, { 'style': 'min-width:250px;' });

		applyCtrlBtn = icons.btn('check', _('Apply'), 'cbi-button-apply', function() {
			var nextMode = ctrlModeSel.value || 'companion';
			if (nextMode === cm) return;
			ui.showModal(_('Switching Mode'), [
				E('p', { 'class': 'spinning' }, _('Executing...'))
			]);
			callSetControlMode(nextMode, null).then(function(res) {
				ui.hideModal();
				if (res && res.code === 0) {
					ui.addNotification(null, E('p', {}, res.message || _('Mode updated')), 'info');
					self._reloadState();
				} else {
					ui.addNotification(null, E('p', {}, (res && res.message) || _('Failed to switch mode')), 'error');
				}
			}).catch(function(err) {
				ui.hideModal();
				ui.addNotification(null, E('p', {}, String(err)), 'error');
			});
		});

		applyCoreBtn = icons.btn('check', _('Apply'), 'cbi-button-apply', function() {
			var nextCore = coreSel.value || 'stock';
			if (nextCore === coreEng) return;
			ui.showModal(_('Switching Core Engine'), [
				E('p', { 'class': 'spinning' }, _('Executing...'))
			]);
			callSetCoreEngine(nextCore, tunEng, null).then(function(res) {
				ui.hideModal();
				if (res && res.code === 0) {
					ui.addNotification(null, E('p', {}, res.message || _('Core engine updated')), 'info');
					self._reloadState();
				} else {
					ui.addNotification(null, E('p', {}, (res && res.message) || _('Failed to switch core')), 'error');
				}
			}).catch(function(err) {
				ui.hideModal();
				ui.addNotification(null, E('p', {}, String(err)), 'error');
			});
		});
		applyCoreBtn.disabled = true;

		applyAccBtn = icons.btn('check', _('Apply'), 'cbi-button-apply', function() {
			var parts = (accModeSel.value || 'tproxy:iptables').split(':');
			var m = parts[0] || 'tproxy';
			var b = parts[1] || 'iptables';
			ui.showModal(_('Applying Settings'), [
				E('p', { 'class': 'spinning' }, _('Executing...'))
			]);
			callSetConfig(null, m, b, null, null, null, null, null, null, null, null, null, null, null, null, null, null).then(function(res) {
				ui.hideModal();
				if (res && res.code === 0) {
					ui.addNotification(null, E('p', {}, res.message || _('Acceleration mode applied')), 'info');
					self._reloadState();
				} else {
					ui.addNotification(null, E('p', {}, (res && res.message) || _('Failed to apply mode')), 'error');
				}
			}).catch(function(err) {
				ui.hideModal();
				ui.addNotification(null, E('p', {}, String(err)), 'error');
			});
		});

		applyCtrlBtn.disabled = true;
		applyAccBtn.disabled = true;

		var modeTipsBtn = icons.tipBtn(_('Tips'), _('Mode & Engine Details'), function() {
			return [
				E('div', { 'style': 'font-weight:600;margin-bottom:6px;' }, _('Control Mode Details')),
				E('div', { 'class': 'lg-table-wrap', 'style': 'margin-bottom:14px;' }, [
				E('table', { 'class': 'lg-table' }, [
					E('thead', {}, [
						E('tr', {}, [
							E('th', {}, _('Mode')),
							E('th', {}, _('Effect & Notes'))
						])
					]),
					E('tbody', {}, [
						E('tr', {}, [
							E('td', { 'style': 'font-weight:600;white-space:nowrap;' }, _('Emulate Mode')),
							E('td', {}, _('Uses PC credentials and full PC game/region/line catalog. Supports OSS Core and Stock Core.'))
						]),
						E('tr', {}, [
							E('td', { 'style': 'font-weight:600;white-space:nowrap;' }, _('@Deprecated Companion Mode')),
							E('td', {}, _('Controlled by Leigod Mobile App. App pushes an outdated IP whitelist that misses overseas game servers and causes high ping/packet loss; bound to Stock Core only.'))
						])
					])
				])
			]),
				E('div', { 'style': 'font-weight:600;margin-bottom:6px;' }, _('Core Engine Comparison')),
				E('div', { 'class': 'lg-table-wrap', 'style': 'margin-bottom:14px;' }, [
				E('table', { 'class': 'lg-table' }, [
					E('thead', {}, [
						E('tr', {}, [
							E('th', {}, _('Core')),
							E('th', {}, _('Effect')),
							E('th', {}, _('Requirements'))
						])
					]),
					E('tbody', {}, [
						E('tr', {}, [
							E('td', { 'style': 'font-weight:600;white-space:nowrap;' }, _('OSS Core') + ' (leigod-oss-core)'),
							E('td', {}, _('Enables Smart lrs1 + SNI routing, built-in TPROXY, or TUN bridge; fixes cross-region routing drift.')),
							E('td', {}, _('Requires leigod-oss-core & China GeoIP.'))
						]),
						E('tr', {}, [
							E('td', { 'style': 'font-weight:600;white-space:nowrap;' }, _('Stock Core') + ' (acc-gw)'),
							E('td', {}, _('Official closed-source engine; required only for @Deprecated Companion Mode.')),
							E('td', {}, _('Requires leigod-acc-bundle.'))
						])
					])
				])
			]),
				E('div', { 'style': 'font-weight:600;margin-bottom:6px;' }, _('Acceleration Mode Comparison')),
				E('div', { 'class': 'lg-table-wrap' }, [
				E('table', { 'class': 'lg-table' }, [
					E('thead', {}, [
						E('tr', {}, [
							E('th', {}, _('Mode')),
							E('th', {}, _('Mechanism')),
							E('th', {}, _('Pros')),
							E('th', {}, _('Cons'))
						])
					]),
					E('tbody', {}, [
						E('tr', {}, [
							E('td', { 'style': 'font-weight:600;white-space:nowrap;' }, 'TPROXY (iptables-nft)'),
							E('td', {}, _('xt_TPROXY + ipset + GAMEACC chain')),
							E('td', {}, _('Stable with acc-gw; supports NSS flush & hot-update')),
							E('td', {}, _('Requires iptables-nft and iptables-mod-tproxy'))
						]),
						E('tr', {}, [
							E('td', { 'style': 'font-weight:600;white-space:nowrap;' }, 'TPROXY (' + _('Native nftables') + ')'),
							E('td', {}, _('inet tproxy_table via nft_tproxy & nft_socket')),
							E('td', {}, _('Native fw4 nft set without iptables translation')),
							E('td', {}, _('Requires kmod-nft-socket & kmod-nft-tproxy'))
						]),
						E('tr', {}, [
							E('td', { 'style': 'font-weight:600;white-space:nowrap;' }, 'TUN'),
							E('td', {}, _('tun_* virtual NIC + policy tables 101-105')),
							E('td', {}, _('Broad UDP/ICMP compatibility')),
							E('td', {}, _('Higher CPU overhead than TPROXY'))
						])
					])
				])
			])
			];
		});

		var cards = [
			icons.card(_('Mode & Engine'), null, [
				icons.formRow(_('Control Mode'), [ctrlModeSel, applyCtrlBtn],
					cm !== 'emulate' ? _('@Deprecated: Mobile whitelist may cause high ping/loss.') : null),
				icons.formRow(_('Core Engine'), [coreSel, applyCoreBtn],
					cm !== 'emulate' ? _('Locked to Stock Core under Companion Mode.') : null),
				icons.formRow(_('Acceleration Mode'), [accModeSel, applyAccBtn])
			], modeTipsBtn)
		];

		this._modeSettingsSection.innerHTML = '';
		cards.forEach(function(c) { self._modeSettingsSection.appendChild(c); });
	},

	_showAddAccountModal: function(initialTab) {
		var self = this;
		this._stopQrPoll();
		this._stopSmsCountdown();

		var activeTab = initialTab || 'qr';
		var smsKey = '';
		var smsSeconds = 0;

		var closeModal = function() {
			self._stopQrPoll();
			self._stopSmsCountdown();
			ui.hideModal();
		};

		var onLoginSuccess = function(user) {
			closeModal();
			ui.addNotification(null, E('p', {},
				_('Account added/updated: ') + ((user && (user.nickname || user.nn_id)) || '')), 'info');
			self._reloadState();
		};

		var tabBar = E('div', { 'style': 'display:flex;flex-wrap:wrap;gap:6px;margin-bottom:14px;padding-bottom:10px;border-bottom:1px solid var(--lg-border);' });
		var bodyWrap = E('div', {});

		var makePhoneRow = function(ccVal, mobVal) {
			var ccInput = E('input', {
				'type': 'text',
				'value': ccVal || '86',
				'placeholder': '86',
				'maxlength': '6',
				'style': 'width:76px;text-align:center;'
			});
			var mobInput = E('input', {
				'type': 'text',
				'value': mobVal || '',
				'placeholder': _('Mobile number'),
				'style': 'flex:1;min-width:180px;'
			});
			return {
				ccInput: ccInput,
				mobInput: mobInput,
				ccRow: icons.formRow(_('Country Code'), [
					E('span', { 'style': 'opacity:0.75;font-weight:600;' }, '+'),
					ccInput
				]),
				mobRow: icons.formRow(_('Mobile Number'), mobInput)
			};
		};

		var renderQrTab = function() {
			self._stopQrPoll();
			var qrArea = E('div', { 'style': 'padding:8px 0;' }, [
				E('p', { 'class': 'spinning' }, _('Generating QR code...'))
			]);
			bodyWrap.innerHTML = '';
			bodyWrap.appendChild(qrArea);

			callQrCreate().then(function(res) {
				if (activeTab !== 'qr') return;
				if (!res || res.code !== 0 || !res.qrcode_url || !res.qrcode_code) {
					qrArea.innerHTML = '';
					qrArea.appendChild(icons.badge(false, (res && res.message) || _('Failed to generate QR code')));
					return;
				}
				var qcode = res.qrcode_code;
				var statusLabel = E('div', { 'style': 'font-weight:600;font-size:13px;' },
					_('Scan via WeChat / Leigod App.'));

				qrArea.innerHTML = '';
				qrArea.appendChild(E('div', {
					'style': 'display:flex;flex-wrap:wrap;align-items:center;gap:16px;padding:12px;border:1px solid var(--lg-border);border-radius:8px;background:var(--lg-subtle);'
				}, [
					E('img', {
						'src': res.qrcode_url,
						'style': 'width:152px;height:152px;background:#fff;padding:6px;border-radius:6px;'
					}),
					E('div', { 'style': 'display:flex;flex-direction:column;gap:10px;' }, [
						statusLabel,
						E('div', {}, [
							icons.btn('refresh', _('Refresh QR'), 'cbi-button-neutral', function() {
								renderQrTab();
							})
						])
					])
				]));

				var unknownState = 0;
				self._qrTimer = window.setInterval(function() {
					// Modal may be dismissed without the Close button; stop polling.
					if (!document.body.contains(qrArea)) {
						self._stopQrPoll();
						return;
					}
					callQrPoll(qcode).then(function(pr) {
						if (!pr || pr.code !== 0) return;
						if (pr.state === 1) {
							unknownState = 0;
							statusLabel.textContent = _('Scanned. Confirm on mobile.');
						} else if (pr.state === 2 && pr.logged_in) {
							onLoginSuccess(pr.user);
						} else if (pr.state === 2) {
							unknownState += 1;
							if (unknownState >= 5) {
								self._stopQrPoll();
								statusLabel.textContent = _('Login state incomplete. Refresh the QR code.');
							}
						} else if (pr.state === 3 || pr.state === 4) {
							self._stopQrPoll();
							statusLabel.textContent = _('QR expired.');
						} else {
							unknownState = 0;
						}
					}).catch(function() {});
				}, 2000);
			}).catch(function(err) {
				if (activeTab !== 'qr') return;
				qrArea.innerHTML = '';
				qrArea.appendChild(icons.badge(false, String(err)));
			});
		};

		var renderPasswordTab = function(prefillCc, prefillMob) {
			self._stopQrPoll();
			var phone = makePhoneRow(prefillCc || '86', prefillMob || '');
			var pwdInput = E('input', {
				'type': 'password',
				'placeholder': _('Password'),
				'style': 'width:100%;max-width:300px;'
			});
			var statusBox = E('div', { 'style': 'margin-top:8px;' });

			var submitPwd = function() {
				var cc = (phone.ccInput.value || '86').trim().replace(/^\+/, '') || '86';
				var mob = (phone.mobInput.value || '').trim();
				var pwd = pwdInput.value || '';
				if (!mob) {
					statusBox.innerHTML = '';
					statusBox.appendChild(icons.badge(false, _('Mobile number required.'), true));
					return;
				}
				if (!pwd) {
					statusBox.innerHTML = '';
					statusBox.appendChild(icons.badge(false, _('Password required.'), true));
					return;
				}
				submitBtn.disabled = true;
				statusBox.innerHTML = '';
				statusBox.appendChild(E('span', { 'class': 'spinning' }, _('Signing in...')));

				callLoginPassword(cc, mob, md5Hex(pwd)).then(function(res) {
					submitBtn.disabled = false;
					if (res && res.code === 0 && res.logged_in) {
						onLoginSuccess(res.user);
						return;
					}
					if (res && res.need_sms_verify) {
						switchTab('sms', cc, mob,
							_('Security verification required') + ' (' + (res.tip || res.message || '') + '). ' + _('SMS verification required.'));
						return;
					}
					statusBox.innerHTML = '';
					statusBox.appendChild(icons.badge(false, (res && res.message) || _('Login failed')));
				}).catch(function(err) {
					submitBtn.disabled = false;
					statusBox.innerHTML = '';
					statusBox.appendChild(icons.badge(false, String(err)));
				});
			};

			pwdInput.addEventListener('keydown', function(ev) {
				if (ev.key === 'Enter') {
					ev.preventDefault();
					submitPwd();
				}
			});

			var submitBtn = icons.btn('check', _('Sign In'), 'cbi-button-apply', submitPwd);

			bodyWrap.innerHTML = '';
			bodyWrap.appendChild(E('div', {}, [
				phone.ccRow,
				phone.mobRow,
				icons.formRow(_('Password'), pwdInput, _('Local MD5 digest before dispatch.')),
				statusBox,
				E('div', { 'style': 'display:flex;justify-content:flex-end;margin-top:12px;' }, [submitBtn])
			]));
		};

		var renderSmsTab = function(prefillCc, prefillMob, bannerMsg) {
			self._stopQrPoll();
			self._stopSmsCountdown();
			smsKey = '';
			smsSeconds = 0;

			var phone = makePhoneRow(prefillCc || '86', prefillMob || '');
			var codeInput = E('input', {
				'type': 'text',
				'placeholder': _('SMS code'),
				'maxlength': '8',
				'style': 'width:150px;'
			});
			var sendBtnLabel = E('span', {}, _('Get Code'));
			var sendBtn = E('button', {
				'class': 'cbi-button cbi-button-action',
				'click': function() {
					if (smsSeconds > 0) return;
					var cc = (phone.ccInput.value || '86').trim().replace(/^\+/, '') || '86';
					var mob = (phone.mobInput.value || '').trim();
					if (!mob) {
						statusBox.innerHTML = '';
						statusBox.appendChild(icons.badge(false, _('Mobile number required.'), true));
						return;
					}
					sendBtn.disabled = true;
					statusBox.innerHTML = '';
					statusBox.appendChild(E('span', { 'class': 'spinning' }, _('Opening human verification...')));

					runTencentCaptcha().then(function(cap) {
						statusBox.innerHTML = '';
						statusBox.appendChild(E('span', { 'class': 'spinning' }, _('Sending SMS code...')));
						return callSmsSend(cc, mob, 4, cap.rand_str, cap.behavior_ticket);
					}).then(function(res) {
						if (res && res.code === 0 && res.smscode_key) {
							smsKey = res.smscode_key;
							statusBox.innerHTML = '';
							statusBox.appendChild(icons.badge(true, _('SMS code sent.')));
							smsSeconds = 60;
							sendBtnLabel.textContent = smsSeconds + 's';
							self._smsTimer = window.setInterval(function() {
								smsSeconds -= 1;
								if (smsSeconds <= 0) {
									self._stopSmsCountdown();
									sendBtn.disabled = false;
									sendBtnLabel.textContent = _('Get Code');
								} else {
									sendBtnLabel.textContent = smsSeconds + 's';
								}
							}, 1000);
						} else {
							sendBtn.disabled = false;
							statusBox.innerHTML = '';
							statusBox.appendChild(icons.badge(false, (res && res.message) || _('Failed to send SMS code')));
						}
					}).catch(function(err) {
						sendBtn.disabled = false;
						statusBox.innerHTML = '';
						statusBox.appendChild(icons.badge(false, (err && err.message) || String(err), true));
					});
				}
			}, [sendBtnLabel]);

			var statusBox = E('div', { 'style': 'margin-top:8px;' });
			if (bannerMsg) {
				statusBox.appendChild(icons.badge(false, bannerMsg, true));
			}

			var submitSms = function() {
				var cc = (phone.ccInput.value || '86').trim().replace(/^\+/, '') || '86';
				var mob = (phone.mobInput.value || '').trim();
				var code = (codeInput.value || '').trim();
				if (!mob) {
					statusBox.innerHTML = '';
					statusBox.appendChild(icons.badge(false, _('Mobile number required.'), true));
					return;
				}
				if (!smsKey) {
					statusBox.innerHTML = '';
					statusBox.appendChild(icons.badge(false, _('Request SMS code first.'), true));
					return;
				}
				if (!code) {
					statusBox.innerHTML = '';
					statusBox.appendChild(icons.badge(false, _('SMS code required.'), true));
					return;
				}
				submitBtn.disabled = true;
				statusBox.innerHTML = '';
				statusBox.appendChild(E('span', { 'class': 'spinning' }, _('Signing in...')));

				callLoginSms(cc, mob, code, smsKey, 4).then(function(res) {
					submitBtn.disabled = false;
					if (res && res.code === 0 && res.logged_in) {
						onLoginSuccess(res.user);
					} else {
						statusBox.innerHTML = '';
						statusBox.appendChild(icons.badge(false, (res && res.message) || _('SMS login failed')));
					}
				}).catch(function(err) {
					submitBtn.disabled = false;
					statusBox.innerHTML = '';
					statusBox.appendChild(icons.badge(false, String(err)));
				});
			};

			codeInput.addEventListener('keydown', function(ev) {
				if (ev.key === 'Enter') {
					ev.preventDefault();
					submitSms();
				}
			});

			var submitBtn = icons.btn('check', _('Sign In'), 'cbi-button-apply', submitSms);

			bodyWrap.innerHTML = '';
			bodyWrap.appendChild(E('div', {}, [
				phone.ccRow,
				phone.mobRow,
				icons.formRow(_('SMS Code'), [codeInput, sendBtn]),
				statusBox,
				E('div', { 'style': 'display:flex;justify-content:flex-end;margin-top:12px;' }, [submitBtn])
			]));
		};

		var tabDefs = [
			{ id: 'qr', label: _('QR Code') },
			{ id: 'password', label: _('Password') },
			{ id: 'sms', label: _('SMS Code') }
		];

		var switchTab = function(nextTab, cc, mob, notice) {
			activeTab = nextTab;
			tabBar.innerHTML = '';
			tabDefs.forEach(function(td) {
				tabBar.appendChild(E('button', {
					'class': 'cbi-button ' + (td.id === activeTab ? 'cbi-button-apply' : 'cbi-button-neutral'),
					'click': function() {
						if (td.id !== activeTab) switchTab(td.id);
					}
				}, td.label));
			});
			if (activeTab === 'qr') renderQrTab();
			else if (activeTab === 'password') renderPasswordTab(cc, mob);
			else renderSmsTab(cc, mob, notice);
		};

		icons.ensureStyle();
		ui.showModal(_('Add Account'), [
			E('div', { 'class': 'lg-page', 'style': 'padding:0;' }, [
				tabBar,
				bodyWrap
			]),
			E('div', { 'style': 'display:flex;justify-content:flex-end;margin-top:14px;padding-top:10px;border-top:1px solid var(--lg-border-soft);' }, [
				E('button', { 'class': 'cbi-button cbi-button-neutral', 'click': closeModal }, _('Close'))
			])
		]);

		switchTab(activeTab);
	},

	_renderCompanionControlCard: function() {
		this._bodySection.innerHTML = '';
		this._bodySection.appendChild(icons.card(_('Control Mode') + ' — ' + _('@Deprecated Companion Mode'), null, [
			E('div', { 'style': 'font-size:13px;opacity:0.9;' },
				_('Delegated to Leigod Mobile App (TCP 5588 / UDP 6066).'))
		]));
	},

	_formatAccountOption: function(a) {
		var prefix = (a.valid === false) ? (_('[INVALID]') + ' ') : '';
		return prefix + (a.nickname || a.nn_id) + ' (' + (a.nn_number || a.nn_id) + ')';
	},

	_pingAllAccounts: function(silent) {
		var self = this;
		if (!silent) {
			ui.showModal(_('Probing Accounts'), [
				E('p', { 'class': 'spinning' }, _('Executing...'))
			]);
		}
		return callPingAccounts('').then(function(res) {
			if (!silent) ui.hideModal();
			if (res && res.code === 0 && self._acc) {
				self._acc.accounts = res.accounts || self._acc.accounts || [];
				self._acc.active_account_id = res.active_account_id || self._acc.active_account_id;
				self._updateAccountsUI();
				if (!silent)
					ui.addNotification(null, E('p', {}, _('Probe complete.')), 'info');
			}
		}).catch(function(err) {
			if (!silent) {
				ui.hideModal();
				ui.addNotification(null, E('p', {}, String(err)), 'error');
			}
		});
	},

	_updateAccountsUI: function() {
		if (!this._acctRowWrap) return;
		var self = this;
		var acc = this._acc || {};
		var accounts = acc.accounts || [];
		var activeId = acc.active_account_id || '';
		var accActive = !!(acc.active_acc && acc.active_acc.active);
		var cur = null;
		accounts.forEach(function(a) {
			if (a.nn_id === activeId) cur = a;
		});
		if (!cur && accounts.length > 0) cur = accounts[0];

		var acctSel = icons.select(
			accounts.length > 0
				? accounts.map(function(a) {
					return { value: a.nn_id, label: self._formatAccountOption(a) };
				})
				: [{ value: '', label: _('-- Empty --') }],
			cur ? cur.nn_id : '',
			function() {
				var targetId = acctSel.value;
				if (!targetId || targetId === activeId) return;
				callSwitchAccount(targetId).then(function(res) {
					if (res && res.code === 0) {
						ui.addNotification(null, E('p', {}, res.message || _('Switched account')), 'info');
						self._reloadState();
					} else {
						ui.addNotification(null, E('p', {}, (res && res.message) || _('Switch failed')), 'error');
					}
				});
			},
			{ 'style': 'min-width:230px;' }
		);
		acctSel.disabled = accActive;

		var infoNode;
		if (cur) {
			var valid = (cur.valid !== false);
			var dispName = (valid ? '' : (_('[INVALID]') + ' ')) + (cur.nickname || cur.nn_id);
			var infoParts = [
				E('strong', { 'style': valid ? '' : 'color:#f87171;' }, dispName),
				E('span', { 'style': 'opacity:0.85;' }, _('Quota:') + ' ' + fmtQuota(cur.expired_time_stamp || cur.expired_time_second || cur.expired_time)),
				valid ? icons.badge(true, _('Valid')) : icons.badge(false, _('[INVALID]'))
			];
			if (cur.experience_time_stamp > 0) {
				infoParts.push(E('span', { 'style': 'opacity:0.85;' }, _('Experience:') + ' ' + fmtQuota(cur.experience_time_stamp)));
			}
			infoNode = E('div', { 'class': 'lg-ctrl-line', 'style': 'margin-top:8px;font-size:12.5px;' }, infoParts);
		} else {
			infoNode = E('div', { 'class': 'lg-help', 'style': 'margin-top:6px;' },
				_('Not signed in.'));
		}

		var ctrlBtns = [
			acctSel,
			icons.btn('qrcode', _('Add Account'), 'cbi-button-apply', function() {
				self._showAddAccountModal('qr');
			})
		];
		if (accounts.length > 0) {
			ctrlBtns.push(icons.btn('refresh', _('Probe'), 'cbi-button-action', function() {
				self._pingAllAccounts(false);
			}));
			ctrlBtns.push(icons.btn('trash', _('Remove'), 'cbi-button-negative', function() {
				if (!cur) return;
				icons.ensureStyle();
				ui.showModal(_('Remove Account'), [
					E('p', { 'style': 'margin:0 0 8px 0;' },
						_('Remove account') + ' "' + (cur.nickname || cur.nn_id) + '"'),
					E('div', { 'style': 'display:flex;gap:8px;justify-content:flex-end;margin-top:16px;' }, [
						E('button', { 'class': 'cbi-button cbi-button-neutral', 'click': ui.hideModal }, _('Cancel')),
						E('button', {
							'class': 'cbi-button cbi-button-negative',
							'click': function() {
								ui.hideModal();
								callDeleteAccount(cur.nn_id).then(function(res) {
									if (res && res.code === 0) {
										ui.addNotification(null, E('p', {}, _('Account removed.')), 'info');
										self._reloadState();
									}
								});
							}
						}, _('Delete'))
					])
				]);
			}, false, accActive));
		}

		if (accActive) {
			ctrlBtns.push(E('span', { 'class': 'lg-help' }, _('Stop acceleration to switch or remove accounts.')));
		}

		this._acctRowWrap.innerHTML = '';
		this._acctRowWrap.appendChild(E('div', { 'class': 'lg-ctrl-line' }, ctrlBtns));
		this._acctRowWrap.appendChild(infoNode);
	},

	_renderEmulateCards: function() {
		var self = this;
		var acc = this._acc || {};
		var devPresets = acc.device_presets || [];
		var activeDPId = acc.active_device_preset_id || '';
		var curDP = null;
		devPresets.forEach(function(dp) { if (dp.id === activeDPId) curDP = dp; });
		if (!curDP && devPresets.length > 0) curDP = devPresets[0];
		var devCount = (curDP && curDP.devices) ? curDP.devices.length : 0;

		this._acctRowWrap = E('div', {});
		this._updateAccountsUI();

		this._editingPresetId = '';
		this._presetNameInput = E('input', {
			'type': 'text',
			'placeholder': _('Optional preset name'),
			'style': 'min-width:250px;'
		});
		this._gameSearchInput = E('input', {
			'type': 'text',
			'placeholder': _('Search game name...'),
			'style': 'min-width:240px;flex:1;max-width:340px;',
			'keydown': function(ev) {
				if (ev.key === 'Enter') {
					ev.preventDefault();
					self._searchGames(self._gameSearchInput.value);
				}
			}
		});
		this._catalogMeta = E('div', { 'class': 'lg-help' }, '');
		this._gameSel = E('select', { 'style': 'min-width:280px;' });
		this._areaSel = E('select', { 'style': 'min-width:240px;' });
		this._lineSel = E('select', { 'style': 'min-width:300px;' });
		this._lineTypeSel = E('select', { 'style': 'min-width:130px;display:none;' });

		this._gameSel.addEventListener('change', function() { self._onGameChanged(); });
		this._areaSel.addEventListener('change', function() { self._loadLines(); });
		this._lineSel.addEventListener('change', function() { self._syncLineTypeSelect(); });

		this._savePresetBtnLabel = E('span', {}, _('Save as Game Preset'));
		this._savePresetBtn = E('button', {
			'class': 'cbi-button cbi-button-apply',
			'click': function() { self._savePresetFromForm(false); }
		}, [icons.render('check', 14), this._savePresetBtnLabel]);

		this._saveAsNewBtn = icons.btn('download', _('Save as New Preset'), 'cbi-button-action', function() {
			self._savePresetFromForm(true);
		});
		this._saveAsNewBtn.style.display = 'none';

		this._cancelEditBtn = icons.btn('stop', _('Cancel Edit'), 'cbi-button-neutral', function() {
			self._setEditingPreset('');
		});
		this._cancelEditBtn.style.display = 'none';

		var scopeNode = E('div', { 'class': 'lg-ctrl-line' }, [
			devCount > 0
				? icons.badge(true, devCount + ' ' + _('devices') + (curDP ? (' · ' + curDP.name) : ''))
				: icons.badge(false, _('0 devices in active preset'), true),
			E('a', { 'href': L.url('admin/services/leigod/devices'), 'style': 'font-size:12px;' }, _('Devices'))
		]);

		var ctrlTitle = _('Control Mode') + ' — ' + _('Emulate Mode');
		var controlCard = icons.card(ctrlTitle, null, [
			icons.formRow(_('Account Instances'), [this._acctRowWrap]),
			icons.formRow(_('Search Game'), [
				this._gameSearchInput,
				icons.btn('search', _('Search'), 'cbi-button-action', function() {
					self._searchGames(self._gameSearchInput.value);
				}),
				icons.btn('download', _('Refresh Game Catalog'), 'cbi-button-neutral', function() {
					self._syncCatalog();
				})
			]),
			icons.formRow(_('Game Index'), this._catalogMeta),
			icons.formRow(_('Game'), this._gameSel),
			icons.formRow(_('Region / Area'), this._areaSel),
			icons.formRow(_('Server Line'), [
				this._lineSel,
				this._lineTypeSel,
				icons.btn('refresh', _('Ping Lines'), 'cbi-button-neutral', function() {
					self._pingVisibleLines();
				})
			]),
			icons.formRow(_('Preset Name'), this._presetNameInput),
			icons.formRow(_('Scope'), scopeNode),
			E('div', { 'class': 'lg-actions-footer' }, [
				this._savePresetBtn,
				this._saveAsNewBtn,
				this._cancelEditBtn
			])
		]);

		this._presetsWrap = E('div', {});
		this._renderGamePresetsTable();
		var presetsCard = icons.card(_('Game Presets'), null, [this._presetsWrap]);

		this._bodySection.innerHTML = '';
		this._bodySection.appendChild(controlCard);
		this._bodySection.appendChild(presetsCard);

		this._searchGames('');
		callRecentGames().then(function(res) {
			if (res && res.code === 0 && res.game_ids && res.game_ids.length > 0) {
				self._recentIds = res.game_ids;
				self._searchGames('', res.game_ids[0], 0, 0, 0, res.game_ids);
			}
		}).catch(function() {});
		if (!this._autoPinged && (acc.accounts || []).length > 0) {
			this._autoPinged = true;
			this._pingAllAccounts(true);
		}
	},

	_setEditingPreset: function(pid) {
		this._editingPresetId = pid || '';
		if (this._editingPresetId) {
			this._savePresetBtnLabel.textContent = _('Update Preset');
			this._saveAsNewBtn.style.display = 'inline-flex';
			this._cancelEditBtn.style.display = 'inline-flex';
		} else {
			this._savePresetBtnLabel.textContent = _('Save as Game Preset');
			this._saveAsNewBtn.style.display = 'none';
			this._cancelEditBtn.style.display = 'none';
			if (this._presetNameInput) this._presetNameInput.value = '';
		}
	},

	_syncCatalog: function() {
		var self = this;
		ui.showModal(_('Refreshing Game Catalog'), [
			E('p', { 'class': 'spinning' }, _('Executing...'))
		]);
		callSyncGames().then(function(res) {
			ui.hideModal();
			if (res && res.code === 0) {
				ui.addNotification(null, E('p', {},
					_('Game catalog updated:') + ' ' + (res.count || 0)), 'info');
				self._searchGames(self._gameSearchInput ? self._gameSearchInput.value : '');
			} else {
				ui.addNotification(null, E('p', {}, (res && res.message) || _('Failed to refresh game catalog')), 'error');
			}
		}).catch(function(err) {
			ui.hideModal();
			ui.addNotification(null, E('p', {}, String(err)), 'error');
		});
	},

	_searchGames: function(query, selectGameId, selectAreaId, selectLineId, selectLineType, ids) {
		var self = this;
		var seq = (this._searchReqSeq = (this._searchReqSeq || 0) + 1);
		callSearchGames(query || '', 25, ids || null).then(function(res) {
			if (seq !== self._searchReqSeq) return;
			if (!res || res.code !== 0) {
				if (self._catalogMeta)
					self._catalogMeta.textContent = (res && res.message) || _('Failed to load game catalog');
				return;
			}
			self._gamesList = res.items || [];
			if (self._catalogMeta) {
				var info = _('Indexed:') + ' ' + (res.total_catalog || 0) + ' · ' + fmtTimestamp(res.updated_at);
				if (!res.is_recent_view)
					info += ' · ' + _('Matched:') + ' ' + self._gamesList.length;
				self._catalogMeta.textContent = info;
			}

			self._gameSel.innerHTML = '';
			if (self._gamesList.length === 0) {
				self._gameSel.appendChild(E('option', { 'value': '0' },
					res.is_recent_view ? _('-- Search above --') : _('-- No match --')));
				self._areaSel.innerHTML = '';
				self._lineSel.innerHTML = '';
				return;
			}

			var targetGid = selectGameId || 0;
			if (!targetGid && self._acc && self._acc.game_presets && self._acc.game_presets.length > 0) {
				var aid = self._acc.active_game_preset_id || '';
				self._acc.game_presets.forEach(function(gp) {
					if (gp.id === aid) targetGid = gp.game_id;
				});
			}

			var matched = false;
			self._gamesList.forEach(function(g) {
				var opt = E('option', { 'value': String(g.id) },
					g.title + (g.title_en ? (' (' + g.title_en + ')') : ''));
				if (g.id === targetGid) {
					opt.selected = true;
					matched = true;
				}
				self._gameSel.appendChild(opt);
			});
			if (!matched && self._gameSel.options.length > 0)
				self._gameSel.selectedIndex = 0;

			self._onGameChanged(selectAreaId || 0, selectLineId || 0, selectLineType || 0);
		}).catch(function(err) {
			if (self._catalogMeta) self._catalogMeta.textContent = String(err);
		});
	},

	_getSelectedGameObj: function() {
		var gid = parseInt(this._gameSel && this._gameSel.value, 10) || 0;
		var list = this._gamesList || [];
		for (var i = 0; i < list.length; i++) {
			if (list[i].id === gid) return list[i];
		}
		return null;
	},

	_onGameChanged: function(overrideAreaId, overrideLineId, overrideLineType) {
		var g = this._getSelectedGameObj();
		this._areaSel.innerHTML = '';
		this._lineSel.innerHTML = '';
		if (this._lineTypeSel) {
			this._lineTypeSel.innerHTML = '';
			this._lineTypeSel.style.display = 'none';
		}
		if (!g || !g.areas || g.areas.length === 0) return;

		var wantArea = overrideAreaId || 0;
		this._pendingLineId = overrideLineId || 0;
		this._pendingLineType = overrideLineType || 0;

		var foundArea = false;
		g.areas.forEach(function(a) {
			var opt = E('option', { 'value': String(a.id) }, a.title);
			if (a.id === wantArea) {
				opt.selected = true;
				foundArea = true;
			}
			this._areaSel.appendChild(opt);
		}, this);
		if (!foundArea && this._areaSel.options.length > 0)
			this._areaSel.selectedIndex = 0;

		this._loadLines();
	},

	_syncLineTypeSelect: function(wantType) {
		if (!this._lineTypeSel) return;
		var lid = parseInt(this._lineSel && this._lineSel.value, 10) || 0;
		this._lineTypeSel.innerHTML = '';
		if (lid <= 0) {
			this._lineTypeSel.style.display = 'none';
			return;
		}
		var lineObj = null;
		var lines = this._linesList || [];
		for (var i = 0; i < lines.length; i++) {
			if (lines[i].line_id === lid) { lineObj = lines[i]; break; }
		}
		var types = (lineObj && Array.isArray(lineObj.line_types)) ? lineObj.line_types : [];
		if (types.length <= 1) {
			this._lineTypeSel.style.display = 'none';
			return;
		}
		var target = (wantType !== undefined && wantType !== null) ? parseInt(wantType, 10) : (lineObj.line_type || 0);
		var matched = false;
		types.forEach(function(t) {
			var tLabel = t.name ? _(t.name) : (_('Mode') + ' ' + t.type);
			var opt = E('option', { 'value': String(t.type) }, tLabel);
			if (t.type === target) {
				opt.selected = true;
				matched = true;
			}
			this._lineTypeSel.appendChild(opt);
		}, this);
		if (!matched && this._lineTypeSel.options.length > 0)
			this._lineTypeSel.selectedIndex = 0;
		this._lineTypeSel.style.display = 'inline-block';
	},

	_renderLineSelect: function(wantLineId, wantLineType) {
		var lines = this._linesList || [];
		var curVal = (wantLineId !== undefined && wantLineId !== null)
			? parseInt(wantLineId, 10)
			: (parseInt(this._lineSel && this._lineSel.value, 10) || 0);

		this._lineSel.innerHTML = '';
		var autoOpt = E('option', { 'value': '0' }, _('Auto (Smart Best)'));
		if (curVal === 0) autoOpt.selected = true;
		this._lineSel.appendChild(autoOpt);

		var groups = [];
		var groupMap = {};
		lines.forEach(function(l) {
			var rkey = l.region_key || 'OTHER';
			var rlabel = l.region_label || _('Other Lines');
			if (!groupMap[rkey]) {
				groupMap[rkey] = { key: rkey, label: rlabel, items: [] };
				groups.push(groupMap[rkey]);
			}
			groupMap[rkey].items.push(l);
		});

		groups.forEach(function(grp) {
			var og = E('optgroup', { 'label': _(grp.label) });
			grp.items.forEach(function(l) {
				var prefix = l.recommended ? ('[' + _('Smart') + '] ') : '';
				var ispTag = l.isp || l.provider || '';
				var delayStr = '';
				if (typeof l.measured_rtt === 'number') {
					if (l.measured_rtt >= 0) {
						var realTotal = l.measured_rtt + (l.server_delays || 0);
						delayStr = ' · ' + realTotal + 'ms (' + l.measured_rtt + '+' + (l.server_delays || 0) + ')';
					} else {
						delayStr = ' · ' + _('timeout');
					}
				} else if (l.leigod_total_delay > 0) {
					delayStr = ' · ~' + l.leigod_total_delay + 'ms';
				}
				var coordStr = '';
				var lat = parseFloat(l.latitude), lon = parseFloat(l.longitude);
				if (isFinite(lat) && isFinite(lon) && (lat !== 0 || lon !== 0)) {
					coordStr = ' · @' + lat.toFixed(2) + ',' + lon.toFixed(2);
				}
				var text = prefix + l.line_title + (ispTag ? (' (' + ispTag + ')') : '') + delayStr + coordStr;
				var opt = E('option', { 'value': String(l.line_id) }, text);
				if (l.line_id === curVal) opt.selected = true;
				og.appendChild(opt);
			});
			this._lineSel.appendChild(og);
		}, this);

		this._syncLineTypeSelect(wantLineType);
	},

	_loadLines: function() {
		var self = this;
		var gid = parseInt(this._gameSel && this._gameSel.value, 10) || 0;
		var aid = parseInt(this._areaSel && this._areaSel.value, 10) || 0;
		this._linesList = [];
		this._lineSel.innerHTML = '';
		this._lineSel.appendChild(E('option', { 'value': '0' }, _('Auto (Smart Best)')));
		if (this._lineTypeSel) {
			this._lineTypeSel.innerHTML = '';
			this._lineTypeSel.style.display = 'none';
		}

		if (gid <= 0 || aid <= 0 || !(this._acc && this._acc.logged_in))
			return;

		this._lineSel.appendChild(E('option', { 'value': '0', 'disabled': 'disabled' }, _('Loading...')));

		var seq = (this._lineReqSeq = (this._lineReqSeq || 0) + 1);
		callLineList(gid, aid).then(function(res) {
			if (seq !== self._lineReqSeq) return;
			if (!res || res.code !== 0 || !res.lines) {
				self._renderLineSelect(0, 0);
				return;
			}
			self._linesList = res.lines;
			self._isUdpPing = res.is_udp_ping;
			var wantLine = self._pendingLineId || 0;
			var wantType = self._pendingLineType || 0;
			self._pendingLineId = 0;
			self._pendingLineType = 0;
			self._renderLineSelect(wantLine, wantType);
		}).catch(function() {
			if (seq !== self._lineReqSeq) return;
			self._renderLineSelect(0, 0);
		});
	},

	_pingVisibleLines: function() {
		var self = this;
		var lines = this._linesList || [];
		if (lines.length === 0) {
			ui.addNotification(null, E('p', {}, _('No server lines loaded.')), 'warning');
			return;
		}
		var ips = [];
		lines.slice(0, 8).forEach(function(l) {
			if (l.speed_ip && ips.indexOf(l.speed_ip) === -1) ips.push(l.speed_ip);
		});
		if (ips.length === 0) return;

		ui.showModal(_('Probing Server Latency'), [
			E('p', { 'class': 'spinning' }, _('Executing...'))
		]);
		callPingLines(ips).then(function(res) {
			ui.hideModal();
			var map = (res && res.results) || {};
			lines.forEach(function(l) {
				if (l.speed_ip && map[l.speed_ip] !== undefined) {
					l.measured_rtt = map[l.speed_ip];
				}
			});
			var curLine = parseInt(self._lineSel && self._lineSel.value, 10) || 0;
			var curType = parseInt(self._lineTypeSel && self._lineTypeSel.value, 10) || 0;
			self._renderLineSelect(curLine, curType);
		}).catch(function(err) {
			ui.hideModal();
			ui.addNotification(null, E('p', {}, String(err)), 'error');
		});
	},

	_savePresetFromForm: function(forceNew) {
		var self = this;
		var g = this._getSelectedGameObj();
		var gid = g ? g.id : 0;
		var gName = g ? g.title : '';
		var aid = parseInt(this._areaSel && this._areaSel.value, 10) || 0;
		var region = (this._areaSel && this._areaSel.selectedOptions[0]) ? this._areaSel.selectedOptions[0].textContent : '';
		var lid = parseInt(this._lineSel && this._lineSel.value, 10) || 0;
		var ltype = (lid > 0 && this._lineTypeSel && this._lineTypeSel.style.display !== 'none')
			? (parseInt(this._lineTypeSel.value, 10) || 0)
			: 0;
		var lTitle = 'auto';
		if (lid > 0) {
			var lines = this._linesList || [];
			for (var i = 0; i < lines.length; i++) {
				if (lines[i].line_id === lid) {
					lTitle = lines[i].line_title;
					if (ltype > 0 && Array.isArray(lines[i].line_types)) {
						for (var j = 0; j < lines[i].line_types.length; j++) {
							if (lines[i].line_types[j].type === ltype) {
								lTitle += ' · ' + _(lines[i].line_types[j].name);
								break;
							}
						}
					}
					break;
				}
			}
		}
		if (gid <= 0 || aid <= 0) {
			ui.addNotification(null, E('p', {}, _('Game and region required.')), 'warning');
			return;
		}
		var pname = (this._presetNameInput ? this._presetNameInput.value : '').trim();
		var pid = forceNew ? '' : (this._editingPresetId || '');

		callSaveGamePreset(pid, pname, gid, gName, aid, region, lid, ltype, lTitle, true).then(function(res) {
			if (res && res.code === 0) {
				self._acc.game_presets = res.game_presets || [];
				self._acc.active_game_preset_id = res.active_game_preset_id || '';
				self._setEditingPreset('');
				self._renderGamePresetsTable();
				ui.addNotification(null, E('p', {}, _('Game preset saved and activated.')), 'info');
			} else {
				ui.addNotification(null, E('p', {}, (res && res.message) || _('Failed to save preset')), 'error');
			}
		});
	},

	_renderGamePresetsTable: function() {
		var self = this;
		var list = (this._acc && this._acc.game_presets) || [];
		var activeId = (this._acc && this._acc.active_game_preset_id) || '';
		this._presetsWrap.innerHTML = '';

		if (list.length === 0) {
			this._presetsWrap.appendChild(E('div', { 'class': 'lg-help' }, _('No game presets.')));
			return;
		}

		var bodyRows = list.map(function(p) {
			var isAct = (p.id === activeId);
			return E('tr', {}, [
				E('td', {}, isAct ? icons.badge(true, _('Active')) : E('span', { 'style': 'opacity:0.55;' }, '-')),
				E('td', { 'style': 'font-weight:600;' }, p.name || p.game_name),
				E('td', {}, p.game_name || ('#' + p.game_id)),
				E('td', {}, p.region || ('#' + p.area_id)),
				E('td', {}, (p.line_id > 0 && p.line) ? p.line : _('Auto')),
				E('td', {}, (self._speedTimes && self._speedTimes[p.game_id] !== undefined)
					? fmtQuota(self._speedTimes[p.game_id]) : '-'),
				E('td', {}, E('div', { 'class': 'lg-ctrl-line' }, [
					icons.btn('check', _('Activate'), isAct ? 'cbi-button-neutral' : 'cbi-button-apply', function() {
						callActivateGamePreset(p.id).then(function(res) {
							if (res && res.code === 0) {
								self._acc.active_game_preset_id = p.id;
								self._renderGamePresetsTable();
							}
						});
					}, true),
					icons.btn('sliders', _('Edit'), 'cbi-button-action', function() {
						self._setEditingPreset(p.id);
						if (self._presetNameInput) self._presetNameInput.value = p.name || '';
						if (self._gameSearchInput) self._gameSearchInput.value = p.game_name || '';
						self._searchGames(p.game_name || '', p.game_id, p.area_id, p.line_id, p.line_type || 0);
					}, true),
					icons.btn('trash', _('Delete'), 'cbi-button-negative', function() {
						icons.ensureStyle();
						ui.showModal(_('Delete Game Preset'), [
							E('p', { 'style': 'margin:0 0 8px 0;' },
								_('Delete preset') + ' "' + (p.name || p.game_name) + '"'),
							E('div', { 'style': 'display:flex;gap:8px;justify-content:flex-end;margin-top:16px;' }, [
								E('button', { 'class': 'cbi-button cbi-button-neutral', 'click': ui.hideModal }, _('Cancel')),
								E('button', {
									'class': 'cbi-button cbi-button-negative',
									'click': function() {
										ui.hideModal();
										callDeleteGamePreset(p.id).then(function(res) {
											if (res && res.code === 0) {
												self._acc.game_presets = res.game_presets || [];
												self._acc.active_game_preset_id = res.active_game_preset_id || '';
												if (self._editingPresetId === p.id) self._setEditingPreset('');
												self._renderGamePresetsTable();
												ui.addNotification(null, E('p', {}, _('Game preset deleted.')), 'info');
											}
										});
									}
								}, _('Delete'))
							])
						]);
					}, true)
				]))
			]);
		});

		this._presetsWrap.appendChild(E('div', { 'class': 'lg-table-wrap' }, [
			E('table', { 'class': 'lg-table' }, [
				E('thead', {}, [
					E('tr', {}, [
						E('th', { 'style': 'width:90px;' }, _('State')),
						E('th', {}, _('Preset Name')),
						E('th', {}, _('Game')),
						E('th', {}, _('Region')),
						E('th', {}, _('Line')),
						E('th', {}, _('Total Accelerated')),
						E('th', { 'style': 'width:220px;' }, _('Actions'))
					])
				]),
				E('tbody', {}, bodyRows)
			])
		]));

		// Lazily fetch cumulative per-game acceleration time once per id set.
		var idsKey = list.map(function(p) { return p.game_id; }).filter(Boolean).join(',');
		if (idsKey && this._speedStatsKey !== idsKey) {
			this._speedStatsKey = idsKey;
			callSpeedStats(list.map(function(p) { return p.game_id; })).then(function(res) {
				if (res && res.code === 0 && res.stats) {
					self._speedTimes = res.stats;
					self._renderGamePresetsTable();
				}
			}).catch(function() {});
		}
	},

	_reloadState: function() {
		var self = this;
		this._stopQrPoll();
		return Promise.all([
			callAccountStatus().catch(function() { return {}; }),
			callGetConfig().catch(function() { return {}; }),
			callGetStatus().catch(function() { return {}; })
		]).then(function(data) {
			self._acc = data[0] || {};
			self._cfg = data[1] || {};
			self._st = data[2] || {};
			self._renderModeSettingsCard();
			if (isPcControlMode(self._acc.control_mode || self._st.control_mode || self._cfg.control_mode)) {
				self._renderEmulateCards();
			} else {
				self._renderCompanionControlCard();
			}
		});
	},

	render: function(data) {
		this._acc = (data && data[0]) || {};
		this._cfg = (data && data[1]) || {};
		this._st = (data && data[2]) || {};
		this._gamesList = [];
		this._linesList = [];
		this._autoPinged = false;

		this._modeSettingsSection = E('div', {});
		this._bodySection = E('div', {});

		this._renderModeSettingsCard();
		if (isPcControlMode(this._acc.control_mode || this._st.control_mode || this._cfg.control_mode)) {
			this._renderEmulateCards();
		} else {
			this._renderCompanionControlCard();
		}

		return icons.page('sliders', _('Mode'), null, [
			this._modeSettingsSection,
			this._bodySection
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
