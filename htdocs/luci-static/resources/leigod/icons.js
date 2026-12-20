'use strict';
'require baseclass';
'require ui';

var SVG_NS = 'http://www.w3.org/2000/svg';

var PATHS = {
	play: [
		['polygon', { points: '6 4 20 12 6 20 6 4' }]
	],
	stop: [
		['rect', { x: '5', y: '5', width: '14', height: '14', rx: '2' }]
	],
	refresh: [
		['path', { d: 'M21 12a9 9 0 1 1-2.64-6.36' }],
		['polyline', { points: '21 3 21 9 15 9' }]
	],
	check: [
		['circle', { cx: '12', cy: '12', r: '9' }],
		['polyline', { points: '8.5 12.5 11 15 15.5 9.5' }]
	],
	warn: [
		['path', { d: 'M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z' }],
		['line', { x1: '12', y1: '9', x2: '12', y2: '13' }],
		['line', { x1: '12', y1: '17', x2: '12.01', y2: '17' }]
	],
	error: [
		['circle', { cx: '12', cy: '12', r: '9' }],
		['line', { x1: '15', y1: '9', x2: '9', y2: '15' }],
		['line', { x1: '9', y1: '9', x2: '15', y2: '15' }]
	],
	shield: [
		['path', { d: 'M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z' }]
	],
	download: [
		['path', { d: 'M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4' }],
		['polyline', { points: '7 10 12 15 17 10' }],
		['line', { x1: '12', y1: '15', x2: '12', y2: '3' }]
	],
	trash: [
		['polyline', { points: '3 6 5 6 21 6' }],
		['path', { d: 'M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6' }],
		['path', { d: 'M10 11v6' }],
		['path', { d: 'M14 11v6' }]
	],
	broom: [
		['path', { d: 'M4 20h16' }],
		['path', { d: 'M12 4v8' }],
		['path', { d: 'M8 12h8l2 8H6l2-8z' }]
	],
	sliders: [
		['line', { x1: '4', y1: '6', x2: '20', y2: '6' }],
		['line', { x1: '4', y1: '12', x2: '20', y2: '12' }],
		['line', { x1: '4', y1: '18', x2: '20', y2: '18' }],
		['circle', { cx: '9', cy: '6', r: '2' }],
		['circle', { cx: '15', cy: '12', r: '2' }],
		['circle', { cx: '11', cy: '18', r: '2' }]
	],
	terminal: [
		['polyline', { points: '4 17 10 11 4 5' }],
		['line', { x1: '12', y1: '19', x2: '20', y2: '19' }]
	],
	cpu: [
		['rect', { x: '6', y: '6', width: '12', height: '12', rx: '2' }],
		['line', { x1: '9', y1: '2', x2: '9', y2: '6' }],
		['line', { x1: '15', y1: '2', x2: '15', y2: '6' }],
		['line', { x1: '9', y1: '18', x2: '9', y2: '22' }],
		['line', { x1: '15', y1: '18', x2: '15', y2: '22' }]
	],
	qrcode: [
		['rect', { x: '3', y: '3', width: '7', height: '7' }],
		['rect', { x: '14', y: '3', width: '7', height: '7' }],
		['rect', { x: '3', y: '14', width: '7', height: '7' }],
		['path', { d: 'M14 14h3v3h-3z' }],
		['path', { d: 'M17 17h4v4h-4z' }]
	],
	search: [
		['circle', { cx: '11', cy: '11', r: '7' }],
		['line', { x1: '21', y1: '21', x2: '16.65', y2: '16.65' }]
	],
	pause: [
		['rect', { x: '6', y: '4', width: '4', height: '16' }],
		['rect', { x: '14', y: '4', width: '4', height: '16' }]
	],
	logout: [
		['path', { d: 'M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4' }],
		['polyline', { points: '16 17 21 12 16 7' }],
		['line', { x1: '21', y1: '12', x2: '9', y2: '12' }]
	],
	info: [
		['circle', { cx: '12', cy: '12', r: '9' }],
		['line', { x1: '12', y1: '16', x2: '12', y2: '12' }],
		['line', { x1: '12', y1: '8', x2: '12.01', y2: '8' }]
	],
	copy: [
		['rect', { x: '9', y: '9', width: '13', height: '13', rx: '2' }],
		['path', { d: 'M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1' }]
	],
	external: [
		['path', { d: 'M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6' }],
		['polyline', { points: '15 3 21 3 21 9' }],
		['line', { x1: '10', y1: '14', x2: '21', y2: '3' }]
	]
};

function detectDarkTheme() {
	try {
		var c = window.getComputedStyle(document.body).color || '';
		var m = c.match(/(\d+),\s*(\d+),\s*(\d+)/);
		if (m) {
			var lum = 0.299 * Number(m[1]) + 0.587 * Number(m[2]) + 0.114 * Number(m[3]);
			return lum > 140;
		}
	} catch (e) {}
	return false;
}

return baseclass.extend({
	isDark: function() {
		if (typeof this._darkCached === 'boolean')
			return this._darkCached;
		this._darkCached = detectDarkTheme();
		return this._darkCached;
	},

	ensureStyle: function() {
		if (document.getElementById('lg-ui-style'))
			return;
		var dark = this.isDark();
		var vars = dark
			? '--lg-fg:#f1f5f9;--lg-muted:#94a3b8;--lg-card-bg:rgba(15,23,42,0.80);--lg-border:rgba(255,255,255,0.12);--lg-border-soft:rgba(255,255,255,0.07);--lg-thead:rgba(255,255,255,0.05);--lg-hover:rgba(255,255,255,0.05);--lg-subtle:rgba(255,255,255,0.05);--lg-input-bg:rgba(15,23,42,0.88);--lg-input-border:rgba(255,255,255,0.20);--lg-code-bg:rgba(255,255,255,0.10);--lg-pre-bg:rgba(2,6,23,0.82);--lg-pre-fg:#e2e8f0;'
			: '--lg-fg:#0f172a;--lg-muted:#64748b;--lg-card-bg:#ffffff;--lg-border:#e2e8f0;--lg-border-soft:#f1f5f9;--lg-thead:#f8fafc;--lg-hover:#f8fafc;--lg-subtle:#f8fafc;--lg-input-bg:#ffffff;--lg-input-border:#cbd5e1;--lg-code-bg:#f1f5f9;--lg-pre-bg:#0f172a;--lg-pre-fg:#e2e8f0;';

		var css = [
			'.lg-page{' + vars + 'max-width:1100px;margin:0 auto;padding:6px 4px 28px;color:var(--lg-fg);text-align:left;}',
			'.lg-header{display:flex;align-items:center;gap:10px;margin:0 0 4px 0;text-align:left;}',
			'h2.lg-title{margin:0 !important;padding:0 !important;text-align:left !important;color:var(--lg-fg) !important;font-size:20px;font-weight:600;letter-spacing:0 !important;line-height:1.3;}',
			'.lg-subtitle{margin:0 0 16px 0;padding:0;text-align:left !important;color:var(--lg-muted);font-size:13px;line-height:1.5;}',
			'.lg-card{background:var(--lg-card-bg);backdrop-filter:blur(14px);-webkit-backdrop-filter:blur(14px);border:1px solid var(--lg-border);border-radius:10px;padding:18px 20px;margin-bottom:16px;box-shadow:0 4px 18px rgba(0,0,0,0.14);color:var(--lg-fg);}',
			'.lg-card-head{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:10px;padding-bottom:11px;margin-bottom:12px;border-bottom:1px solid var(--lg-border);}',
			'h3.lg-card-title{margin:0 !important;padding:0 !important;text-align:left !important;color:var(--lg-fg) !important;font-size:15px;font-weight:600;letter-spacing:0 !important;line-height:1.35;}',
			'.lg-card-descr{margin:-2px 0 12px 0;text-align:left !important;color:var(--lg-muted);font-size:12.5px;line-height:1.45;}',
			'.lg-banner{display:flex;flex-wrap:wrap;align-items:center;gap:8px 16px;padding:10px 14px;border-radius:8px;background:var(--lg-subtle);border:1px solid var(--lg-border);margin-bottom:14px;font-size:13.5px;}',
			'.lg-actions{display:flex;flex-wrap:wrap;align-items:center;gap:8px;margin-bottom:14px;}',
			'.lg-actions-footer{display:flex;flex-wrap:wrap;align-items:center;gap:8px;margin-top:14px;padding-top:12px;border-top:1px solid var(--lg-border-soft);}',
			'.lg-toolbar{display:flex;flex-wrap:wrap;align-items:center;gap:8px;margin-bottom:12px;}',
			'.lg-form-row{display:grid;grid-template-columns:168px minmax(0,1fr);gap:6px 16px;align-items:center;padding:10px 0;border-bottom:1px solid var(--lg-border-soft);}',
			'.lg-form-row:last-child{border-bottom:none;}',
			'.lg-form-label{font-size:13px;font-weight:600;color:var(--lg-fg);text-align:left;line-height:1.4;}',
			'.lg-form-ctrl{min-width:0;display:flex;flex-direction:column;gap:5px;}',
			'.lg-ctrl-line{display:flex;flex-wrap:wrap;align-items:center;gap:8px;}',
			'.lg-help{font-size:12px;color:var(--lg-muted);line-height:1.4;text-align:left;}',
			'.lg-table-wrap{width:100%;overflow-x:auto;}',
			'table.lg-table{width:100%;border-collapse:collapse;table-layout:auto;margin:0;border-spacing:0;}',
			'.lg-table th{text-align:left !important;padding:9px 12px;font-size:12px;font-weight:600;color:var(--lg-muted);background:var(--lg-thead);border-bottom:1px solid var(--lg-border);white-space:nowrap;}',
			'.lg-table td{text-align:left !important;padding:9px 12px;font-size:13px;color:var(--lg-fg);border-bottom:1px solid var(--lg-border-soft);vertical-align:middle;}',
			'.lg-table tbody tr:last-child td{border-bottom:none;}',
			'.lg-table tbody tr:hover td{background:var(--lg-hover);}',
			'.lg-table .lg-col-check{width:56px;text-align:center !important;padding-left:8px;padding-right:8px;}',
			'.lg-table.lg-kv td:first-child{width:200px;font-weight:600;color:var(--lg-muted);white-space:nowrap;}',
			'.lg-table.lg-kv td:last-child{text-align:left !important;}',
			'.lg-page details.lg-details{margin-top:10px;}',
			'.lg-page details.lg-details>summary{cursor:pointer;color:var(--lg-muted);font-size:12.5px;padding:4px 0;}',
			'.lg-page select,.lg-page input[type="text"],.lg-page input[type="password"]{min-height:34px;padding:5px 10px;border-radius:6px;border:1px solid var(--lg-input-border);background:var(--lg-input-bg);color:var(--lg-fg);font-size:13px;box-sizing:border-box;}',
			'.lg-page input[type="checkbox"]{width:16px;height:16px;cursor:pointer;vertical-align:middle;margin:0;}',
			'.lg-page .cbi-button{min-height:32px;padding:5px 12px;border-radius:6px;font-size:13px;display:inline-flex;align-items:center;gap:6px;line-height:1.2;cursor:pointer;}',
			'.lg-page .lg-mini-btn{min-height:26px;padding:2px 9px;font-size:12px;border-radius:5px;}',
			'.lg-page code{padding:2px 6px;border-radius:4px;background:var(--lg-code-bg);color:var(--lg-fg);font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:12.5px;}',
			'.lg-page a{color:#38bdf8;text-decoration:none;}',
			'.lg-page a:hover{text-decoration:underline;}',
			'.lg-pre{max-height:320px;overflow:auto;padding:12px;border-radius:8px;border:1px solid var(--lg-border);background:var(--lg-pre-bg);color:var(--lg-pre-fg);font-family:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;font-size:12px;line-height:1.5;white-space:pre-wrap;word-break:break-all;margin:0;text-align:left;}',
			'@media (max-width:720px){.lg-form-row{grid-template-columns:1fr;gap:6px;}.lg-table.lg-kv td:first-child{width:130px;white-space:normal;}}'
		].join('\n');

		var styleEl = document.createElement('style');
		styleEl.id = 'lg-ui-style';
		styleEl.textContent = css;
		document.head.appendChild(styleEl);
	},

	render: function(name, size, extraStyle) {
		var s = size || 15;
		var svg = document.createElementNS(SVG_NS, 'svg');
		svg.setAttribute('width', String(s));
		svg.setAttribute('height', String(s));
		svg.setAttribute('viewBox', '0 0 24 24');
		svg.setAttribute('fill', 'none');
		svg.setAttribute('stroke', 'currentColor');
		svg.setAttribute('stroke-width', '2');
		svg.setAttribute('stroke-linecap', 'round');
		svg.setAttribute('stroke-linejoin', 'round');
		svg.setAttribute('aria-hidden', 'true');
		svg.style.cssText = 'display:inline-block;vertical-align:-2px;flex-shrink:0;' + (extraStyle || '');

		var shapes = PATHS[name] || PATHS.shield;
		for (var i = 0; i < shapes.length; i++) {
			var el = document.createElementNS(SVG_NS, shapes[i][0]);
			var attrs = shapes[i][1];
			for (var k in attrs) {
				if (Object.prototype.hasOwnProperty.call(attrs, k))
					el.setAttribute(k, attrs[k]);
			}
			svg.appendChild(el);
		}
		return svg;
	},

	badge: function(ok, label, warn) {
		var dark = this.isDark();
		var color, bg, bdr;
		if (dark) {
			color = ok ? '#4ade80' : (warn ? '#fbbf24' : '#f87171');
			bg = ok ? 'rgba(34,197,94,0.15)' : (warn ? 'rgba(245,158,11,0.16)' : 'rgba(239,68,68,0.16)');
			bdr = ok ? 'rgba(74,222,128,0.32)' : (warn ? 'rgba(251,191,36,0.32)' : 'rgba(248,113,113,0.32)');
		} else {
			color = ok ? '#15803d' : (warn ? '#b45309' : '#b91c1c');
			bg = ok ? 'rgba(21,128,61,0.10)' : (warn ? 'rgba(180,83,9,0.10)' : 'rgba(185,28,28,0.10)');
			bdr = ok ? 'rgba(21,128,61,0.22)' : (warn ? 'rgba(180,83,9,0.22)' : 'rgba(185,28,28,0.22)');
		}
		var iconName = ok ? 'check' : (warn ? 'warn' : 'error');
		return E('span', {
			style: 'display:inline-flex;align-items:center;gap:5px;padding:2px 9px;border-radius:5px;font-size:12px;font-weight:600;line-height:1.4;color:' + color + ';background:' + bg + ';border:1px solid ' + bdr + ';'
		}, [
			this.render(iconName, 13),
			E('span', {}, label)
		]);
	},

	btn: function(iconName, label, cls, handler, mini, disabled) {
		var attrs = {
			'class': 'cbi-button ' + cls + (mini ? ' lg-mini-btn' : ''),
			'click': handler
		};
		if (disabled) attrs['disabled'] = 'disabled';
		return E('button', attrs, [
			this.render(iconName, mini ? 12 : 14),
			E('span', {}, label)
		]);
	},

	tipBtn: function(label, modalTitle, buildBodyFn, mini) {
		var self = this;
		return this.btn('info', label || _('Tips'), 'cbi-button-neutral', function() {
			self.ensureStyle();
			var body = (typeof buildBodyFn === 'function') ? buildBodyFn() : buildBodyFn;
			ui.showModal(modalTitle || label || _('Details'), [
				E('div', { 'class': 'lg-page', 'style': 'padding:0;' }, Array.isArray(body) ? body : [body]),
				E('div', { 'style': 'display:flex;justify-content:flex-end;margin-top:14px;' }, [
					E('button', { 'class': 'cbi-button cbi-button-neutral', 'click': ui.hideModal }, _('Close'))
				])
			]);
		}, mini !== false);
	},

	checkbox: function(checked, onChange) {
		var cb = E('input', { 'type': 'checkbox' });
		cb.checked = !!checked;
		if (typeof onChange === 'function')
			cb.addEventListener('change', onChange);
		return cb;
	},

	select: function(options, selectedVal, onChange, extraAttrs) {
		var sel = E('select', extraAttrs || {});
		var want = (selectedVal !== undefined && selectedVal !== null) ? String(selectedVal) : '';
		(options || []).forEach(function(item) {
			var opt = E('option', { 'value': String(item.value) }, item.label);
			if (item.disabled) opt.disabled = true;
			opt.selected = (String(item.value) === want);
			sel.appendChild(opt);
		});
		if (typeof onChange === 'function')
			sel.addEventListener('change', onChange);
		return sel;
	},

	page: function(iconName, title, subtitle, children) {
		this.ensureStyle();
		var nodes = [
			E('div', { 'class': 'lg-header' }, [
				this.render(iconName, 21),
				E('h2', { 'class': 'lg-title' }, title)
			])
		];
		if (subtitle)
			nodes.push(E('div', { 'class': 'lg-subtitle' }, subtitle));
		return E('div', { 'class': 'lg-page' }, nodes.concat(children || []));
	},

	card: function(title, descr, children, headExtra) {
		var head = E('div', { 'class': 'lg-card-head' }, [
			E('h3', { 'class': 'lg-card-title' }, title),
			headExtra || ''
		]);
		var body = [head];
		if (descr)
			body.push(E('div', { 'class': 'lg-card-descr' }, descr));
		return E('div', { 'class': 'lg-card' }, body.concat(children || []));
	},

	kvTable: function(rows) {
		return E('div', { 'class': 'lg-table-wrap' }, [
			E('table', { 'class': 'lg-table lg-kv' }, [
				E('tbody', {}, rows || [])
			])
		]);
	},

	kvRow: function(label, valueNode) {
		return E('tr', {}, [
			E('td', {}, label),
			E('td', {}, valueNode)
		]);
	},

	formRow: function(label, controls, helpText) {
		var ctrlArr = Array.isArray(controls) ? controls : [controls];
		var inner = [
			E('div', { 'class': 'lg-ctrl-line' }, ctrlArr)
		];
		if (helpText)
			inner.push(E('div', { 'class': 'lg-help' }, helpText));
		return E('div', { 'class': 'lg-form-row' }, [
			E('div', { 'class': 'lg-form-label' }, label),
			E('div', { 'class': 'lg-form-ctrl' }, inner)
		]);
	}
});
