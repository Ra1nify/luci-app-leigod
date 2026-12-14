'use strict';
'require view';
'require rpc';
'require leigod.icons as icons';

var callGetLogs = rpc.declare({
	object: 'luci.leigod',
	method: 'get_logs',
	params: ['lines'],
	expect: {}
});

function filterText(raw, kw) {
	if (!kw)
		return raw || '';
	var lower = kw.toLowerCase();
	return (raw || '').split('\n').filter(function(line) {
		return line.toLowerCase().indexOf(lower) !== -1;
	}).join('\n') || '(No lines match filter)';
}

return view.extend({
	load: function() {
		return callGetLogs(150);
	},

	render: function(initial) {
		var rawService = (initial && initial.service_log) || '';
		var rawSyslog = (initial && initial.syslog) || '';

		var linesEl = E('select', { 'class': 'cbi-input-select', 'style': 'width:auto;' }, [
			E('option', { 'value': '100' }, '100'),
			E('option', { 'value': '150', 'selected': true }, '150'),
			E('option', { 'value': '300' }, '300'),
			E('option', { 'value': '500' }, '500')
		]);

		var filterEl = E('input', {
			'type': 'text',
			'class': 'cbi-input-text',
			'placeholder': _('Filter keyword...'),
			'style': 'min-width:220px;'
		});

		var preStyle = 'max-height:320px;overflow:auto;padding:10px;border:1px solid rgba(128,128,128,0.25);border-radius:3px;font-family:monospace;font-size:12px;line-height:1.45;white-space:pre-wrap;word-break:break-all;';
		var servicePre = E('pre', { 'style': preStyle }, rawService);
		var syslogPre = E('pre', { 'style': preStyle }, rawSyslog);

		function applyFilter() {
			var kw = (filterEl.value || '').trim();
			servicePre.textContent = filterText(rawService, kw);
			syslogPre.textContent = filterText(rawSyslog, kw);
		}

		function reloadLogs() {
			return callGetLogs(parseInt(linesEl.value, 10) || 150).then(function(res) {
				rawService = (res && res.service_log) || '';
				rawSyslog = (res && res.syslog) || '';
				applyFilter();
			});
		}

		filterEl.addEventListener('input', applyFilter);
		linesEl.addEventListener('change', reloadLogs);

		var refreshBtn = E('button', {
			'class': 'cbi-button cbi-button-action',
			'style': 'display:inline-flex;align-items:center;gap:6px;',
			'click': reloadLogs
		}, [
			icons.render('refresh', 14),
			E('span', {}, _('Refresh'))
		]);

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', { 'style': 'display:flex;align-items:center;gap:8px;' }, [
				icons.render('terminal', 20),
				E('span', {}, _('Accelerator Logs'))
			]),
			E('div', { 'class': 'cbi-section' }, [
				E('div', { 'style': 'display:flex;flex-wrap:wrap;align-items:center;gap:10px;margin-bottom:12px;' }, [
					E('label', {}, _('Lines:')),
					linesEl,
					filterEl,
					refreshBtn
				]),
				E('h3', {}, _('Watchdog & Core Output')),
				servicePre,
				E('h3', { 'style': 'margin-top:16px;' }, _('Filtered System Log (logread)')),
				syslogPre
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
