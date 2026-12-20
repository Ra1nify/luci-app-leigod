'use strict';
'require view';
'require rpc';
'require ui';
'require leigod.icons as icons';

var callLanDevices = rpc.declare({
	object: 'luci.leigod',
	method: 'lan_devices',
	expect: {}
});

var callGetPresets = rpc.declare({
	object: 'luci.leigod',
	method: 'get_presets',
	expect: {}
});

var callGetStatus = rpc.declare({
	object: 'luci.leigod',
	method: 'get_status',
	expect: {}
});

var callTunnelInfo = rpc.declare({
	object: 'luci.leigod',
	method: 'tunnel_info',
	expect: {}
});

var callSaveDevicePreset = rpc.declare({
	object: 'luci.leigod',
	method: 'save_device_preset',
	params: ['id', 'name', 'devices', 'activate'],
	expect: {}
});

var callDeleteDevicePreset = rpc.declare({
	object: 'luci.leigod',
	method: 'delete_device_preset',
	params: ['id'],
	expect: {}
});

var callActivateDevicePreset = rpc.declare({
	object: 'luci.leigod',
	method: 'activate_device_preset',
	params: ['id'],
	expect: {}
});

function isValidIpv4(s) {
	var m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(s || '');
	if (!m) return false;
	for (var i = 1; i <= 4; i++) {
		if (Number(m[i]) > 255) return false;
	}
	return true;
}

return view.extend({
	load: function() {
		return Promise.all([
			callLanDevices().catch(function() { return { devices: [] }; }),
			callGetPresets().catch(function() { return {}; }),
			callGetStatus().catch(function() { return {}; }),
			callTunnelInfo().catch(function() { return {}; })
		]);
	},

	_getPresetById: function(id) {
		var list = this._devicePresets || [];
		if (!id) return null;
		for (var i = 0; i < list.length; i++) {
			if (list[i] && list[i].id === id) return list[i];
		}
		return null;
	},

	_getInitialPreset: function() {
		var cur = this._getPresetById(this._activePresetId);
		if (cur) return cur;
		return (this._devicePresets && this._devicePresets.length > 0) ? this._devicePresets[0] : null;
	},

	_isDirty: function() {
		var curKeys = Object.keys(this._selectedMap || {});
		var base = this._baselineMacs || {};
		var baseKeys = Object.keys(base);
		if (curKeys.length !== baseKeys.length) return true;
		for (var i = 0; i < curKeys.length; i++) {
			if (!base[curKeys[i]]) return true;
		}
		return false;
	},

	_setBaselineFromSelection: function() {
		this._baselineMacs = {};
		Object.keys(this._selectedMap || {}).forEach(function(mac) {
			this._baselineMacs[mac] = true;
		}, this);
	},

	_loadPresetIntoEditor: function(preset) {
		this._editingPresetId = (preset && preset.id) ? preset.id : '';
		this._editingPresetName = (preset && preset.name) ? preset.name : '';
		this._selectedMap = {};
		this._manualOffline = {};

		if (preset && Array.isArray(preset.devices)) {
			preset.devices.forEach(function(d) {
				if (!d || !d.mac) return;
				var mac = String(d.mac).toLowerCase();
				var item = {
					mac: mac,
					name: d.name || '',
					last_ip: d.last_ip || d.ip || ''
				};
				this._selectedMap[mac] = item;
				this._manualOffline[mac] = {
					mac: mac,
					name: item.name,
					ip: item.last_ip,
					online: false
				};
			}, this);
		}
		this._setBaselineFromSelection();
		this._rebuildAllDevices();
	},

	_rebuildAllDevices: function() {
		var extras = [];
		Object.keys(this._manualOffline || {}).forEach(function(mac) {
			extras.push(this._manualOffline[mac]);
		}, this);
		Object.keys(this._selectedMap || {}).forEach(function(mac) {
			var s = this._selectedMap[mac];
			extras.push({ mac: mac, name: s.name || '', last_ip: s.last_ip || '' });
		}, this);
		this._allDevices = this._mergeDevices(this._rawLanDevices, extras);
	},

	_mergeDevices: function(lanList, extraDevs) {
		var byMac = {};
		var merged = [];
		(lanList || []).forEach(function(d) {
			if (!d || !d.mac) return;
			var mac = String(d.mac).toLowerCase();
			var item = {
				mac: mac,
				name: d.name || '',
				ip: d.ip || '',
				online: !!d.online
			};
			byMac[mac] = item;
			merged.push(item);
		});
		(extraDevs || []).forEach(function(d) {
			if (!d || !d.mac) return;
			var mac = String(d.mac).toLowerCase();
			if (byMac[mac]) {
				if (!byMac[mac].name && d.name) byMac[mac].name = d.name;
				if (!byMac[mac].ip && (d.last_ip || d.ip)) byMac[mac].ip = d.last_ip || d.ip;
				return;
			}
			var item = {
				mac: mac,
				name: d.name || '',
				ip: d.last_ip || d.ip || '',
				online: false
			};
			byMac[mac] = item;
			merged.push(item);
		});
		merged.sort(function(a, b) {
			if (a.online !== b.online) return a.online ? -1 : 1;
			return (a.name || a.mac).localeCompare(b.name || b.mac);
		});
		return merged;
	},

	_getFilteredDevices: function() {
		var q = (this._searchQuery || '').trim().toLowerCase();
		if (!q) return this._allDevices;
		return this._allDevices.filter(function(d) {
			var hay = ((d.name || '') + ' ' + (d.mac || '') + ' ' + (d.ip || '')).toLowerCase();
			return hay.indexOf(q) !== -1;
		});
	},

	_formatPresetSummary: function(preset) {
		var devs = (preset && Array.isArray(preset.devices)) ? preset.devices : [];
		if (devs.length === 0) return _('No devices');
		var preview = devs.slice(0, 2).map(function(d) {
			return (d && (d.name || d.mac)) || '';
		}).filter(Boolean);
		if (devs.length > 2)
			return preview.join(', ') + ' (+' + (devs.length - 2) + ')';
		return preview.join(', ');
	},

	_updateStatusBadges: function() {
		var dirty = this._isDirty();
		if (this._countBadge) {
			var selCount = Object.keys(this._selectedMap).length;
			var visCount = this._getFilteredDevices().length;
			var totCount = this._allDevices.length;
			this._countBadge.textContent =
				_('Selected') + ': ' + selCount + ' · ' + _('Showing') + ': ' + visCount + '/' + totCount;
		}
		if (this._dirtyBadge) {
			this._dirtyBadge.style.display = dirty ? 'inline-flex' : 'none';
		}
		if (this._footerDirtyBadge) {
			this._footerDirtyBadge.style.display = dirty ? 'inline-flex' : 'none';
		}
		if (this._editingHint) {
			var ep = this._getPresetById(this._editingPresetId);
			this._editingHint.textContent = ep
				? (_('Editing preset:') + ' ' + (ep.name || _('Unnamed')))
				: _('New preset (unsaved)');
		}
	},

	_confirmDiscardIfDirty: function(targetLabel, onProceed) {
		if (!this._isDirty()) {
			onProceed();
			return;
		}
		icons.ensureStyle();
		ui.showModal(_('Unsaved Changes'), [
			E('p', { 'style': 'margin:0 0 8px 0;' },
				_('Unsaved selection changes will be overwritten. Proceed?')),
			targetLabel ? E('div', { 'class': 'lg-help', 'style': 'margin-bottom:8px;' }, targetLabel) : '',
			E('div', { 'style': 'display:flex;gap:8px;justify-content:flex-end;margin-top:14px;' }, [
				E('button', { 'class': 'cbi-button cbi-button-neutral', 'click': ui.hideModal }, _('Cancel')),
				E('button', {
					'class': 'cbi-button cbi-button-apply',
					'click': function() {
						ui.hideModal();
						onProceed();
					}
				}, _('Overwrite'))
			])
		]);
	},

	_showDeleteModal: function(preset) {
		var self = this;
		var cnt = (preset.devices && preset.devices.length) || 0;
		icons.ensureStyle();
		ui.showModal(_('Delete Device Preset'), [
			E('p', { 'style': 'margin:0 0 8px 0;' },
				_('Delete preset') + ' "' + (preset.name || _('Unnamed')) + '"'),
			E('div', { 'class': 'lg-help' },
				_('Selected devices:') + ' ' + cnt + ' · ' + this._formatPresetSummary(preset)),
			E('div', { 'style': 'display:flex;gap:8px;justify-content:flex-end;margin-top:16px;' }, [
				E('button', { 'class': 'cbi-button cbi-button-neutral', 'click': ui.hideModal }, _('Cancel')),
				E('button', {
					'class': 'cbi-button cbi-button-negative',
					'click': function() {
						ui.hideModal();
						self._deletePreset(preset);
					}
				}, _('Delete'))
			])
		]);
	},

	_deletePreset: function(preset) {
		var self = this;
		callDeleteDevicePreset(preset.id).then(function(res) {
			if (res && res.code === 0) {
				self._devicePresets = res.device_presets || [];
				self._activePresetId = res.active_device_preset_id || '';
				if (self._editingPresetId === preset.id) {
					var fallback = self._getInitialPreset();
					self._loadPresetIntoEditor(fallback);
				}
				self._renderPresetSection();
				self._renderTable();
				ui.addNotification(null, E('p', {}, _('Device preset deleted.')), 'info');
			} else {
				ui.addNotification(null, E('p', {}, (res && res.message) || _('Failed to delete preset')), 'error');
			}
		}).catch(function(err) {
			ui.addNotification(null, E('p', {}, String(err)), 'error');
		});
	},

	_activatePreset: function(preset) {
		var self = this;
		callActivateDevicePreset(preset.id).then(function(res) {
			if (res && res.code === 0) {
				self._activePresetId = preset.id;
				self._devicePresets = res.device_presets || self._devicePresets;
				self._renderPresetSection();
				ui.addNotification(null, E('p', {}, _('Active device preset updated.')), 'info');
			} else {
				ui.addNotification(null, E('p', {}, (res && res.message) || _('Failed to activate preset')), 'error');
			}
		}).catch(function(err) {
			ui.addNotification(null, E('p', {}, String(err)), 'error');
		});
	},

	_renderPresetSection: function() {
		var self = this;
		var list = this._devicePresets || [];
		var locked = !!this._accActive;

		var rows;
		if (list.length === 0) {
			rows = [
				E('tr', {}, [
					E('td', { 'colspan': '3', 'style': 'text-align:center;opacity:0.7;padding:18px;' },
						_('No presets defined. Select targets below to save.'))
				])
			];
		} else {
			rows = list.map(function(p) {
				var isActive = (p.id === self._activePresetId);
				var isEditing = (p.id === self._editingPresetId);
				var cnt = (p.devices && p.devices.length) || 0;

				var titleLine = E('div', { 'style': 'display:flex;flex-wrap:wrap;align-items:center;gap:6px;' }, [
					E('span', { 'style': 'font-weight:600;' }, p.name || _('Unnamed')),
					isActive ? icons.badge(true, _('Active')) : '',
					(isEditing && !isActive) ? E('span', {
						'style': 'font-size:11.5px;padding:1px 7px;border-radius:4px;border:1px solid var(--lg-border);opacity:0.85;'
					}, _('Editing')) : ''
				]);
				var summaryLine = E('div', { 'class': 'lg-help', 'style': 'margin-top:2px;' },
					self._formatPresetSummary(p));

				var actions = E('div', { 'style': 'display:flex;flex-wrap:wrap;gap:6px;justify-content:flex-end;' }, [
					!isActive ? icons.btn('check', _('Set Active'), 'cbi-button-neutral', function() {
						self._activatePreset(p);
					}, true, locked) : '',
					icons.btn('sliders', _('Edit'), 'cbi-button-action', function() {
						self._confirmDiscardIfDirty(_('Target:') + ' ' + (p.name || _('Unnamed')), function() {
							self._loadPresetIntoEditor(p);
							self._renderPresetSection();
							self._renderTable();
						});
					}, true, locked),
					icons.btn('trash', _('Delete'), 'cbi-button-negative', function() {
						self._showDeleteModal(p);
					}, true, locked)
				]);

				return E('tr', {}, [
					E('td', {}, [titleLine, summaryLine]),
					E('td', { 'style': 'width:90px;white-space:nowrap;font-weight:600;' }, String(cnt)),
					E('td', { 'style': 'width:260px;text-align:right !important;' }, actions)
				]);
			});
		}

		var headExtra = locked
			? icons.badge(false, _('Active tunnel — read-only.'), true)
			: E('span', { 'class': 'lg-help' }, list.length + ' ' + _('presets'));

		this._presetSection.innerHTML = '';
		this._presetSection.appendChild(icons.card(
			_('Device Presets'),
			null,
			[
				E('div', { 'class': 'lg-table-wrap' }, [
					E('table', { 'class': 'lg-table' }, [
						E('thead', {}, [
							E('tr', {}, [
								E('th', {}, _('Preset Name')),
								E('th', { 'style': 'width:90px;' }, _('Devices')),
								E('th', { 'style': 'width:260px;text-align:right !important;' }, _('Actions'))
							])
						]),
						E('tbody', {}, rows)
					])
				])
			],
			headExtra
		));
	},

	_showAddManualModal: function() {
		var self = this;
		var macEl = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'placeholder': 'aa:bb:cc:dd:ee:ff', 'style': 'width:100%;' });
		var nameEl = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'placeholder': 'PS5 / Gaming PC', 'style': 'width:100%;' });
		var ipEl = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'placeholder': '192.168.10.50 (' + _('optional') + ')', 'style': 'width:100%;' });

		icons.ensureStyle();
		ui.showModal(_('Custom MAC Entry'), [
			E('div', { 'class': 'lg-page', 'style': 'padding:0;' }, [
				icons.formRow(_('MAC Address'), macEl),
				icons.formRow(_('Device Name'), nameEl),
				icons.formRow(_('Fallback IPv4'), ipEl)
			]),
			E('div', { 'style': 'display:flex;gap:8px;justify-content:flex-end;margin-top:14px;' }, [
				E('button', { 'class': 'cbi-button cbi-button-neutral', 'click': ui.hideModal }, _('Cancel')),
				E('button', {
					'class': 'cbi-button cbi-button-apply',
					'click': function() {
						var mac = (macEl.value || '').trim().toLowerCase();
						if (!/^([0-9a-f]{2}:){5}[0-9a-f]{2}$/.test(mac)) {
							ui.addNotification(null, E('p', {}, _('Invalid MAC format (aa:bb:cc:dd:ee:ff).')), 'error');
							return;
						}
						var name = (nameEl.value || '').trim() || mac;
						var ip = (ipEl.value || '').trim();
						if (ip && !isValidIpv4(ip)) {
							ui.addNotification(null, E('p', {}, _('Invalid IPv4 address.')), 'error');
							return;
						}
						self._selectedMap[mac] = { mac: mac, name: name, last_ip: ip };
						self._manualOffline[mac] = { mac: mac, name: name, ip: ip, online: false };
						self._rebuildAllDevices();
						ui.hideModal();
						self._renderTable();
					}
				}, _('Add & Select'))
			])
		]);
	},

	_showSaveModal: function() {
		var self = this;
		var editingPreset = this._getPresetById(this._editingPresetId);
		var selected = [];
		Object.keys(this._selectedMap).forEach(function(mac) {
			selected.push(this._selectedMap[mac]);
		}, this);

		var nameEl = E('input', {
			'type': 'text',
			'class': 'cbi-input-text',
			'placeholder': _('Preset name'),
			'value': editingPreset ? (editingPreset.name || '') : (this._editingPresetName || ''),
			'style': 'width:100%;'
		});

		var submitSave = function(targetId) {
			var name = (nameEl.value || '').trim();
			if (!name) {
				ui.addNotification(null, E('p', {}, _('Preset name required.')), 'warning');
				nameEl.focus();
				return;
			}
			ui.hideModal();
			self._commitSavePreset(targetId, name, selected);
		};

		var modalBtns = [
			E('button', { 'class': 'cbi-button cbi-button-neutral', 'click': ui.hideModal }, _('Cancel'))
		];
		if (editingPreset) {
			modalBtns.push(E('button', {
				'class': 'cbi-button cbi-button-action',
				'click': function() { submitSave(''); }
			}, _('Save as New Preset')));
			modalBtns.push(E('button', {
				'class': 'cbi-button cbi-button-apply',
				'click': function() { submitSave(editingPreset.id); }
			}, _('Save Over Current')));
		} else {
			modalBtns.push(E('button', {
				'class': 'cbi-button cbi-button-apply',
				'click': function() { submitSave(''); }
			}, _('Save as New Preset')));
		}

		icons.ensureStyle();
		ui.showModal(_('Save Device Preset'), [
			E('div', { 'class': 'lg-page', 'style': 'padding:0;' }, [
				E('div', { 'class': 'lg-help', 'style': 'margin-bottom:8px;' },
					_('Selected devices:') + ' ' + selected.length),
				icons.formRow(_('Preset Name'), nameEl,
					_('Non-unique names allowed; indexed by internal ID.'))
			]),
			E('div', { 'style': 'display:flex;flex-wrap:wrap;gap:8px;justify-content:flex-end;margin-top:14px;' }, modalBtns)
		]);
		setTimeout(function() {
			try { nameEl.focus(); nameEl.select(); } catch (e) {}
		}, 30);
	},

	_commitSavePreset: function(pid, name, selected) {
		var self = this;
		ui.showModal(_('Saving Device Preset'), [
			E('p', { 'class': 'spinning' }, _('Executing...'))
		]);
		callSaveDevicePreset(pid, name, selected, true).then(function(res) {
			ui.hideModal();
			if (res && res.code === 0) {
				self._devicePresets = res.device_presets || [];
				self._activePresetId = res.active_device_preset_id || (res.preset && res.preset.id) || '';
				var saved = res.preset || self._getPresetById(self._activePresetId);
				self._loadPresetIntoEditor(saved);
				self._renderPresetSection();
				self._renderTable();
				ui.addNotification(null, E('p', {},
					_('Saved') + ' ' + selected.length + ' ' + _('devices to preset:') + ' ' + name), 'info');
			} else {
				ui.addNotification(null, E('p', {}, (res && res.message) || _('Failed to save device preset')), 'error');
			}
		}).catch(function(err) {
			ui.hideModal();
			ui.addNotification(null, E('p', {}, String(err)), 'error');
		});
	},

	_renderTable: function() {
		var self = this;
		var list = this._getFilteredDevices();
		var locked = !!this._accActive;
		this._updateStatusBadges();

		var bodyRows;
		if (list.length === 0) {
			bodyRows = [
				E('tr', {}, [
					E('td', { 'colspan': '3', 'style': 'text-align:center;opacity:0.7;padding:18px;' },
						this._searchQuery ? _('No matching devices.') : _('No LAN devices detected.'))
				])
			];
		} else {
			bodyRows = list.map(function(d) {
				var checked = !!self._selectedMap[d.mac];
				var cb = icons.checkbox(checked, function() {
					if (cb.checked) {
						self._selectedMap[d.mac] = {
							mac: d.mac,
							name: d.name || '',
							last_ip: d.ip || ''
						};
					} else {
						delete self._selectedMap[d.mac];
					}
					self._updateStatusBadges();
				});
				if (locked) cb.disabled = true;

				var nameCell = E('div', {
					'title': d.ip ? (_('Mapped IP:') + ' ' + d.ip) : _('No IP mapped yet'),
					'style': 'display:flex;align-items:center;gap:8px;'
				}, [
					E('span', { 'style': 'font-weight:500;' }, d.name || E('span', { 'style': 'opacity:0.6;' }, _('Unnamed'))),
					d.online ? '' : E('span', { 'style': 'font-size:11.5px;opacity:0.6;' }, '(' + _('Offline') + ')')
				]);

				return E('tr', {}, [
					E('td', { 'class': 'lg-col-check' }, cb),
					E('td', {}, nameCell),
					E('td', { 'style': 'width:210px;' }, E('code', {}, d.mac))
				]);
			});
		}

		this._tableWrap.innerHTML = '';
		this._tableWrap.appendChild(E('div', { 'class': 'lg-table-wrap' }, [
			E('table', { 'class': 'lg-table' }, [
				E('thead', {}, [
					E('tr', {}, [
						E('th', { 'class': 'lg-col-check' }, _('Select')),
						E('th', {}, _('Device Name')),
						E('th', { 'style': 'width:210px;' }, _('MAC Address'))
					])
				]),
				E('tbody', {}, bodyRows)
			])
		]));
	},

	_refreshDevices: function() {
		var self = this;
		Promise.all([
			callLanDevices(),
			callGetStatus().catch(function() { return null; }),
			callTunnelInfo().catch(function() { return null; })
		]).then(function(results) {
			var lanRes = results[0] || {};
			var st = results[1];
			var tunnel = results[2];
			self._rawLanDevices = lanRes.devices || [];
			if (st !== null || tunnel !== null) {
				var nextLocked = !!((tunnel && tunnel.active) || (st && (st.active_devices || 0) > 0));
				if (nextLocked !== self._accActive) {
					self._accActive = nextLocked;
					self._renderPresetSection();
				}
			}
			self._rebuildAllDevices();
			self._renderTable();
		}).catch(function(err) {
			ui.addNotification(null, E('p', {}, String(err)), 'error');
		});
	},

	render: function(data) {
		var self = this;
		var lanRes = (data && data[0]) || {};
		var presetRes = (data && data[1]) || {};
		var st = (data && data[2]) || {};
		var tunnel = (data && data[3]) || {};

		this._rawLanDevices = lanRes.devices || [];
		this._devicePresets = presetRes.device_presets || [];
		this._activePresetId = presetRes.active_device_preset_id || '';
		this._accActive = !!((tunnel && tunnel.active) || ((st.active_devices || 0) > 0));
		this._searchQuery = '';

		var initialPreset = this._getInitialPreset();
		this._loadPresetIntoEditor(initialPreset);

		this._presetSection = E('div', {});
		this._renderPresetSection();

		var searchInput = E('input', {
			'type': 'text',
			'placeholder': _('Search name, MAC, or mapped IP...'),
			'style': 'min-width:220px;flex:1;max-width:340px;',
			'input': function() {
				self._searchQuery = searchInput.value || '';
				self._renderTable();
			}
		});

		this._countBadge = E('span', { 'style': 'font-size:12.5px;font-weight:600;opacity:0.8;' }, '');
		this._dirtyBadge = icons.badge(false, _('Unsaved changes'), true);
		this._dirtyBadge.style.display = 'none';
		this._footerDirtyBadge = icons.badge(false, _('Unsaved changes'), true);
		this._footerDirtyBadge.style.display = 'none';
		this._editingHint = E('span', { 'class': 'lg-help' }, '');
		this._tableWrap = E('div', {});
		this._renderTable();

		var locked = !!this._accActive;
		var headMeta = E('div', { 'style': 'display:flex;flex-wrap:wrap;align-items:center;gap:8px;' }, [
			this._dirtyBadge,
			this._countBadge
		]);

		var devicesCard = icons.card(_('LAN Devices'), null, [
			E('div', { 'class': 'lg-toolbar' }, [
				searchInput,
				icons.btn('check', _('Select All'), 'cbi-button-neutral', function() {
					self._getFilteredDevices().forEach(function(d) {
						self._selectedMap[d.mac] = { mac: d.mac, name: d.name || '', last_ip: d.ip || '' };
					});
					self._renderTable();
				}, false, locked),
				icons.btn('broom', _('Clear'), 'cbi-button-neutral', function() {
					self._selectedMap = {};
					self._renderTable();
				}, false, locked),
				icons.btn('shield', _('Add Offline MAC'), 'cbi-button-neutral', function() {
					self._showAddManualModal();
				}, false, locked),
				icons.btn('refresh', _('Refresh'), 'cbi-button-action', function() {
					self._refreshDevices();
				})
			]),
			this._tableWrap,
			E('div', { 'class': 'lg-actions-footer', 'style': 'justify-content:space-between;' }, [
				E('div', { 'style': 'display:flex;flex-wrap:wrap;align-items:center;gap:10px;' }, [
					this._editingHint,
					this._footerDirtyBadge
				]),
				icons.btn('check', _('Save'), 'cbi-button-apply', function() {
					self._showSaveModal();
				}, false, locked)
			])
		], headMeta);

		return icons.page('shield', _('Accelerated Devices'), null, [
			this._presetSection,
			devicesCard
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
