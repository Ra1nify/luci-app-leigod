'use strict';
'require view';
'require rpc';
'require poll';
'require ui';
'require leigod.icons as icons';

var callGetStatus = rpc.declare({
	object: 'luci.leigod',
	method: 'get_status',
	expect: {}
});

var callAccountStatus = rpc.declare({
	object: 'luci.leigod',
	method: 'account_status',
	expect: {}
});

var callGetPresets = rpc.declare({
	object: 'luci.leigod',
	method: 'get_presets',
	expect: {}
});

var callActivateGamePreset = rpc.declare({
	object: 'luci.leigod',
	method: 'activate_game_preset',
	params: ['id'],
	expect: {}
});

var callActivateDevicePreset = rpc.declare({
	object: 'luci.leigod',
	method: 'activate_device_preset',
	params: ['id'],
	expect: {}
});

var callTunnelInfo = rpc.declare({
	object: 'luci.leigod',
	method: 'tunnel_info',
	expect: {}
});

var callGameCheck = rpc.declare({
	object: 'luci.leigod',
	method: 'game_check',
	expect: {}
});

var callPauseTime = rpc.declare({
	object: 'luci.leigod',
	method: 'pause_time',
	expect: {}
});

var callResumeTime = rpc.declare({
	object: 'luci.leigod',
	method: 'resume_time',
	expect: {}
});

var callStartAcc = rpc.declare({
	object: 'luci.leigod',
	method: 'start_acc',
	params: ['game_preset_id', 'device_preset_id', 'game_id', 'game_title', 'area_id', 'area_title', 'line_id', 'line_title', 'auto_pause'],
	expect: {}
});

var callStopAcc = rpc.declare({
	object: 'luci.leigod',
	method: 'stop_acc',
	params: ['auto_pause'],
	expect: {}
});

var callStart = rpc.declare({
	object: 'luci.leigod',
	method: 'start',
	expect: {}
});

var callStop = rpc.declare({
	object: 'luci.leigod',
	method: 'stop',
	expect: {}
});

var callRestart = rpc.declare({
	object: 'luci.leigod',
	method: 'restart',
	expect: {}
});

function fmtBytes(n) {
	n = Number(n) || 0;
	if (n < 1024) return n + ' B';
	if (n < 1048576) return (n / 1024).toFixed(1) + ' KB';
	return (n / 1048576).toFixed(2) + ' MB';
}

// expired_time comes back either as a formatted string ("8765小时34分",
// sometimes with 秒) or as a number (seconds remaining / epoch). Always
// render the seconds unit so the precision is explicit.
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

function normMode(cm) {
	if (cm === 'emulate' || cm === 'revanced') return 'emulate';
	return 'companion';
}

function isPcControlMode(cm) {
	return normMode(cm) === 'emulate';
}

function isOssCore(st) {
	return normMode(st && st.control_mode) === 'emulate' && st && st.core_engine === 'oss';
}

function modeDisplayName(cm) {
	return normMode(cm) === 'emulate' ? _('Emulate Mode') : _('@Deprecated Companion Mode');
}

return view.extend({
	load: function() {
		return callGetStatus().catch(function() { return {}; }).then(function(st) {
			var isPc = isPcControlMode(st && st.control_mode);
			return Promise.all([
				Promise.resolve(st || {}),
				callTunnelInfo().catch(function() { return {}; }),
				isPc
					? callAccountStatus().catch(function() { return {}; })
					: callGetPresets().catch(function() { return {}; })
			]);
		});
	},

	_isAccActive: function(st, acc, tunnel) {
		var isEmulate = isPcControlMode(st && st.control_mode);
		if (isEmulate && acc && acc.pause_status === 1) return false;
		if (tunnel && tunnel.active) return true;
		if (acc && acc.active_acc && acc.active_acc.active) return true;
		if (st && (st.active_devices || 0) > 0) return true;
		return false;
	},

	_renderProxyNode: function(st) {
		var p = st.proxy || {};
		if (!p.present) {
			return E('span', { 'style': 'opacity:0.75;' }, _('Not detected'));
		}

		var engines = p.engines || [];
		var mark = p.needed_mark || '0x99';

		if (p.nikki_present && !p.nikki_ok) {
			return icons.badge(false, _('Missing mark:') + ' ' + mark + ' (Nikki)', true);
		}

		var others = engines.filter(function(name) { return name !== 'nikki'; });
		if (others.length === 0 && p.nikki_present && p.nikki_ok) {
			return icons.badge(true, _('Bypass configured') + ' (Nikki: ' + mark + ')');
		}

		var label = engines.join(', ');
		if (others.length > 0) {
			return icons.badge(true, _('Detected:') + ' ' + label + ' — ' + _('may interfere with Leigod acceleration'), true);
		}
		if (p.nikki_present) {
			return icons.badge(true, _('Detected:') + ' ' + label + ' — ' + _('may interfere with Leigod acceleration'), true);
		}
		return icons.badge(true, _('Detected:') + ' ' + label);
	},

	_findPreset: function(list, activeId) {
		if (!list || list.length === 0) return null;
		for (var i = 0; i < list.length; i++) {
			if (list[i] && list[i].id === activeId) return list[i];
		}
		return list[0];
	},

	_presetDisplayName: function(p) {
		if (!p) return '';
		return p.name || p.game_name || p.id || '';
	},

	_renderDevicePresetNode: function(accActive) {
		var self = this;
		var list = (this._presets && this._presets.device_presets) || [];
		var activeId = (this._presets && this._presets.active_device_preset_id) || '';
		var cur = this._findPreset(list, activeId);
		var manageLink = E('a', { 'href': L.url('admin/services/leigod/devices'), 'style': 'font-size:12px;' },
			_('Devices'));

		if (accActive) {
			var activeAcc = (this._acc && this._acc.active_acc && this._acc.active_acc.active) ? this._acc.active_acc : null;
			var name = (activeAcc && activeAcc.device_preset_name) || (cur && cur.name) || _('Active Devices');
			var cnt = (activeAcc && activeAcc.devices && activeAcc.devices.length) ||
				(this._lastSt && this._lastSt.active_devices) ||
				(cur && cur.devices ? cur.devices.length : 0);
			return E('div', { 'class': 'lg-ctrl-line' }, [
				icons.badge(true, name + ' (' + cnt + ' ' + _('devices') + ')'),
				E('span', { 'class': 'lg-help' }, _('Read-only'))
			]);
		}

		if (list.length === 0) {
			return E('div', { 'class': 'lg-ctrl-line' }, [
				icons.badge(false, _('No device presets'), true),
				manageLink
			]);
		}

		var sel = icons.select(
			list.map(function(p) {
				var cnt = (p.devices && p.devices.length) || 0;
				return { value: p.id, label: (p.name || p.id) + ' (' + cnt + ')' };
			}),
			cur ? cur.id : '',
			function() {
				var chosenId = sel.value;
				callActivateDevicePreset(chosenId).then(function(res) {
					if (res && res.code === 0) {
						self._presets.active_device_preset_id = chosenId;
						self._presets.device_presets = res.device_presets || self._presets.device_presets;
						ui.addNotification(null, E('p', {}, _('Active device preset updated.')), 'info');
					}
				});
			},
			{ 'style': 'min-width:230px;' }
		);

		return E('div', { 'class': 'lg-ctrl-line' }, [sel, manageLink]);
	},

	_renderGamePresetNode: function(accActive) {
		var self = this;
		var list = (this._presets && this._presets.game_presets) || [];
		var activeId = (this._presets && this._presets.active_game_preset_id) || '';
		var cur = this._findPreset(list, activeId);
		var activeAcc = (this._acc && this._acc.active_acc && this._acc.active_acc.active) ? this._acc.active_acc : null;
		var manageLink = E('a', { 'href': L.url('admin/services/leigod/mode'), 'style': 'font-size:12px;' },
			_('Mode'));

		if (accActive) {
			var label;
			if (activeAcc) {
				label = (activeAcc.game_preset_name ? '[' + activeAcc.game_preset_name + '] ' : '') +
					(activeAcc.game_title || '-') +
					(activeAcc.area_title ? ' / ' + activeAcc.area_title : '') +
					(activeAcc.line_title ? ' / ' + activeAcc.line_title : '');
			} else if (cur) {
				label = this._presetDisplayName(cur) + ' (' + cur.game_name + ' / ' + (cur.region || '-') + ' / ' + (cur.line || 'auto') + ')';
			} else {
				label = (this._lastSt && this._lastSt.active_game) || '-';
			}
			return E('div', { 'class': 'lg-ctrl-line' }, [
				icons.badge(true, label),
				E('span', { 'class': 'lg-help' }, _('Read-only'))
			]);
		}

		if (list.length === 0) {
			return E('div', { 'class': 'lg-ctrl-line' }, [
				icons.badge(false, _('No game presets'), true),
				manageLink
			]);
		}

		var sel = icons.select(
			list.map(function(p) {
				var desc = self._presetDisplayName(p) + ' · ' + (p.region || '-') + ' · ' + (p.line || 'auto');
				return { value: p.id, label: desc };
			}),
			cur ? cur.id : '',
			function() {
				var chosenId = sel.value;
				callActivateGamePreset(chosenId).then(function(res) {
					if (res && res.code === 0) {
						self._presets.active_game_preset_id = chosenId;
						self._presets.game_presets = res.game_presets || self._presets.game_presets;
						ui.addNotification(null, E('p', {}, _('Active game preset updated.')), 'info');
					}
				});
			},
			{ 'style': 'min-width:250px;' }
		);

		return E('div', { 'class': 'lg-ctrl-line' }, [sel, manageLink]);
	},

	_renderChecklistBanner: function(st, acc) {
		var mode = normMode(st && st.control_mode);
		var isEmulate = (mode === 'emulate');
		var isOss = isOssCore(st);
		var checks = [];

		if (isOss) {
			if (!st.oss_installed) {
				checks.push({
					label: _('leigod-oss-core missing'),
					href: L.url('admin/services/leigod/deps'),
					linkText: _('Dependencies')
				});
			}
			if (st.mode === 'tun') {
				var engines = st.oss_engines || {};
				var te = st.tun_engine || 'mihomo';
				if (!engines[te] || !engines[te].installed) {
					checks.push({
						label: te + ' ' + _('missing (TUN)'),
						href: L.url('admin/services/leigod/deps'),
						linkText: _('Dependencies')
					});
				}
			}
			if (!st.geoip_installed) {
				checks.push({
					label: _('China IP GeoIP missing'),
					href: L.url('admin/services/leigod/deps'),
					linkText: _('Dependencies')
				});
			}
		} else if (!st.installed) {
			checks.push({
				label: _('leigod-acc-bundle missing'),
				href: L.url('admin/services/leigod/deps'),
				linkText: _('Dependencies')
			});
		}

		if (isEmulate) {
			var hasValidAcct = !!(acc && acc.logged_in && acc.valid !== false);
			if (!hasValidAcct) {
				checks.push({
					label: _('No valid Emulate account'),
					href: L.url('admin/services/leigod/mode'),
					linkText: _('Mode')
				});
			}
			var gps = (this._presets && this._presets.game_presets) || [];
			if (gps.length === 0) {
				checks.push({
					label: _('No Game Preset'),
					href: L.url('admin/services/leigod/mode'),
					linkText: _('Mode')
				});
			}
		}

		var dps = (this._presets && this._presets.device_presets) || [];
		var curDP = this._findPreset(dps, this._presets && this._presets.active_device_preset_id);
		if (!curDP || !curDP.devices || curDP.devices.length === 0) {
			checks.push({
				label: _('No devices in active preset'),
				href: L.url('admin/services/leigod/devices'),
				linkText: _('Devices')
			});
		}

		if (checks.length === 0)
			return null;

		var items = checks.map(function(c) {
			return E('span', { 'style': 'display:inline-flex;align-items:center;gap:6px;' }, [
				icons.badge(false, c.label, true),
				E('a', { 'href': c.href, 'style': 'font-size:12px;' }, c.linkText)
			]);
		});

		return E('div', { 'class': 'lg-banner', 'style': 'margin-bottom:14px;' }, [
			E('strong', { 'style': 'font-size:13px;' }, _('Prerequisites Missing:'))
		].concat(items));
	},

	_renderOverviewCard: function(st, acc, tunnel) {
		var self = this;
		var mode = normMode(st.control_mode);
		var isEmulate = (mode === 'emulate');
		var isOss = isOssCore(st);
		var accActive = this._isAccActive(st, acc, tunnel);

		var modeDrift = !isOss && st.running && st.mode !== st.running_mode;
		var tunEngine = st.tun_engine || 'mihomo';
		var dataPlaneText = isOss
			? ((st.mode === 'tun')
				? ('TUN (' + tunEngine + ' + leigod-oss-core)')
				: ('TPROXY (leigod-oss-core / nftables)'))
			: ((st.mode || 'tproxy').toUpperCase() + ' (' + (st.fw_backend || 'iptables') + ')');
		if (modeDrift)
			dataPlaneText += ' / ' + _('running') + ': ' + st.running_mode;

		var modeBanner = E('div', { 'class': 'lg-banner' }, [
			E('div', {}, [
				E('span', { 'style': 'opacity:0.75;' }, _('Control Mode:') + ' '),
				E('strong', {}, modeDisplayName(mode) + (isEmulate ? (' · ' + (isOss ? _('OSS Core') : _('Stock Core'))) : ''))
			]),
			E('div', {}, [
				E('span', { 'style': 'opacity:0.75;' }, _('Data Plane:') + ' '),
				E('strong', { 'style': modeDrift ? 'color:#fbbf24;' : '' }, dataPlaneText)
			])
		]);

		var buttons = [];
		var hasToken = !!(acc && (acc.logged_in || acc.nn_id));
		var isValidAcct = !!(acc && acc.logged_in && acc.valid !== false);
		var isPaused = (acc && acc.pause_status === 1);
		var gamePresets = (this._presets && this._presets.game_presets) || [];
		var devicePresets = (this._presets && this._presets.device_presets) || [];
		var curGP = this._findPreset(gamePresets, this._presets && this._presets.active_game_preset_id);
		var curDP = this._findPreset(devicePresets, this._presets && this._presets.active_device_preset_id);

		if (isEmulate) {
			if (accActive) {
				buttons.push(icons.btn('stop', _('Stop Acceleration'), 'cbi-button-reset', function() {
					self._runRpc(function() {
						return callStopAcc(null);
					}, _('Stopping Acceleration'), true);
				}));
			} else {
				buttons.push(icons.btn('play', _('Start Acceleration'), 'cbi-button-apply', function() {
					if (!hasToken || !isValidAcct) {
						ui.addNotification(null, E('p', {}, [
							_('No valid Emulate account.'), ' ',
							E('a', { 'href': L.url('admin/services/leigod/mode') }, _('Mode'))
						]), 'warning');
						return;
					}
					if (!curGP || !curGP.game_id) {
						ui.addNotification(null, E('p', {}, [
							_('No Game Preset selected.'), ' ',
							E('a', { 'href': L.url('admin/services/leigod/mode') }, _('Mode'))
						]), 'warning');
						return;
					}
					if (!curDP || !curDP.devices || curDP.devices.length === 0) {
						ui.addNotification(null, E('p', {}, [
							_('No devices in active Device Preset.'), ' ',
							E('a', { 'href': L.url('admin/services/leigod/devices') }, _('Devices'))
						]), 'warning');
						return;
					}
					self._runRpc(function() {
						return callStartAcc(curGP.id, curDP.id, 0, '', 0, '', 0, '', null);
					}, _('Starting Acceleration'), true);
				}));
			}

			// Timer button doubles as a state indicator: pause/resume may drift
			// from acceleration state, so always show it for valid accounts.
			if (isValidAcct) {
				buttons.push(isPaused
					? icons.btn('play', _('Resume Timer'), 'cbi-button-apply', function() {
						self._runRpc(callResumeTime, _('Resuming Timer'), true);
					})
					: icons.btn('pause', _('Pause Timer'), 'cbi-button-action', function() {
						self._runRpc(callPauseTime, _('Pausing Timer'), true);
					}));
			} else {
				buttons.push(icons.btn('shield', _('Authenticate'), 'cbi-button-neutral', function() {
					window.location.href = L.url('admin/services/leigod/mode');
				}));
			}
		} else {
			if (!st.running) {
				buttons.push(icons.btn('play', _('Start Service'), 'cbi-button-apply', function() {
					self._runRpc(callStart, _('Starting Service'), false);
				}));
			} else {
				buttons.push(icons.btn('stop', _('Stop Service'), 'cbi-button-reset', function() {
					self._runRpc(callStop, _('Stopping Service'), false);
				}));
			}
			buttons.push(icons.btn('refresh', _('Restart Service'), 'cbi-button-action', function() {
				self._runRpc(callRestart, _('Restarting Service'), false);
			}));
		}

		var daemonBadge = st.running
			? icons.badge(true, _('Running') + (st.uptime ? ' · ' + st.uptime : '') +
				(st.watchdog_running ? '' : ' (' + _('Daemon Off') + ')'))
			: icons.badge(false, _('Stopped'));

		var daemonNode;
		if (isEmulate) {
			var dBtns = [];
			if (!st.running) {
				dBtns.push(icons.btn('play', _('Start'), 'cbi-button-apply', function() {
					self._runRpc(callStart, _('Starting Service'), true);
				}, true));
			} else {
				dBtns.push(icons.btn('refresh', _('Restart'), 'cbi-button-action', function() {
					self._runRpc(callRestart, _('Restarting Service'), true);
				}, true));
				dBtns.push(icons.btn('stop', _('Stop'), 'cbi-button-reset', function() {
					self._runRpc(callStop, _('Stopping Service'), true);
				}, true));
			}
			daemonNode = E('div', { 'class': 'lg-ctrl-line' }, [daemonBadge].concat(dBtns));
		} else {
			daemonNode = daemonBadge;
		}

		var coreStateNode;
		if (isOss) {
			var ossOk = !!(st.oss_running || st.watchdog_running);
			var ossState = st.oss_running
				? (_('Accelerating') + (st.mode === 'tun' ? (' (' + tunEngine + ')') : ' (leigod-oss-core)'))
				: (st.watchdog_running ? _('Idle · Daemon On') : _('Stopped'));
			var ossText = ossState + (st.oss_installed
				? (' · ' + (st.oss_version || 'leigod-oss-core'))
				: (' · ' + _('leigod-oss-core not installed')));
			coreStateNode = icons.badge(ossOk, ossText, !ossOk && st.oss_installed);
		} else if (st.installed) {
			coreStateNode = daemonNode;
		} else {
			coreStateNode = icons.badge(false, _('Not installed'));
		}
		var rows = [
			icons.kvRow(_('Core Status'), coreStateNode)
		];

		if (isEmulate) {
			var accountNode;
			if (hasToken) {
				var prefix = (!isValidAcct) ? (_('[INVALID]') + ' ') : '';
				var dispName = prefix + (acc.nickname || acc.nn_id || '-');
				var acctParts = [
					E('strong', { 'style': !isValidAcct ? 'color:#f87171;' : '' }, dispName),
					E('span', { 'style': 'opacity:0.8;' }, _('Quota:') + ' ' + fmtQuota(acc.expired_time_stamp || acc.expired_time_second || acc.expired_time)),
					isValidAcct
						? (isPaused ? icons.badge(false, _('Timer Paused'), true) : icons.badge(true, _('Timer Running')))
						: icons.badge(false, _('Invalid'))
				];
				if (acc.nn_number) {
					acctParts.push(E('span', { 'style': 'opacity:0.75;' }, _('Leigod ID:') + ' ' + acc.nn_number));
				}
				if (acc.is_pay_user === 0) {
					acctParts.push(icons.badge(false, _('Free'), true));
				}
				if (acc.experience_time_stamp > 0) {
					acctParts.push(E('span', { 'style': 'opacity:0.8;' }, _('Experience:') + ' ' + fmtQuota(acc.experience_time_stamp)));
				}
				accountNode = E('div', { 'class': 'lg-ctrl-line' }, acctParts);
			} else {
				accountNode = icons.badge(false, _('Not signed in'), true);
			}

			rows.push(icons.kvRow(_('Account & Timer'), accountNode));
			rows.push(icons.kvRow(_('Game Preset'), this._renderGamePresetNode(accActive)));
			rows.push(icons.kvRow(_('Device Preset'), this._renderDevicePresetNode(accActive)));
		} else {
			var bindNode = st.companion_bound
				? icons.badge(true, _('Bound') + (st.companion_uid ? ' (ID: ' + st.companion_uid + ')' : ''))
				: icons.badge(false, _('Not bound'), true);

			var discoveryNode = st.web_running
				? icons.badge(true, 'TCP 5588 / UDP 6066')
				: icons.badge(false, _('Inactive'), true);

			var compAccNode;
			if (accActive || st.companion_target || (st.active_devices || 0) > 0) {
				var detail = (st.companion_target ? st.companion_target + ' · ' : '') +
					String(st.active_devices || 0) + ' ' + _('devices');
				compAccNode = icons.badge(true, detail);
			} else {
				compAccNode = E('span', { 'style': 'opacity:0.75;' }, _('Idle'));
			}

			rows.push(icons.kvRow(_('App Binding'), bindNode));
			rows.push(icons.kvRow(_('Discovery Port'), discoveryNode));
			rows.push(icons.kvRow(_('Target Scope'), compAccNode));
			rows.push(icons.kvRow(_('Device Preset'), this._renderDevicePresetNode(accActive)));
		}

		var guard = tunnel && tunnel.start_guard;
		var detailRows = [];
		if (guard && guard.enabled) {
			var guardRow = icons.kvRow(_('Startup Guard'), guard.started
				? icons.badge(true, _('Game traffic detected'))
				: (guard.armed
					? icons.badge(false, _('Waiting for game') + ': ' + guard.remaining + 's', true)
					: E('span', { 'style': 'opacity:0.75;' }, _('Idle'))));
			// Active guard states stay visible; the idle state is a detail.
			if (guard.started || guard.armed) rows.push(guardRow);
			else detailRows.push(guardRow);
		}
		detailRows.push(icons.kvRow(_('LAN IPv4'), E('code', {}, st.lan_ip || '-')));
		detailRows.push(icons.kvRow(_('Qualcomm NSS (ecm)'), st.nss_active
			? icons.badge(true, _('Active'))
			: E('span', { 'style': 'opacity:0.75;' }, _('Not loaded'))));
		var gt = acc && acc.game_time;
		if (gt && gt.length > 0) {
			gt.forEach(function(en) {
				if (!en || typeof en !== 'object') return;
				var secs = (en.speed_time !== undefined) ? en.speed_time
					: (en.time !== undefined) ? en.time
					: (en.duration !== undefined) ? en.duration
					: (en.game_time !== undefined) ? en.game_time
					: (en.seconds !== undefined) ? en.seconds : undefined;
				var lbl = en.game_title || en.title || ('#' + (en.game_id || en.id || '?'));
				detailRows.push(icons.kvRow(String(lbl),
					(secs !== undefined && secs !== null)
						? fmtQuota(secs)
						: E('code', {}, JSON.stringify(en).slice(0, 60))));
			});
		}
		rows.push(icons.kvRow(_('Proxy Coexistence'), this._renderProxyNode(st)));

		var checklistBanner = this._renderChecklistBanner(st, acc);
		var nodes = [];
		if (checklistBanner) nodes.push(checklistBanner);
		nodes.push(modeBanner);
		nodes.push(E('div', { 'class': 'lg-actions' }, buttons));
		nodes.push(icons.kvTable(rows));
		if (detailRows.length > 0) {
			var detailAttrs = {
				'class': 'lg-details',
				'click': function() { self._detailsOpen = !self._detailsOpen; }
			};
			if (this._detailsOpen) detailAttrs.open = 'open';
			nodes.push(E('details', detailAttrs, [
				E('summary', {}, _('Details')),
				icons.kvTable(detailRows)
			]));
		}
		return E('div', {}, nodes);
	},

	_renderTunnelCard: function(tunnel) {
		var self = this;
		var checkBtn = icons.btn('search', _('Verify Acceleration'), 'cbi-button-neutral', function() {
			ui.showModal(_('Verifying Acceleration'), [
				E('p', { 'class': 'spinning' }, _('Collecting tunnel evidence...'))
			]);
			callGameCheck().then(function(res) {
				ui.hideModal();
				self._showGameCheckResult(res || {});
			}).catch(function(err) {
				ui.hideModal();
				ui.addNotification(null, E('p', {}, String(err)), 'error');
			});
		}, true);

		if (!tunnel || !tunnel.active) {
			return icons.kvTable([
				icons.kvRow(_('Tunnel Status'), E('span', { 'style': 'opacity:0.75;' }, _('Inactive'))),
				icons.kvRow(_('Acceleration Check'), checkBtn)
			]);
		}

		var geoText = tunnel.node_geo || _('Resolving...');
		if (tunnel.node_delay_ms >= 0)
			geoText += ' (' + tunnel.node_delay_ms + ' ms)';

		var m = tunnel.idle_meter || {};
		var meterText = fmtBytes(m.bytes || 0) + ' ' + _('total') + ' · +' + fmtBytes(m.delta || 0) + '/' + (m.interval || 10) + 's';
		if (tunnel.idle_stop) {
			var rem = Math.max(0, ((m.timeout || 300) * 3) - (m.idle_secs || 0));
			meterText += ' · ' + _('Cutoff:') + ' ' + rem + 's';
			if (m.warn) {
				meterText += ' · ' + _('Stopping soon if idle continues');
			}
		}

		return icons.kvTable([
			icons.kvRow(_('Tunnel Status'), icons.badge(true, _('Active'))),
			icons.kvRow(_('Egress Node'), tunnel.node_geo
				? icons.badge(true, geoText)
				: E('span', { 'style': 'opacity:0.75;' }, geoText)),
			icons.kvRow(_('Traffic'), E('span', {}, meterText)),
			icons.kvRow(_('Acceleration Check'), checkBtn)
		]);
	},

	_showGameCheckResult: function(res) {
		var verdict = res.verdict || 'NO_TRAFFIC';
		var good = (verdict === 'ACC_ACTIVE' || verdict === 'ACC_IDLE');
		var labels = {
			ACC_ACTIVE: _('Accelerated: game traffic is flowing'),
			ACC_IDLE: _('Accelerated: connection established, no traffic yet'),
			BYPASS_ONLY: _('Not accelerated: traffic is bypassing Leigod'),
			NO_TRAFFIC: _('No traffic detected from accelerated devices'),
			STATE_STALE: _('State mismatch: acceleration marked active but core is not running'),
			INACTIVE: _('Acceleration is not active')
		};
		var rows = [
			icons.kvRow(_('Verdict'), icons.badge(good, labels[verdict] || verdict, !good)),
			icons.kvRow(_('Core'), icons.badge(!!res.core_running,
				(res.core_engine || '-') + ' · ' + (res.core_running ? _('running') : _('stopped')), !res.core_running)),
			icons.kvRow(_('State File'), icons.badge(!!res.pc_state_active,
				res.pc_state_active ? _('active') : _('inactive'), !res.pc_state_active)),
			icons.kvRow(_('Connections'), E('span', {},
				'ACC ' + (res.acc_conns || 0) + ' · BYPASS ' + (res.bypass_conns || 0) + ' · FALLBACK ' + (res.fallback_conns || 0))),
			icons.kvRow(_('Tunnel Bytes'), E('span', {},
				fmtBytes(res.total_bytes > 0 ? res.total_bytes : 0) +
				(res.live_delta_bytes >= 0 ? (' · +' + fmtBytes(res.live_delta_bytes) + '/2s') : ' · ' + _('no live counter'))))
		];

		var guard = res.start_guard || {};
		if (guard.enabled) {
			rows.push(icons.kvRow(_('Startup Guard'), guard.started
				? icons.badge(true, _('Game traffic detected'))
				: icons.badge(false, _('Waiting for game') + ': ' + (guard.remaining || 0) + 's', true)));
		}

		var targets = res.targets || [];
		var targetNode = targets.length
			? E('div', { 'class': 'lg-table-wrap' }, [
				E('table', { 'class': 'lg-table' }, [
					E('thead', {}, [
						E('tr', {}, [
							E('th', {}, _('Action')),
							E('th', {}, _('Domain')),
							E('th', {}, _('Destination')),
							E('th', {}, _('Bytes'))
						])
					]),
					E('tbody', {}, targets.map(function(t) {
						return E('tr', {}, [
							E('td', {}, t.action || '-'),
							E('td', {}, t.host || '-'),
							E('td', {}, E('code', {}, t.dest || '-')),
							E('td', {}, t.bytes ? fmtBytes(t.bytes) : '-')
						]);
					}))
				])
			])
			: E('span', { 'class': 'lg-help' }, _('No targets observed.'));

		ui.showModal(_('Acceleration Check'), [
			icons.kvTable(rows),
			E('div', { 'style': 'font-weight:600;margin:14px 0 6px;' }, _('Observed Targets')),
			targetNode,
			E('div', { 'style': 'display:flex;justify-content:flex-end;margin-top:14px;' }, [
				E('button', { 'class': 'cbi-button cbi-button-neutral', 'click': ui.hideModal }, _('Close'))
			])
		]);
	},

	_runRpc: function(fn, title, refreshAcc) {
		var self = this;
		ui.showModal(title, [
			E('p', { 'class': 'spinning' }, _('Executing...'))
		]);
		return fn().then(function(res) {
			ui.hideModal();
			if (res && res.code === 0) {
				ui.addNotification(null, E('p', {}, res.message || _('Operation completed')), 'info');
			} else {
				ui.addNotification(null, E('p', {}, (res && res.message) || _('Operation failed')), 'error');
			}
			return self._refresh(!!refreshAcc, true);
		}).catch(function(err) {
			ui.hideModal();
			ui.addNotification(null, E('p', {}, String(err)), 'error');
		});
	},

	_refresh: function(withAccount, forceDom) {
		var self = this;
		if (this._refreshing && !forceDom)
			return Promise.resolve();
		this._refreshing = true;

		var wantAcc = !!withAccount && isPcControlMode(this._lastSt && this._lastSt.control_mode);
		var wantPresets = !wantAcc && !isPcControlMode(this._lastSt && this._lastSt.control_mode);

		return Promise.all([
			callGetStatus().catch(function() { return self._lastSt || {}; }),
			callTunnelInfo().catch(function() { return self._lastTunnel || {}; }),
			wantAcc
				? callAccountStatus().catch(function() { return null; })
				: Promise.resolve(null),
			wantPresets
				? callGetPresets().catch(function() { return null; })
				: Promise.resolve(null)
		]).then(function(res) {
			self._lastSt = res[0] || {};
			self._lastTunnel = res[1] || {};
			var accRes = res[2];
			var presetRes = res[3];
			if (accRes && isPcControlMode(self._lastSt.control_mode)) {
				self._lastAcc = accRes;
				self._presets = {
					game_presets: accRes.game_presets || [],
					active_game_preset_id: accRes.active_game_preset_id || '',
					device_presets: accRes.device_presets || [],
					active_device_preset_id: accRes.active_device_preset_id || ''
				};
			} else if (presetRes) {
				self._presets = presetRes;
			}

			var activeEl = document.activeElement;
			var editingSelect = !forceDom && self._overviewContainer && activeEl &&
				activeEl.tagName === 'SELECT' && self._overviewContainer.contains(activeEl);

			if (self._overviewContainer && !editingSelect) {
				self._overviewContainer.innerHTML = '';
				self._overviewContainer.appendChild(self._renderOverviewCard(self._lastSt, self._lastAcc, self._lastTunnel));
			}
			if (self._tunnelContainer) {
				self._tunnelContainer.innerHTML = '';
				self._tunnelContainer.appendChild(self._renderTunnelCard(self._lastTunnel));
			}
			self._refreshing = false;
		}, function() {
			self._refreshing = false;
		});
	},

	render: function(data) {
		var self = this;
		this._lastSt = (data && data[0]) || {};
		this._lastTunnel = (data && data[1]) || {};
		var third = (data && data[2]) || {};
		if (isPcControlMode(this._lastSt.control_mode)) {
			this._lastAcc = third;
			this._presets = {
				game_presets: third.game_presets || [],
				active_game_preset_id: third.active_game_preset_id || '',
				device_presets: third.device_presets || [],
				active_device_preset_id: third.active_device_preset_id || ''
			};
		} else {
			this._lastAcc = {};
			this._presets = third;
		}
		this._pollTick = 0;

		this._overviewContainer = E('div', {}, [this._renderOverviewCard(this._lastSt, this._lastAcc, this._lastTunnel)]);
		this._tunnelContainer = E('div', {}, [this._renderTunnelCard(this._lastTunnel)]);

		poll.add(function() {
			self._pollTick++;
			return self._refresh(self._pollTick % 2 === 0, false);
		}, 10);

		return icons.page('shield', _('Leigod Accelerator'), null, [
			icons.card(_('Runtime & Control'), null, [this._overviewContainer]),
			icons.card(_('Tunnel Egress'), null, [this._tunnelContainer])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
