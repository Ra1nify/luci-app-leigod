'use strict';
'require view';
'require rpc';
'require ui';
'require leigod.icons as icons';

var callGetDeps = rpc.declare({
	object: 'luci.leigod',
	method: 'get_deps',
	expect: {}
});

var callInstallDep = rpc.declare({
	object: 'luci.leigod',
	method: 'install_dep',
	params: ['pkg'],
	expect: {}
});

return view.extend({
	load: function() {
		return callGetDeps();
	},

	_renderGroup: function(title, descr, items, pkgMgr) {
		var self = this;
		var rows = [
			E('tr', { 'class': 'tr table-titles' }, [
				E('th', { 'class': 'th' }, _('Component')),
				E('th', { 'class': 'th' }, _('Package')),
				E('th', { 'class': 'th' }, _('Status')),
				E('th', { 'class': 'th' }, _('Purpose')),
				E('th', { 'class': 'th' }, _('Action'))
			])
		];

		for (var i = 0; i < items.length; i++) {
			(function(item) {
				var actionCell;
				if (item.ok) {
					actionCell = E('span', { 'style': 'opacity:0.65;' }, _('Ready'));
				} else if (item.installable && (pkgMgr === 'apk' || pkgMgr === 'opkg')) {
					var installCmd = (pkgMgr === 'apk' ? 'apk add ' : 'opkg install ') + item.pkg;
					actionCell = E('button', {
						'class': 'cbi-button cbi-button-action',
						'style': 'display:inline-flex;align-items:center;gap:5px;',
						'click': function() {
							ui.showModal(_('Installing Package'), [
								E('p', { 'class': 'spinning' }, installCmd)
							]);
							callInstallDep(item.pkg).then(function(res) {
								ui.hideModal();
								ui.addNotification(null, E('pre', { 'style': 'white-space:pre-wrap;margin:0;' },
									(res && res.message) || _('Done')), (res && res.code === 0) ? 'info' : 'error');
								window.location.reload();
							}).catch(function(err) {
								ui.hideModal();
								ui.addNotification(null, E('p', {}, String(err)), 'error');
							});
						}
					}, [
						icons.render('download', 13),
						E('span', {}, _('Install'))
					]);
				} else {
					actionCell = E('span', { 'style': 'font-size:12px;opacity:0.75;' }, _('Firmware build-time'));
				}

				rows.push(E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td', 'style': 'font-weight:600;' }, item.id),
					E('td', { 'class': 'td' }, E('code', {}, item.pkg)),
					E('td', { 'class': 'td' }, item.ok
						? icons.badge(true, _('Available'))
						: icons.badge(false, _('Missing'), item.layer === 'coexist')),
					E('td', { 'class': 'td' }, item.note),
					E('td', { 'class': 'td' }, actionCell)
				]));
			})(items[i]);
		}

		return E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, title),
			descr ? E('div', { 'class': 'cbi-section-descr' }, descr) : '',
			E('table', { 'class': 'table' }, rows)
		]);
	},

	render: function(deps) {
		var items = (deps && deps.items) || [];
		var userspace = items.filter(function(x) { return x.layer === 'userspace'; });
		var kernel = items.filter(function(x) { return x.layer === 'kernel'; });
		var coexist = items.filter(function(x) { return x.layer === 'coexist'; });
		var ready = (deps && deps.mode_ready) || {};
		var nikki = (deps && deps.nikki) || {};

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', { 'style': 'display:flex;align-items:center;gap:8px;' }, [
				icons.render('cpu', 20),
				E('span', {}, _('Dependencies & Kernel Drivers'))
			]),
			E('div', { 'class': 'cbi-map-descr' },
				_('Capabilities are verified directly against kernel sysfs/modprobe and runtime binaries. Kernel modules (kmod-*) are tied to firmware vermagic and should be included at firmware build time.')),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Mode Readiness Summary')),
				E('div', { 'style': 'display:flex;flex-wrap:wrap;gap:10px;margin:8px 0;' }, [
					icons.badge(!!ready.tproxy_iptables, _('TPROXY (iptables-nft)')),
					icons.badge(!!ready.tproxy_nftables, _('TPROXY (Native nftables)')),
					icons.badge(!!ready.tun, _('TUN Mode')),
					icons.badge(!!(deps && deps.fw_ports_ok), _('LAN Ports 5588/6066')),
					nikki.present
						? icons.badge(!!nikki.coexist_ok, _('Nikki Bypass') + ' (' + nikki.needed_mark + ')', !nikki.coexist_ok)
						: E('span', { 'style': 'opacity:0.7;font-size:12px;align-self:center;' }, _('Nikki not installed'))
				])
			]),

			this._renderGroup(
				_('Layer 1: User-space Runtime Tools'),
				_('Pure user-space packages. Can be installed at runtime via apk or opkg when a compatible repository is configured.'),
				userspace, deps && deps.pkg_mgr),

			this._renderGroup(
				_('Layer 2: Kernel Drivers (Firmware Build-Time)'),
				_('Kernel modules depend on exact kernel vermagic. Include these in OpenWrt/LibWrt firmware build config; iptables-legacy is never used.'),
				kernel, deps && deps.pkg_mgr),

			this._renderGroup(
				_('Layer 3: Discovery & Coexistence'),
				_('Required for mobile App SSDP discovery and transparent proxy coexistence.'),
				coexist, deps && deps.pkg_mgr)
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
