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

var callCleanResidual = rpc.declare({
	object: 'luci.leigod',
	method: 'clean_residual',
	expect: {}
});

var callInstallCore = rpc.declare({
	object: 'luci.leigod',
	method: 'install_core',
	params: ['offline_path', 'skip_verify'],
	expect: {}
});

var callUninstallCore = rpc.declare({
	object: 'luci.leigod',
	method: 'uninstall_core',
	expect: {}
});

function actionBtn(iconName, label, cls, handler) {
	return E('button', {
		'class': 'cbi-button ' + cls,
		'style': 'display:inline-flex;align-items:center;gap:6px;',
		'click': handler
	}, [
		icons.render(iconName, 14),
		E('span', {}, label)
	]);
}

function row(label, valueNode) {
	return E('tr', { 'class': 'tr' }, [
		E('td', { 'class': 'td', 'style': 'width:34%;font-weight:600;' }, label),
		E('td', { 'class': 'td' }, valueNode)
	]);
}

return view.extend({
	load: function() {
		return callGetStatus();
	},

	_renderStatusTable: function(st) {
		var nikki = st.nikki || {};
		var modeDrift = st.running && st.mode !== st.running_mode;
		var modeText = (st.mode || 'tproxy').toUpperCase() + ' (' + (st.fw_backend || 'iptables') + ')';
		if (modeDrift)
			modeText += ' / ' + _('running') + ': ' + st.running_mode;

		var nikkiNode;
		if (!nikki.present) {
			nikkiNode = E('span', { 'style': 'opacity:0.75;' }, _('Not detected'));
		} else if (nikki.coexist_ok) {
			nikkiNode = icons.badge(true, _('Bypass configured') + ' (' + nikki.needed_mark + ')');
		} else {
			nikkiNode = icons.badge(false, _('Add') + ' ' + nikki.needed_mark + ' ' + _('to Nikki bypass_fwmark'), true);
		}

		return E('table', { 'class': 'table' }, [
			row(_('Core Binary'), st.installed
				? icons.badge(true, _('Installed') + ' (v' + (st.version || 'unknown') + ')')
				: icons.badge(false, _('Not installed'))),
			row(_('Daemon Status'), st.running
				? icons.badge(true, _('Running') + (st.uptime ? ' - ' + st.uptime : ''))
				: icons.badge(false, _('Stopped'))),
			row(_('Watchdog Supervisor'), st.watchdog_running
				? icons.badge(true, _('Active'))
				: icons.badge(false, _('Stopped'), true)),
			row(_('Web Control Process (TCP 5588)'), st.web_running
				? icons.badge(true, _('Listening'))
				: icons.badge(false, _('Inactive'), true)),
			row(_('Acceleration Mode'), modeDrift
				? icons.badge(false, modeText, true)
				: E('span', {}, modeText)),
			row(_('LAN IPv4 / Active Devices'), E('span', {}, (st.lan_ip || '-') + '  |  ' +
				String(st.active_devices || 0) + ' ' + _('devices') + ' / ' +
				String(st.worker_count || 0) + ' ' + _('workers'))),
			row(_('Qualcomm NSS (ecm)'), st.nss_active
				? icons.badge(true, _('Loaded (conntrack flush active)'))
				: E('span', { 'style': 'opacity:0.75;' }, _('Not loaded'))),
			row(_('Nikki / Mihomo Coexistence'), nikkiNode)
		]);
	},

	_runRpc: function(fn, title) {
		var self = this;
		ui.showModal(title, [
			E('p', { 'class': 'spinning' }, _('Executing operation...'))
		]);
		return fn().then(function(res) {
			ui.hideModal();
			if (res && res.code === 0) {
				ui.addNotification(null, E('p', {}, res.message || _('Operation completed')), 'info');
			} else {
				ui.addNotification(null, E('p', {}, (res && res.message) || _('Operation failed')), 'error');
			}
			return self._refresh();
		}).catch(function(err) {
			ui.hideModal();
			ui.addNotification(null, E('p', {}, String(err)), 'error');
		});
	},

	_refresh: function() {
		var self = this;
		return callGetStatus().then(function(st) {
			if (self._tableContainer) {
				self._tableContainer.innerHTML = '';
				self._tableContainer.appendChild(self._renderStatusTable(st));
			}
		});
	},

	render: function(st) {
		var self = this;
		this._tableContainer = E('div', {}, [this._renderStatusTable(st || {})]);

		var offlineInput = E('input', {
			'type': 'text',
			'class': 'cbi-input-text',
			'placeholder': '/etc/leigod/cache/acc-bundle-arm64.tar.gz (' + _('optional') + ')',
			'style': 'min-width:320px;'
		});

		var skipVerifyCheck = E('input', { 'type': 'checkbox' });

		poll.add(function() {
			return self._refresh();
		}, 5);

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', { 'style': 'display:flex;align-items:center;gap:8px;' }, [
				icons.render('shield', 20),
				E('span', {}, _('Leigod Accelerator'))
			]),
			E('div', { 'class': 'cbi-map-descr' },
				_('OpenWrt 25.12 (APK / fw4) manager for the Leigod router acceleration engine.')),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Runtime Status')),
				this._tableContainer,
				E('div', { 'style': 'display:flex;flex-wrap:wrap;gap:8px;margin-top:12px;' }, [
					actionBtn('play', _('Start'), 'cbi-button-apply', function() {
						self._runRpc(callStart, _('Starting Service'));
					}),
					actionBtn('stop', _('Stop'), 'cbi-button-reset', function() {
						self._runRpc(callStop, _('Stopping Service'));
					}),
					actionBtn('refresh', _('Restart'), 'cbi-button-action', function() {
						self._runRpc(callRestart, _('Restarting Service'));
					}),
					actionBtn('broom', _('Clean Residual Rules'), 'cbi-button-neutral', function() {
						self._runRpc(callCleanResidual, _('Cleaning Residual State'));
					})
				])
			]),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Core Binary Management')),
				E('div', { 'class': 'cbi-section-descr' },
					_('Downloads only the proprietary acc-gw binary and ipdatacloud_country.xdb from official CDN with SHA-256 verification, or installs from a local offline bundle.')),
				E('div', { 'style': 'display:flex;flex-wrap:wrap;align-items:center;gap:10px;margin:10px 0;' }, [
					E('label', {}, _('Offline bundle path:')),
					offlineInput,
					E('label', { 'style': 'display:inline-flex;align-items:center;gap:4px;' }, [
						skipVerifyCheck,
						E('span', {}, _('Skip SHA-256 verification'))
					])
				]),
				E('div', { 'style': 'display:flex;flex-wrap:wrap;gap:8px;margin-top:8px;' }, [
					actionBtn('download', _('Install / Reinstall Core'), 'cbi-button-apply', function() {
						var p = (offlineInput.value || '').trim();
						var sv = !!skipVerifyCheck.checked;
						self._runRpc(function() {
							return callInstallCore(p, sv);
						}, _('Installing Core Binary'));
					}),
					actionBtn('trash', _('Uninstall Core'), 'cbi-button-negative', function() {
						if (!window.confirm(_('Remove the Leigod core binary and runtime files? UCI settings will be preserved.')))
							return;
						self._runRpc(callUninstallCore, _('Uninstalling Core Binary'));
					})
				])
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
