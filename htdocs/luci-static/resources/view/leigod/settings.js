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

var callGetDeps = rpc.declare({
	object: 'luci.leigod',
	method: 'get_deps',
	expect: {}
});

var callSetConfig = rpc.declare({
	object: 'luci.leigod',
	method: 'set_config',
	params: ['enabled', 'mode', 'fw_backend', 'nss_flush', 'log_level'],
	expect: {}
});

return view.extend({
	load: function() {
		return Promise.all([callGetConfig(), callGetDeps()]);
	},

	render: function(data) {
		var cfg = data[0] || {};
		var deps = data[1] || {};
		var ready = deps.mode_ready || {};
		var missing = deps.mode_missing || {};

		var enabledEl = E('input', { 'type': 'checkbox', 'checked': cfg.enabled !== false });
		var nssEl = E('input', { 'type': 'checkbox', 'checked': cfg.nss_flush !== false });

		var modeEl = E('select', { 'class': 'cbi-input-select' }, [
			E('option', { 'value': 'tproxy', 'selected': (cfg.mode || 'tproxy') === 'tproxy' },
				_('TPROXY (Recommended for OpenWrt 25.12 / fw4 / NSS)')),
			E('option', { 'value': 'tun', 'selected': cfg.mode === 'tun' },
				_('TUN (Experimental; forces iptables-nft backend)'))
		]);

		var backendEl = E('select', { 'class': 'cbi-input-select' }, [
			E('option', { 'value': 'iptables', 'selected': (cfg.fw_backend || 'iptables') === 'iptables' },
				_('iptables-nft (Recommended; supports conntrack flush)')),
			E('option', { 'value': 'nftables', 'selected': cfg.fw_backend === 'nftables' },
				_('Native nftables (NftableMgr; TPROXY only)'))
		]);

		var logLevelEl = E('select', { 'class': 'cbi-input-select' }, [
			E('option', { 'value': 'info', 'selected': (cfg.log_level || 'info') === 'info' }, 'info'),
			E('option', { 'value': 'debug', 'selected': cfg.log_level === 'debug' }, 'debug'),
			E('option', { 'value': 'warn', 'selected': cfg.log_level === 'warn' }, 'warn'),
			E('option', { 'value': 'err', 'selected': cfg.log_level === 'err' }, 'err')
		]);

		var gateBox = E('div', { 'style': 'margin-top:8px;' });

		function updateGate() {
			var m = modeEl.value;
			if (m === 'tun') {
				backendEl.value = 'iptables';
				backendEl.disabled = true;
			} else {
				backendEl.disabled = false;
			}
			var b = backendEl.value;
			var key = (m === 'tun') ? 'tun' : (b === 'nftables' ? 'tproxy_nftables' : 'tproxy_iptables');
			var ok = !!ready[key];
			var miss = missing[key] || '';

			gateBox.innerHTML = '';
			if (ok) {
				gateBox.appendChild(icons.badge(true, _('Target mode capabilities satisfied')));
			} else {
				gateBox.appendChild(icons.badge(false, _('Missing capabilities') + ': ' + miss));
			}
		}

		modeEl.addEventListener('change', updateGate);
		backendEl.addEventListener('change', updateGate);
		updateGate();

		function fieldRow(label, desc, control) {
			return E('div', { 'class': 'cbi-value' }, [
				E('label', { 'class': 'cbi-value-title' }, label),
				E('div', { 'class': 'cbi-value-field' }, [
					control,
					desc ? E('div', { 'class': 'cbi-value-description' }, desc) : ''
				])
			]);
		}

		var saveBtn = E('button', {
			'class': 'cbi-button cbi-button-apply',
			'style': 'display:inline-flex;align-items:center;gap:6px;',
			'click': function() {
				var m = modeEl.value;
				var b = (m === 'tun') ? 'iptables' : backendEl.value;
				ui.showModal(_('Applying Settings'), [
					E('p', { 'class': 'spinning' }, _('Synchronizing UCI, acc_firewall.ini, and acc_core_conf.json...'))
				]);
				callSetConfig(!!enabledEl.checked, m, b, !!nssEl.checked, logLevelEl.value).then(function(res) {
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
			}
		}, [
			icons.render('check', 14),
			E('span', {}, _('Save & Apply'))
		]);

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', { 'style': 'display:flex;align-items:center;gap:8px;' }, [
				icons.render('sliders', 20),
				E('span', {}, _('Accelerator Settings'))
			]),
			E('div', { 'class': 'cbi-map-descr' },
				_('Changes are atomically synchronized across /etc/config/leigod, /etc/config/accelerator, /etc/config/acc_firewall.ini, and /tmp/acc/acc_core_conf.json.')),
			E('div', { 'class': 'cbi-section' }, [
				fieldRow(_('Enable on Boot'),
					_('Start luci-app-leigod watchdog automatically at system boot.'),
					enabledEl),
				fieldRow(_('Acceleration Mode'),
					_('TPROXY uses fwmark 0x99 and real LAN IP. TUN uses per-device interfaces (tun_PC, etc.) and requires ip-full.'),
					E('div', {}, [modeEl, gateBox])),
				fieldRow(_('TPROXY Firewall Backend'),
					_('Both options run on fw4/nftables without iptables-legacy. TUN always uses iptables-nft.'),
					backendEl),
				fieldRow(_('NSS Conntrack Flush'),
					_('Flush existing conntrack entries for newly accelerated clients so qca-nss-ecm offloaded flows enter acceleration immediately.'),
					nssEl),
				fieldRow(_('Log Level'), null, logLevelEl),
				E('div', { 'class': 'cbi-page-actions', 'style': 'margin-top:16px;' }, [saveBtn])
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
