'use strict';
'require view';
'require rpc';
'require leigod.icons as icons';

var callGetLogs = rpc.declare({
	object: 'luci.leigod',
	method: 'get_logs',
	params: ['lines', 'source'],
	expect: {}
});

var callTunnelInfo = rpc.declare({
	object: 'luci.leigod',
	method: 'tunnel_info',
	expect: {}
});

function filterText(raw, kw) {
	if (!kw)
		return raw || '';
	var lower = kw.toLowerCase();
	return (raw || '').split('\n').filter(function(line) {
		return line.toLowerCase().indexOf(lower) !== -1;
	}).join('\n') || _('(No match)');
}

function fmtBytes(n) {
	n = Number(n) || 0;
	if (n < 1024) return n + ' B';
	if (n < 1048576) return (n / 1024).toFixed(1) + ' KB';
	return (n / 1048576).toFixed(2) + ' MB';
}

return view.extend({
	load: function() {
		return Promise.all([
			callGetLogs(150, 'watchdog').catch(function() { return {}; }),
			callTunnelInfo().catch(function() { return {}; })
		]);
	},

	_renderTunnelDetails: function(tunnel) {
		if (!tunnel || !tunnel.active) {
			return icons.kvTable([
				icons.kvRow(_('Tunnel Status'), E('span', { 'style': 'opacity:0.75;' }, _('Inactive')))
			]);
		}

		var srcLabel = (tunnel.source === 'oss')
			? _('OSS Core')
			: ((tunnel.source === 'emulate')
				? _('Emulate Mode')
				: ((tunnel.source === 'companion') ? _('@Deprecated Companion Mode') : '-'));
		var nodeText = (tunnel.node_ip || '-') + (tunnel.node_port ? (':' + tunnel.node_port) : '');
		if (tunnel.node_delay_ms >= 0)
			nodeText += ' (' + tunnel.node_delay_ms + ' ms)';

		var m = tunnel.idle_meter || {};
		var meterText = fmtBytes(m.bytes || 0) + ' ' + _('total') + ' · +' + fmtBytes(m.delta || 0) + '/' + (m.interval || 10) + 's';
		if (tunnel.idle_stop) {
			var rem = Math.max(0, ((m.timeout || 300) * 3) - (m.idle_secs || 0));
			meterText += ' · ' + _('Cutoff:') + ' ' + rem + 's';
			if (m.warn) {
				meterText += ' · ' + _('Stopping soon if idle continues');
			}
		}

		var standbyNode = (tunnel.all_nodes && tunnel.all_nodes.length > 0)
			? E('div', { 'class': 'lg-ctrl-line' }, tunnel.all_nodes.map(function(n) {
				return E('code', {}, n);
			}))
			: E('span', { 'style': 'opacity:0.7;' }, '-');

		var targetsNode = (tunnel.recent_targets && tunnel.recent_targets.length > 0)
			? E('div', { 'class': 'lg-ctrl-line' }, tunnel.recent_targets.map(function(t) {
				var actTag = t.action ? ('[' + t.action + '] ') : '';
				return E('code', {}, actTag + (t.domain ? (t.domain + ' · ' + t.dest) : t.dest));
			}))
			: E('span', { 'style': 'opacity:0.7;' }, _('None'));

		var rows = [
			icons.kvRow(_('Tunnel Status'), icons.badge(true, _('Active') + ' (' + srcLabel + ' · ' + (tunnel.mode || 'tproxy').toUpperCase() + ')')),
			icons.kvRow(_('Primary Node IP:Port'), E('code', {}, nodeText)),
			icons.kvRow(_('IP Geolocation'), tunnel.node_geo
				? icons.badge(true, tunnel.node_geo)
				: E('span', { 'style': 'opacity:0.7;' }, _('Resolving...'))),
			icons.kvRow(_('Fallback Nodes'), standbyNode),
			icons.kvRow(_('Traffic'), E('span', {}, meterText))
		];
		if (tunnel.oss_routing) {
			var r = tunnel.oss_routing;
			var rText = (r.mode || 'smart').toUpperCase()
				+ ' · lrs1 (+' + (r.lrs1_allow || 0) + '/-' + (r.lrs1_deny || 0) + ')'
				+ ' · ACC ' + (r.acc_conns || 0)
				+ ' / BYPASS ' + (r.bypass_conns || 0)
				+ ' / FALLBACK ' + (r.fallback_conns || 0)
				+ ' · ' + _('Bypass Cache') + ': ' + (r.bypass_cache || 0);
			rows.push(icons.kvRow(_('OSS Routing'), E('code', {}, rText)));
		}
		rows.push(icons.kvRow(_('Accelerated Targets'), targetsNode));

		return icons.kvTable(rows);
	},

	render: function(data) {
		var self = this;
		var initial = (data && data[0]) || {};
		var tunnel = (data && data[1]) || {};
		var rawService = initial.service_log || '';
		var rawSyslog = initial.syslog || '';

		var sourceEl = E('select', {}, [
			E('option', { 'value': 'watchdog', 'selected': true }, _('Watchdog Log')),
			E('option', { 'value': 'oss' }, _('OSS Core Log')),
			E('option', { 'value': 'acc_pc' }, _('Tunnel Log (acc_PC.log)')),
			E('option', { 'value': 'daemon' }, _('Daemon Log (acc_daemon.log)')),
			E('option', { 'value': 'install' }, _('Core Installer Log'))
		]);

		var linesEl = E('select', {}, [
			E('option', { 'value': '100' }, '100'),
			E('option', { 'value': '150', 'selected': true }, '150'),
			E('option', { 'value': '300' }, '300'),
			E('option', { 'value': '500' }, '500')
		]);

		var filterEl = E('input', {
			'type': 'text',
			'placeholder': _('Filter keyword...'),
			'style': 'min-width:200px;flex:1;max-width:300px;'
		});

		var servicePre = E('pre', { 'class': 'lg-pre' }, rawService);
		var syslogPre = E('pre', { 'class': 'lg-pre' }, rawSyslog);

		function applyFilter() {
			var kw = (filterEl.value || '').trim();
			servicePre.textContent = filterText(rawService, kw);
			syslogPre.textContent = filterText(rawSyslog, kw);
		}

		function reloadLogs() {
			return callGetLogs(parseInt(linesEl.value, 10) || 150, sourceEl.value).then(function(res) {
				rawService = (res && res.service_log) || '';
				rawSyslog = (res && res.syslog) || '';
				applyFilter();
			});
		}

		filterEl.addEventListener('input', applyFilter);
		linesEl.addEventListener('change', reloadLogs);
		sourceEl.addEventListener('change', reloadLogs);

		this._tunnelDetailsWrap = E('div', {}, [this._renderTunnelDetails(tunnel)]);

		var logsCard = icons.card(_('System & Process Logs'), null, [
			E('div', { 'class': 'lg-toolbar' }, [
				E('label', { 'style': 'font-weight:600;font-size:13px;' }, _('Source:')),
				sourceEl,
				E('label', { 'style': 'font-weight:600;font-size:13px;' }, _('Lines:')),
				linesEl,
				filterEl,
				icons.btn('refresh', _('Refresh'), 'cbi-button-action', reloadLogs)
			]),
			E('div', { 'style': 'font-weight:600;font-size:13px;margin:8px 0 6px;' }, _('Process Output')),
			servicePre,
			E('div', { 'style': 'font-weight:600;font-size:13px;margin:14px 0 6px;' }, _('Syslog (logread)')),
			syslogPre
		]);

		var tunnelCard = icons.card(_('Tunnel Inspection'), null, [this._tunnelDetailsWrap],
			icons.btn('refresh', _('Refresh'), 'cbi-button-action', function() {
				callTunnelInfo().then(function(res) {
					self._tunnelDetailsWrap.innerHTML = '';
					self._tunnelDetailsWrap.appendChild(self._renderTunnelDetails(res || {}));
				});
			}, true));

		return icons.page('terminal', _('Accelerator Logs'), null, [
			logsCard,
			tunnelCard
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
