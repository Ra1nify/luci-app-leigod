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
		'auto_pause', 'idle_stop', 'idle_timeout', 'start_guard', 'start_timeout',
		'nss_flush', 'log_level', 'base_allow_mode', 'hosts_mode'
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
			E('ul', { 'style': 'margin:0;padding-left:18px;font-size:12.5px;line-height:1.6;margin-bottom:12px;' }, [
				E('li', {}, _('TCP Auto-Fallback only retries TCP connections rejected or dropped with 0 bytes returned (15-min cache). UDP battle packets are never rolled back to avoid session IP change and mid-match disconnects.')),
				E('li', {}, _('In Smart mode, Fake-IP (198.18.0.0/15) on TCP 80/443 is resolved inside the 5438 tunnel via SNI, and UDP/443 QUIC passes through to lower Proxies.')),
				E('li', {}, _('Limitation: Rare games that resolve domain names first and then send non-443 UDP to Fake-IP may still be affected by another Proxy\'s Fake-IP mode. If matchmaking drifts or disconnects, switch the other Proxy to Redir-Host, bypass the device MAC in that Proxy, or disable other Proxy accelerators.'))
			]),
			E('div', { 'style': 'font-weight:600;margin-bottom:6px;' }, _('3. Rule Scope & Wrapper Translation')),
			E('ul', { 'style': 'margin:0;padding-left:18px;font-size:12.5px;line-height:1.6;margin-bottom:12px;' }, [
				E('li', {}, _('The server LRS1 scope is the source of truth. The built-in allow list is off by default and only used as fallback when LRS1 is empty.')),
				E('li', {}, _('cdnredirectdomains= entries are bypassed (CDN-static content served from edge). hosts= entries are ignored unless the hosts= test switch is enabled.')),
				E('li', {}, _('Custom allow/deny domains take precedence in Smart mode. The non-game exclusion preset only adds deny entries.'))
			]),
			E('div', { 'style': 'font-weight:600;margin-bottom:6px;' }, _('4. Timer, Idle & Startup Guard')),
			E('ul', { 'style': 'margin:0;padding-left:18px;font-size:12.5px;line-height:1.6;' }, [
				E('li', {}, _('Auto-pause freezes quota on acceleration stop. Idle stop warns at the idle threshold and halts the tunnel at 3x the threshold if still no game traffic (in-game/lobby UDP presence keeps it alive). Startup guard stops acceleration and pauses the timer if the game produces no traffic within the startup timeout.')),
				E('li', {}, _('NSS conntrack flush evicts hardware-offloaded flows when the ecm module is loaded so new connections enter the acceleration path immediately.'))
			])
		];
	},

	render: function(data) {
		var self = this;
		var cfg = (data && data[0]) || {};
		var st = (data && data[1]) || {};

		var idleTimeout = Number(cfg.idle_timeout) || 300;
		if (idleTimeout < 15) idleTimeout = 15;
		if (idleTimeout > 7200) idleTimeout = 7200;
		var idleChoices = [15, 30, 60, 180, 300, 600, 900, 1800];
		if (idleChoices.indexOf(idleTimeout) === -1) idleChoices.push(idleTimeout);
		idleChoices.sort(function(a, b) { return a - b; });
		var idleTimeoutEl = icons.select(idleChoices.map(function(v) {
			return {
				value: String(v),
				label: (v % 60 === 0) ? ((v / 60) + ' ' + _('minutes')) : (v + ' ' + _('seconds'))
			};
		}), String(idleTimeout), null, { 'style': 'min-width:180px;' });

		var startTimeout = Number(cfg.start_timeout) || 600;
		if (startTimeout < 15) startTimeout = 15;
		if (startTimeout > 7200) startTimeout = 7200;
		var startChoices = [15, 30, 60, 180, 300, 600, 900, 1800];
		if (startChoices.indexOf(startTimeout) === -1) startChoices.push(startTimeout);
		startChoices.sort(function(a, b) { return a - b; });
		var startTimeoutEl = icons.select(startChoices.map(function(v) {
			return {
				value: String(v),
				label: (v % 60 === 0) ? ((v / 60) + ' ' + _('minutes')) : (v + ' ' + _('seconds'))
			};
		}), String(startTimeout), null, { 'style': 'min-width:180px;' });
		var startGuardEl = icons.checkbox(!!cfg.start_guard, function() {
			startTimeoutEl.disabled = !startGuardEl.checked;
		});
		startTimeoutEl.disabled = !startGuardEl.checked;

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

		var baseAllowSel = icons.select([
			{ value: 'off', label: _('Server rules only (Recommended)') },
			{ value: 'fallback', label: _('Built-in only if server rules empty') },
			{ value: 'always', label: _('Built-in + server rules') }
		], cfg.base_allow_mode || 'off', null, { 'style': 'min-width:240px;' });
		if (!hasOssCore) baseAllowSel.disabled = true;

		var hostsSel = icons.select([
			{ value: 'ignore', label: _('Ignore hosts= (Recommended)') },
			{ value: 'bypass', label: _('hosts= → direct') },
			{ value: 'block', label: _('hosts= → block locally') }
		], cfg.hosts_mode || 'ignore', null, { 'style': 'min-width:240px;' });
		if (!hasOssCore) hostsSel.disabled = true;

		var excludePresetBtn = icons.btn('broom', _('Exclude Non-Game Apps'), 'cbi-button-neutral', function() {
			var preset = [
				'*.twitch.tv', 'www.twitch.tv', '*.jtvnw.net', '*.ttvnw.net',
				'usher.ttvnw.net', 'irc-ws.chat.twitch.tv',
				'*.hoyoverse.com',
				'images.steamusercontent.com', 'steamuserimages-a.akamaihd.net',
				'cdn.*.steamstatic.com', 'shared.steamstatic.com'
			];
			var cur = (customDenyEl.value || '').split(',').map(function(s) { return s.trim(); }).filter(Boolean);
			preset.forEach(function(d) {
				if (cur.indexOf(d) === -1) cur.push(d);
			});
			customDenyEl.value = cur.join(', ');
			ui.addNotification(null, E('p', {}, _('Preset written to Custom Bypass Domains. Save to apply (deny only).')), 'info');
		}, true);
		if (!hasOssCore) excludePresetBtn.disabled = true;
		updateRoutingState();

		var routingTipsBtn = icons.tipBtn(_('Tips'), _('Routing & Coexistence Spec'), function() {
			return self._buildRoutingTipsBody();
		});
		var timerTipsBtn = icons.tipBtn(_('Tips'), _('Routing & Coexistence Spec'), function() {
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
				!!startGuardEl.checked,
				parseInt(startTimeoutEl.value, 10) || 600,
				!!nssEl.checked,
				logLevelEl.value,
				(!baseAllowSel.disabled && baseAllowSel.value) ? baseAllowSel.value : null,
				(!hostsSel.disabled && hostsSel.value) ? hostsSel.value : null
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
				icons.formRow(_('OSS Routing Mode'), routingSel),
				icons.formRow(_('Built-in Allow List'), baseAllowSel),
				icons.formRow(_('hosts= Handling'), hostsSel),
				icons.formRow(_('TCP Auto-Fallback'), tcpFallbackEl),
				icons.formRow(_('Custom Allow Domains'), customAllowEl),
				icons.formRow(_('Custom Bypass Domains'), [customDenyEl, excludePresetBtn])
			], routingTipsBtn),
			icons.card(_('Timer & Idle Guard'), null, [
				icons.formRow(_('Auto-Pause Timer on Stop'), autoPauseEl),
				icons.formRow(_('Auto-Stop on Idle Tunnel'), [idleStopEl, idleTimeoutEl]),
				icons.formRow(_('Startup Guard'), [startGuardEl, startTimeoutEl])
			], timerTipsBtn),
			icons.card(_('System & Maintenance'), null, [
				icons.formRow(_('OSS TUN Frontend Engine'), [tunSel, E('span', { 'class': 'lg-help' }, tunHint)]),
				icons.formRow(_('Enable on Boot'), enabledEl),
				icons.formRow(_('Qualcomm NSS Conntrack Flush'), nssEl),
				icons.formRow(_('Log Level'), logLevelEl),
				E('div', { 'class': 'lg-actions-footer', 'style': 'justify-content:space-between;' }, [cleanBtn, saveBtn])
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
