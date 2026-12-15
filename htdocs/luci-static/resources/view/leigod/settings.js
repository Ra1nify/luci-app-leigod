'use strict';
'require view';
'require rpc';
'require ui';
'require leigod.icons as icons';

var callGetConfig = rpc.declare({
	object: 'luci.leigod',
	method: 'get_config',
	expect: {}
});

var callGetStatus = rpc.declare({
	object: 'luci.leigod',
	method: 'get_status',
	expect: {}
});

var callSetConfig = rpc.declare({
	object: 'luci.leigod',
	method: 'set_config',
	params: [
		'enabled', 'mode', 'fw_backend', 'tun_engine',
		'oss_routing_mode', 'oss_tcp_fallback', 'oss_custom_allow', 'oss_custom_deny',
		'auto_pause', 'idle_stop', 'idle_timeout', 'nss_flush', 'log_level'
	],
	expect: {}
});

var callCleanResidual = rpc.declare({
	object: 'luci.leigod',
	method: 'clean_residual',
	expect: {}
});

return view.extend({
	load: function() {
		return Promise.all([
			callGetConfig().catch(function() { return {}; }),
			callGetStatus().catch(function() { return {}; })
		]);
	},

	_buildRoutingTipsBody: function() {
		return [
			E('div', { 'style': 'font-weight:600;margin-bottom:6px;' }, _('1. Routing Mode Effect')),
			E('div', { 'class': 'lg-table-wrap', 'style': 'margin-bottom:12px;' }, [
				E('table', { 'class': 'lg-table' }, [
					E('thead', {}, [
						E('tr', {}, [
							E('th', {}, _('Mode')),
							E('th', {}, _('Behavior')),
							E('th', {}, _('Best For'))
						])
					]),
					E('tbody', {}, [
						E('tr', {}, [
							E('td', { 'style': 'font-weight:600;white-space:nowrap;' }, _('Smart Game Mode')),
							E('td', {}, _('Cloud lrs1 + TLS SNI/Host sniffing on 80/443; non-game web, UDP/443 QUIC, and CDN downloads bypass to direct / lower Proxy while raw game UDP & game TCP accelerate.')),
							E('td', {}, _('PC / mixed-use devices'))
						]),
						E('tr', {}, [
							E('td', { 'style': 'font-weight:600;white-space:nowrap;' }, _('GeoIP Overseas Mode')),
							E('td', {}, _('Bypasses China IP & 198.18.0.0/15 Fake-IP; routes all other overseas traffic via Leigod.')),
							E('td', {}, _('Consoles (PS5 / Switch / Xbox)'))
						]),
						E('tr', {}, [
							E('td', { 'style': 'font-weight:600;white-space:nowrap;' }, _('Global Mode')),
							E('td', {}, _('Forces all non-LAN traffic via Leigod. May slow domestic sites or break filtered web domains.')),
							E('td', {}, _('Strict region troubleshooting'))
						])
					])
				])
			]),
			E('div', { 'style': 'font-weight:600;margin-bottom:6px;' }, _('2. TCP Auto-Fallback & Proxy Coexistence Notes')),
			E('ul', { 'style': 'margin:0;padding-left:18px;font-size:12.5px;line-height:1.6;' }, [
				E('li', {}, _('TCP Auto-Fallback only retries TCP connections rejected or dropped with 0 bytes returned (15-min cache). UDP battle packets are never rolled back to avoid session IP change and mid-match disconnects.')),
				E('li', {}, _('In Smart mode, Fake-IP (198.18.0.0/15) on TCP 80/443 is resolved inside the 5438 tunnel via SNI, and UDP/443 QUIC passes through to lower Proxies.')),
				E('li', {}, _('Limitation: Rare games that resolve domain names first and then send non-443 UDP to Fake-IP may still be affected by another Proxy\'s Fake-IP mode. If matchmaking drifts or disconnects, switch the other Proxy to Redir-Host, bypass the device MAC in that Proxy, or disable other Proxy accelerators.'))
			])
		];
	},

	render: function(data) {
		var self = this;
		var cfg = (data && data[0]) || {};
		var st = (data && data[1]) || {};

		var idleMins = Math.max(1, Math.round((Number(cfg.idle_timeout) || 300) / 60));
		var idleVal = (idleMins <= 3) ? '180' : (idleMins <= 5 ? '300' : (idleMins <= 10 ? '600' : (idleMins <= 15 ? '900' : '1800')));
		var idleTimeoutEl = icons.select([
			{ value: '180', label: '3 ' + _('minutes') },
			{ value: '300', label: '5 ' + _('minutes') },
			{ value: '600', label: '10 ' + _('minutes') },
			{ value: '900', label: '15 ' + _('minutes') },
			{ value: '1800', label: '30 ' + _('minutes') }
		], idleVal, null, { 'style': 'min-width:180px;' });

		var enabledEl = icons.checkbox(cfg.enabled !== false);
		var autoPauseEl = icons.checkbox(cfg.auto_pause !== false);
		var idleStopEl = icons.checkbox(!!cfg.idle_stop, function() {
			idleTimeoutEl.disabled = !idleStopEl.checked;
		});
		var nssEl = icons.checkbox(cfg.nss_flush !== false);
		idleTimeoutEl.disabled = !idleStopEl.checked;

		// Two-layer gate for OSS TUN frontend engine selection:
		// Layer 1: leigod-oss-core must be installed; otherwise disabled.
		// Layer 2: Only show installed engines from {mihomo, sing-box, clash-rs};
		//          if none are installed, disabled with hint.
		var engines = st.oss_engines || {};
		var hasOssCore = !!(st.oss_installed || (engines['leigod-oss-core'] && engines['leigod-oss-core'].installed));
		var installedTun = ['mihomo', 'sing-box', 'clash-rs'].filter(function(name) {
			return engines[name] && engines[name].installed;
		});

		var tunSel, tunHint, tunSelectedVal = null;
		if (!hasOssCore) {
			tunSel = icons.select([{ value: '', label: _('leigod-oss-core not installed') }], '', null, { 'style': 'min-width:220px;' });
			tunSel.disabled = true;
			tunHint = _('Requires leigod-oss-core.');
		} else if (installedTun.length === 0) {
			tunSel = icons.select([{ value: '', label: _('No TUN engine installed') }], '', null, { 'style': 'min-width:220px;' });
			tunSel.disabled = true;
			tunHint = _('Requires mihomo / sing-box / clash-rs via apk / opkg.');
		} else {
			var curTun = cfg.tun_engine || st.tun_engine || installedTun[0];
			if (installedTun.indexOf(curTun) === -1) curTun = installedTun[0];
			tunSelectedVal = curTun;
			var tunOpts = installedTun.map(function(name) {
				var ver = (engines[name] && engines[name].version) ? (' (' + engines[name].version.split(' ')[0] + ')') : '';
				return { value: name, label: name + ver };
			});
			tunSel = icons.select(tunOpts, curTun, null, { 'style': 'min-width:220px;' });
			tunHint = _('Effective only under OSS + TUN.');
		}

		// OSS Routing Mode & TCP Auto-Fallback
		var curRouting = cfg.oss_routing_mode || 'smart';
		var customAllowEl = E('input', {
			'type': 'text',
			'value': cfg.oss_custom_allow || '',
			'placeholder': '*.example-game.com, lobby.game.net',
			'style': 'min-width:280px;flex:1;max-width:460px;'
		});
		var customDenyEl = E('input', {
			'type': 'text',
			'value': cfg.oss_custom_deny || '',
			'placeholder': '*.cdn-download.com, dl.game.net',
			'style': 'min-width:280px;flex:1;max-width:460px;'
		});
		var routingTipEl = E('span', { 'class': 'lg-help' }, '');

		function updateRoutingState() {
			var m = routingSel.value;
			var isSmart = (m === 'smart');
			customAllowEl.disabled = !hasOssCore || !isSmart;
			customDenyEl.disabled = !hasOssCore || !isSmart;
			if (m === 'smart') {
				routingTipEl.textContent = _('Accelerate game auth & UDP; bypass web & CDN downloads.');
			} else if (m === 'geoip') {
				routingTipEl.textContent = _('Bypass China IP & Fake-IP; accelerate all other overseas traffic.');
			} else {
				routingTipEl.textContent = _('Force all non-LAN traffic via Leigod.');
			}
		}

		var routingSel = icons.select([
			{ value: 'smart', label: _('Smart Game Mode (Recommended)') },
			{ value: 'geoip', label: _('GeoIP Overseas Mode') },
			{ value: 'global', label: _('Global Mode') }
		], curRouting, updateRoutingState, { 'style': 'min-width:240px;' });
		if (!hasOssCore) routingSel.disabled = true;

		var tcpFallbackEl = icons.checkbox(cfg.oss_tcp_fallback !== false);
		if (!hasOssCore) tcpFallbackEl.disabled = true;
		updateRoutingState();

		var routingTipsBtn = icons.tipBtn(_('Tips'), _('Routing & Coexistence Spec'), function() {
			return self._buildRoutingTipsBody();
		});

		var logLevelEl = icons.select([
			{ value: 'none', label: 'none (' + _('Off') + ')' },
			{ value: 'info', label: 'info' },
			{ value: 'debug', label: 'debug' },
			{ value: 'warn', label: 'warn' },
			{ value: 'err', label: 'err' }
		], cfg.log_level || 'info', null, { 'style': 'min-width:180px;' });

		var saveBtn = icons.btn('check', _('Save Settings'), 'cbi-button-apply', function() {
			ui.showModal(_('Applying Settings'), [
				E('p', { 'class': 'spinning' }, _('Executing...'))
			]);
			var nextTun = (!tunSel.disabled && tunSel.value) ? tunSel.value : tunSelectedVal;
			callSetConfig(
				!!enabledEl.checked,
				null,
				null,
				nextTun,
				routingSel.value || 'smart',
				!!tcpFallbackEl.checked,
				(customAllowEl.value || '').trim(),
				(customDenyEl.value || '').trim(),
				!!autoPauseEl.checked,
				!!idleStopEl.checked,
				parseInt(idleTimeoutEl.value, 10) || 300,
				!!nssEl.checked,
				logLevelEl.value
			).then(function(res) {
				ui.hideModal();
				if (res && res.code === 0) {
					ui.addNotification(null, E('p', {}, res.message || _('Settings applied')), 'info');
				} else {
					ui.addNotification(null, E('p', {}, (res && res.message) || _('Failed to apply settings')), 'error');
				}
			}).catch(function(err) {
				ui.hideModal();
				ui.addNotification(null, E('p', {}, String(err)), 'error');
			});
		});

		var cleanBtn = icons.btn('broom', _('Clean Residual Rules'), 'cbi-button-neutral', function() {
			ui.showModal(_('Cleaning Residual State'), [
				E('p', { 'class': 'spinning' }, _('Executing...'))
			]);
			callCleanResidual().then(function(res) {
				ui.hideModal();
				if (res && res.code === 0) {
					ui.addNotification(null, E('p', {}, res.message || _('Operation completed')), 'info');
				} else {
					ui.addNotification(null, E('p', {}, (res && res.message) || _('Operation failed')), 'error');
				}
			}).catch(function(err) {
				ui.hideModal();
				ui.addNotification(null, E('p', {}, String(err)), 'error');
			});
		});

		return icons.page('sliders', _('Settings'), null, [
			icons.card(_('Routing & Fallback'), _('OSS Core scope; effective on next start.'), [
				icons.formRow(_('OSS Routing Mode'), routingSel, routingTipEl),
				icons.formRow(_('TCP Auto-Fallback'), [
					tcpFallbackEl,
					E('span', { 'class': 'lg-help' }, _('Replay 0-byte dropped TCP direct / via Proxy (15m TTL).'))
				]),
				icons.formRow(_('Custom Allow Domains'), [
					customAllowEl,
					E('span', { 'class': 'lg-help' }, _('Override to accelerate in Smart mode.'))
				]),
				icons.formRow(_('Custom Bypass Domains'), [
					customDenyEl,
					E('span', { 'class': 'lg-help' }, _('Override to bypass in Smart mode.'))
				])
			], routingTipsBtn),
			icons.card(_('Timer & Idle Guard'), null, [
				icons.formRow(_('Auto-Pause Timer on Stop'), [autoPauseEl, E('span', { 'class': 'lg-help' }, _('Pause quota on acceleration stop.'))]),
				icons.formRow(_('Auto-Stop on Idle Tunnel'), [idleStopEl, E('span', { 'class': 'lg-help' }, _('Halt tunnel and pause timer after idle threshold.'))]),
				icons.formRow(_('Idle Timeout'), idleTimeoutEl)
			]),
			icons.card(_('System & Maintenance'), null, [
				icons.formRow(_('OSS TUN Frontend Engine'), [tunSel, E('span', { 'class': 'lg-help' }, tunHint)]),
				icons.formRow(_('Enable on Boot'), [enabledEl, E('span', { 'class': 'lg-help' }, _('Launch daemon at boot.'))]),
				icons.formRow(_('Qualcomm NSS Conntrack Flush'), [nssEl, E('span', { 'class': 'lg-help' }, _('Flush NSS flows when ecm is loaded.'))]),
				icons.formRow(_('Log Level'), logLevelEl),
				E('div', { 'class': 'lg-actions-footer', 'style': 'justify-content:space-between;' }, [cleanBtn, saveBtn])
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
