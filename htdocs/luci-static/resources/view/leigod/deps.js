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

var callGetStatus = rpc.declare({
	object: 'luci.leigod',
	method: 'get_status',
	expect: {}
});

var callInstallDep = rpc.declare({
	object: 'luci.leigod',
	method: 'install_dep',
	params: ['pkg'],
	expect: {}
});

function shortBinVersion(name, raw) {
	var s = String(raw || '').trim();
	if (!s) return '';
	var m;
	if (name === 'leigod-oss-core') {
		m = s.match(/(v?\d+\.\d+\.\d+[^\s]*)/);
		return m ? m[1] : s.split(/\s+/)[0];
	}
	if (name === 'mihomo') {
		m = s.match(/\b(alpha-[0-9a-f]+|v?\d+\.\d+\.\d+[^\s]*)/i);
		return m ? m[1] : s.split(/\s+/)[0];
	}
	if (name === 'sing-box') {
		m = s.match(/\b(v?\d+\.\d+\.\d+[^\s]*)/);
		return m ? m[1] : s.split(/\s+/)[0];
	}
	if (name === 'clash-rs') {
		m = s.match(/\b(v?\d+\.\d+\.\d+[^\s]*)/);
		return m ? m[1] : s.split(/\s+/)[0];
	}
	return s.split(/\s+/)[0];
}

// Backend notes are English; map by component id so they go through _().
function depNote(item) {
	switch (item && item.id) {
		case 'curl': return _('CDN download and API checks');
		case 'libpcap1': return _('Required shared library for acc-gw');
		case 'conntrack': return _('NSS/conntrack flow flush on acceleration start');
		case 'ip-full': return _('Full iproute2 (ip tuntap / policy routing)');
		case 'iptables-nft': return _('nf_tables translation layer (no iptables-legacy)');
		case 'iptables-mod-tproxy': return _('User-space TPROXY target for iptables-nft');
		case 'ipset': return _('Address sets for iptables-nft TPROXY and TUN');
		case 'nftables': return _('Native nftables CLI for fw4 / NftableMgr');
		case 'kmod-nft-tproxy': return _('Kernel nft_tproxy module (firmware build-time)');
		case 'kmod-ipt-tproxy': return _('Kernel xt_TPROXY module for iptables-nft (firmware build-time)');
		case 'kmod-nft-socket': return _('Kernel nft_socket module for native NftableMgr (firmware build-time)');
		case 'kmod-nft-compat': return _('Kernel nft_compat bridge for iptables-nft (firmware build-time)');
		case 'kmod-ipt-ipset': return _('Kernel ip_set modules (firmware build-time)');
		case 'kmod-tun': return _('Kernel TUN device /dev/net/tun (firmware build-time)');
		case 'upnp': return _('SSDP discovery required for mobile App binding');
		default: return (item && item.note) || '';
	}
}

function copyText(text) {
	if (navigator.clipboard && navigator.clipboard.writeText) {
		return navigator.clipboard.writeText(text).then(function() { return true; }, function() { return false; });
	}
	try {
		var ta = document.createElement('textarea');
		ta.value = text;
		ta.style.cssText = 'position:fixed;left:-9999px;top:-9999px;';
		document.body.appendChild(ta);
		ta.select();
		var ok = document.execCommand('copy');
		document.body.removeChild(ta);
		return Promise.resolve(!!ok);
	} catch (e) {
		return Promise.resolve(false);
	}
}

return view.extend({
	load: function() {
		return Promise.all([
			callGetDeps().catch(function() { return {}; }),
			callGetStatus().catch(function() { return {}; })
		]);
	},

	_renderModeReadinessCard: function(deps) {
		var ready = (deps && deps.mode_ready) || {};
		var missing = (deps && deps.mode_missing) || {};
		var proxy = (deps && deps.proxy) || {};

		var rows = [
			E('tr', {}, [
				E('td', { 'style': 'font-weight:600;' }, 'TPROXY'),
				E('td', {}, 'iptables-nft'),
				E('td', {}, ready.tproxy_iptables ? icons.badge(true, _('Ready')) : icons.badge(false, _('Missing'))),
				E('td', {}, ready.tproxy_iptables ? _('Satisfied') : (missing.tproxy_iptables || '-'))
			]),
			E('tr', {}, [
				E('td', { 'style': 'font-weight:600;' }, 'TPROXY'),
				E('td', {}, _('Native nftables')),
				E('td', {}, ready.tproxy_nftables ? icons.badge(true, _('Ready')) : icons.badge(false, _('Missing'))),
				E('td', {}, ready.tproxy_nftables ? _('Satisfied') : (missing.tproxy_nftables || '-'))
			]),
			E('tr', {}, [
				E('td', { 'style': 'font-weight:600;' }, 'TUN'),
				E('td', {}, 'iptables-nft'),
				E('td', {}, ready.tun ? icons.badge(true, _('Ready')) : icons.badge(false, _('Missing'))),
				E('td', {}, ready.tun ? _('Satisfied') : (missing.tun || '-'))
			]),
			E('tr', {}, [
				E('td', { 'style': 'font-weight:600;' }, _('LAN Discovery Ports')),
				E('td', {}, 'fw4 (5588/6066)'),
				E('td', {}, (deps && deps.fw_ports_ok) ? icons.badge(true, _('Ready')) : icons.badge(false, _('Missing'), true)),
				E('td', {}, _('App discovery and control'))
			])
		];

		var proxyNote = _('Not detected');
		var proxyBadge = icons.badge(true, _('Clean'));
		if (proxy.present) {
			var engs = (proxy.engines || []).join(', ');
			if (proxy.nikki_present && !proxy.nikki_ok) {
				proxyBadge = icons.badge(false, _('Action Needed'), true);
				proxyNote = _('Nikki missing bypass_fwmark:') + ' ' + (proxy.needed_mark || '0x99');
			} else if (proxy.nikki_present && proxy.nikki_ok && (proxy.engines || []).length === 1) {
				proxyBadge = icons.badge(true, _('Ready'));
				proxyNote = 'Nikki (' + (proxy.needed_mark || '0x99') + ')';
			} else {
				proxyBadge = icons.badge(true, _('Detected'), true);
				proxyNote = engs + ' · ' + _('ACL bypass');
			}
		}

		rows.push(E('tr', {}, [
			E('td', { 'style': 'font-weight:600;' }, _('Proxy Coexistence')),
			E('td', {}, 'Mihomo / sing-box / Xray / dae'),
			E('td', {}, proxyBadge),
			E('td', {}, proxyNote)
		]));

		return icons.card(_('Capability Matrix'), null, [
			E('div', { 'class': 'lg-table-wrap' }, [
				E('table', { 'class': 'lg-table' }, [
					E('thead', {}, [
						E('tr', {}, [
							E('th', {}, _('Mode')),
							E('th', {}, _('Firewall Backend')),
							E('th', { 'style': 'width:140px;' }, _('Status')),
							E('th', {}, _('Details'))
						])
					]),
					E('tbody', {}, rows)
				])
			])
		]);
	},

	_renderGroupCard: function(title, descr, items, pkgMgr, extraRows, groupKey, forceExpand) {
		var self = this;
		var allOk = items.every(function(i) { return !!i.ok; });
		var collapsible = !!groupKey && allOk && !forceExpand;
		if (collapsible && !(this._expandedGroups && this._expandedGroups[groupKey])) {
			return icons.card(title, null, [
				E('div', { 'class': 'lg-ctrl-line' }, [
					icons.badge(true, _('All ready')),
					icons.btn('info', _('Expand'), 'cbi-button-neutral', function() {
						self._expandedGroups = self._expandedGroups || {};
						self._expandedGroups[groupKey] = true;
						self._renderLayers();
					}, true)
				])
			]);
		}

		var rows = items.map(function(item) {
			var actionCell;
			if (item.ok) {
				actionCell = E('span', { 'style': 'opacity:0.65;' }, '-');
			} else if (item.installable && (pkgMgr === 'apk' || pkgMgr === 'opkg')) {
				var installCmd = (pkgMgr === 'apk' ? 'apk add ' : 'opkg install ') + item.pkg;
				actionCell = icons.btn('download', _('Install'), 'cbi-button-action', function() {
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
				}, true);
			} else {
				actionCell = E('span', { 'style': 'font-size:12px;opacity:0.75;' }, _('Firmware build-time'));
			}

			var compCell = [E('span', { 'style': 'font-weight:600;' }, item.id)];
			if (item.pkg && item.pkg !== item.id) {
				compCell.push(E('div', { 'class': 'lg-help' }, E('code', {}, item.pkg)));
			}
			return E('tr', {}, [
				E('td', {}, compCell),
				E('td', {}, item.ok
					? icons.badge(true, _('Available'))
					: icons.badge(false, _('Missing'), item.layer === 'coexist')),
				E('td', {}, depNote(item)),
				E('td', {}, actionCell)
			]);
		});

		if (extraRows && extraRows.length > 0) {
			extraRows.forEach(function(r) { rows.push(r); });
		}

		var headExtra = null;
		if (groupKey && collapsible) {
			headExtra = icons.btn('info', _('Collapse'), 'cbi-button-neutral', function() {
				self._expandedGroups = self._expandedGroups || {};
				self._expandedGroups[groupKey] = false;
				self._renderLayers();
			}, true);
		}

		return icons.card(title, descr, [
			E('div', { 'class': 'lg-table-wrap' }, [
				E('table', { 'class': 'lg-table' }, [
					E('thead', {}, [
						E('tr', {}, [
							E('th', {}, _('Component')),
							E('th', { 'style': 'width:130px;' }, _('Status')),
							E('th', {}, _('Purpose')),
							E('th', { 'style': 'width:140px;' }, _('Action'))
						])
					]),
					E('tbody', {}, rows)
				])
			])
		], headExtra);
	},

	_renderLayers: function() {
		var deps = this._depsData || {};
		var items = deps.items || [];
		var kernel = items.filter(function(x) { return x.layer === 'kernel'; });
		var coexist = items.filter(function(x) { return x.layer === 'coexist'; });
		if (this._layer2Wrap) {
			this._layer2Wrap.innerHTML = '';
			this._layer2Wrap.appendChild(this._renderGroupCard(_('Layer 2 · Kernel Modules'), null, kernel, deps.pkg_mgr, null, 'kernel'));
		}
		if (this._layer3Wrap) {
			this._layer3Wrap.innerHTML = '';
			var proxy = deps.proxy || {};
			var coexistAction = !!(proxy.present && proxy.nikki_present && !proxy.nikki_ok);
			this._layer3Wrap.appendChild(this._renderGroupCard(_('Layer 3 · Discovery & Proxy'), null, coexist, deps.pkg_mgr, this._renderCoexistExtras(deps), 'coexist', coexistAction));
		}
	},

	_renderCoexistExtras: function(deps) {
		var proxy = (deps && deps.proxy) || {};
		var engines = proxy.engines || [];
		if (engines.length === 0) {
			return [E('tr', {}, [
				E('td', { 'style': 'font-weight:600;' }, 'proxy-coexist'),
				E('td', {}, E('span', { 'style': 'opacity:0.7;' }, _('Not detected'))),
				E('td', {}, _('None detected.')),
				E('td', {}, E('span', { 'style': 'opacity:0.65;' }, '-'))
			])];
		}

		return engines.map(function(eng) {
			var statusCell, noteCell;
			if (eng === 'nikki') {
				var mark = proxy.needed_mark || '0x99';
				statusCell = proxy.nikki_ok
					? icons.badge(true, _('Bypass configured'))
					: icons.badge(false, _('Missing mark:') + ' ' + mark, true);
				noteCell = 'bypass_fwmark: ' + mark;
			} else if (eng === 'dae' || eng === 'daed') {
				statusCell = icons.badge(true, _('eBPF Detected'), true);
				noteCell = _('Set game devices to direct in dae config.');
			} else {
				statusCell = icons.badge(true, _('Detected'), true);
				noteCell = _('Bypass game devices in proxy ACL.');
			}
			return E('tr', {}, [
				E('td', {}, [
					E('span', { 'style': 'font-weight:600;' }, eng),
					E('div', { 'class': 'lg-help' }, E('code', {}, '/etc/config/' + eng))
				]),
				E('td', {}, statusCell),
				E('td', {}, noteCell),
				E('td', {}, E('span', { 'style': 'font-size:12px;opacity:0.75;' }, _('ACL / Policy')))
			]);
		});
	},

	_buildQuickDeployModalBody: function(pkgMgr) {
		var isApk = (pkgMgr === 'apk' || !pkgMgr || pkgMgr === 'none');
		var cmdInstallPrefix = isApk ? 'apk add ' : 'opkg install ';
		var cmdLocalPkg = isApk ? 'apk add /tmp/leigod-oss-core_*.apk' : 'opkg install /tmp/leigod-oss-core_*.ipk';

		var cmds = [
			{
				label: 'leigod-oss-core',
				note: _('OSS Core (via repo or local /tmp package)'),
				cmd: isApk
					? 'apk add leigod-oss-core || ' + cmdLocalPkg
					: 'opkg install leigod-oss-core || ' + cmdLocalPkg
			},
			{
				label: 'mihomo / sing-box / clash-rs',
				note: _('Optional TUN frontend for OSS + TUN mode'),
				cmd: cmdInstallPrefix + 'mihomo'
			},
			{
				label: 'China IP GeoIP',
				note: _('Fetch and compile /etc/leigod/cn_ip.nft (or import /tmp/china_ip.txt)'),
				cmd: '/usr/lib/leigod/oss.sh geoip_fetch'
			},
			{
				label: '@Deprecated leigod-acc-bundle',
				note: _('Install / uninstall closed-source acc-gw to /usr/sbin/leigod'),
				cmd: '/usr/lib/leigod/core-installer.sh install'
			}
		];

		function makeCmdRow(item) {
			var codeEl = E('code', { 'style': 'flex:1;word-break:break-all;padding:6px 8px;' }, item.cmd);
			var copyBtn = icons.btn('copy', _('Copy'), 'cbi-button-action', function() {
				copyText(item.cmd).then(function(ok) {
					ui.addNotification(null, E('p', {},
						ok ? (_('Copied:') + ' ' + item.cmd) : _('Clipboard denied; copy manually.')), ok ? 'info' : 'warning');
				});
			}, true);
			return E('tr', {}, [
				E('td', { 'style': 'font-weight:600;white-space:nowrap;' }, [
					E('div', {}, item.label),
					E('div', { 'class': 'lg-help', 'style': 'font-weight:400;margin-top:2px;' }, item.note)
				]),
				E('td', {}, E('div', { 'style': 'display:flex;align-items:center;gap:8px;' }, [codeEl, copyBtn]))
			]);
		}

		return [
			E('div', { 'class': 'lg-help', 'style': 'margin-bottom:6px;' },
				_('Execute via ttyd or SSH.')),
			E('div', { 'class': 'lg-help', 'style': 'margin-bottom:10px;' },
				_('Standard binaries in /usr/bin/ are managed via apk / opkg.')),
			E('div', { 'class': 'lg-table-wrap' }, [
				E('table', { 'class': 'lg-table' }, [
					E('thead', {}, [
						E('tr', {}, [
							E('th', {}, _('Component')),
							E('th', {}, _('Shell Command'))
						])
					]),
					E('tbody', {}, cmds.map(makeCmdRow))
				])
			])
		];
	},

	_renderComponentLink: function(name, url) {
		if (!url) {
			return E('span', { 'style': 'font-family:monospace;font-weight:600;white-space:nowrap;' }, name);
		}
		return E('a', {
			'href': url,
			'target': '_blank',
			'rel': 'noopener',
			'title': 'GitHub Releases',
			'style': 'font-family:monospace;font-weight:600;white-space:nowrap;display:inline-flex;align-items:center;gap:4px;'
		}, [
			E('span', {}, name),
			icons.render('external', 12)
		]);
	},

	render: function(data) {
		var self = this;
		var deps = (data && data[0]) || {};
		var st = (data && data[1]) || {};
		var items = deps.items || [];
		var userspace = items.filter(function(x) { return x.layer === 'userspace'; });
		var kernel = items.filter(function(x) { return x.layer === 'kernel'; });
		var coexist = items.filter(function(x) { return x.layer === 'coexist'; });

		var ossEngines = st.oss_engines || {};
		var compDefs = [
			{
				name: 'leigod-oss-core',
				role: _('OSS Core (Built-in TPROXY + 5438 Bridge + SNI)'),
				url: 'https://github.com/leigod-oss/leigod-oss-core/releases'
			},
			{
				name: 'mihomo',
				role: _('TUN Frontend (Nikki / OpenClash compatible)'),
				url: 'https://github.com/MetaCubeX/mihomo/releases'
			},
			{
				name: 'sing-box',
				role: _('TUN Frontend (HomeProxy / PassWall2 compatible)'),
				url: 'https://github.com/SagerNet/sing-box/releases'
			},
			{
				name: 'clash-rs',
				role: _('TUN Frontend (Rust low-RAM Clash core)'),
				url: 'https://github.com/oxi-proxy/clash-rs/releases'
			}
		];

		var compRows = compDefs.map(function(def) {
			var info = ossEngines[def.name] || {};
			var installed = !!info.installed;
			var shortVer = installed ? (shortBinVersion(def.name, info.version) || _('Installed')) : _('Not installed');
			var badge = installed
				? E('span', { 'title': info.version || shortVer }, [icons.badge(true, shortVer)])
				: icons.badge(false, _('Not installed'));
			var pathCell = (installed && info.path)
				? E('code', {}, info.path)
				: E('span', { 'style': 'opacity:0.6;' }, '-');

			return E('tr', {}, [
				E('td', {}, self._renderComponentLink(def.name, def.url)),
				E('td', {}, def.role),
				E('td', { 'style': 'white-space:nowrap;' }, badge),
				E('td', { 'style': 'white-space:nowrap;' }, pathCell)
			]);
		});

		// Second-to-last row: China IP GeoIP
		var geoInstalled = !!st.geoip_installed;
		var geoBadge = geoInstalled
			? E('span', { 'title': st.geoip_updated || '' }, [
				icons.badge(true, (st.geoip_count || 0) + ' CIDR')
			])
			: icons.badge(false, _('Not installed'), true);
		compRows.push(E('tr', {}, [
			E('td', {}, self._renderComponentLink('China IP GeoIP', 'https://github.com/17mon/china_ip_list')),
			E('td', {}, _('Direct bypass table for domestic traffic in OSS Core')),
			E('td', { 'style': 'white-space:nowrap;' }, geoBadge),
			E('td', { 'style': 'white-space:nowrap;' }, geoInstalled ? E('code', {}, '/etc/leigod/cn_ip.nft') : E('span', { 'style': 'opacity:0.6;' }, '-'))
		]));

		// Last row: @Deprecated leigod-acc-bundle
		var stockInstalled = !!st.installed;
		var stockVer = stockInstalled ? ('v' + (st.version || 'unknown')) : _('Not installed');
		compRows.push(E('tr', {}, [
			E('td', { 'style': 'font-family:monospace;font-weight:600;white-space:nowrap;' }, [
				E('span', { 'style': 'color:#fbbf24;margin-right:6px;font-family:inherit;font-size:12px;' }, '@Deprecated'),
				E('span', {}, 'leigod-acc-bundle')
			]),
			E('td', {}, _('Official Stock / Companion Core (acc-gw + xdb)')),
			E('td', { 'style': 'white-space:nowrap;' }, stockInstalled ? icons.badge(true, stockVer) : icons.badge(false, _('Not installed'))),
			E('td', { 'style': 'white-space:nowrap;' }, stockInstalled ? E('code', {}, '/usr/sbin/leigod') : E('span', { 'style': 'opacity:0.6;' }, '-'))
		]));

		var deployBtn = icons.tipBtn(_('CLI Deploy'), _('CLI Deploy (ttyd / SSH)'), function() {
			return self._buildQuickDeployModalBody(deps.pkg_mgr);
		});
		var notesBtn = icons.tipBtn(_('Tips'), _('Component Spec'), function() {
			return E('ul', { 'style': 'margin:0;padding-left:18px;font-size:12.5px;line-height:1.7;' }, [
				E('li', {}, _('System binaries under /usr/bin/ are governed by apk / opkg or external proxy plugins.')),
				E('li', {}, _('China IP GeoIP resides at /etc/leigod/cn_ip.nft; re-running geoip_fetch overwrites it.')),
				E('li', {}, _('@Deprecated leigod-acc-bundle extracts to /usr/sbin/leigod/; remove via core-installer.sh uninstall.'))
			]);
		});
		var headActions = E('div', { 'class': 'lg-ctrl-line' }, [deployBtn, notesBtn]);

		var compCard = icons.card(_('Components'), null, [
			E('div', { 'class': 'lg-table-wrap' }, [
				E('table', { 'class': 'lg-table' }, [
					E('thead', {}, [
						E('tr', {}, [
							E('th', {}, _('Component')),
							E('th', {}, _('Role')),
							E('th', { 'style': 'width:150px;' }, _('Status')),
							E('th', {}, _('Path'))
						])
					]),
					E('tbody', {}, compRows)
				])
			])
		], headActions);

		this._depsData = deps;
		this._expandedGroups = this._expandedGroups || {};
		this._layer2Wrap = E('div', {});
		this._layer3Wrap = E('div', {});
		this._renderLayers();

		return icons.page('cpu', _('Dependencies & Core Management'), null, [
			this._renderModeReadinessCard(deps),
			compCard,
			this._renderGroupCard(_('Layer 1 · User-Space Tools'), null, userspace, deps.pkg_mgr),
			this._layer2Wrap,
			this._layer3Wrap
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
