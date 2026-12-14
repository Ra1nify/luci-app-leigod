'use strict';
'require baseclass';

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
	]
};

return baseclass.extend({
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
		var color = ok ? '#15803d' : (warn ? '#b45309' : '#b91c1c');
		var bg = ok ? 'rgba(21,128,61,0.10)' : (warn ? 'rgba(180,83,9,0.12)' : 'rgba(185,28,28,0.10)');
		var iconName = ok ? 'check' : (warn ? 'warn' : 'error');
		return E('span', {
			style: 'display:inline-flex;align-items:center;gap:5px;padding:2px 8px;border-radius:3px;font-size:12px;font-weight:600;color:' + color + ';background:' + bg + ';'
		}, [
			this.render(iconName, 13),
			E('span', {}, label)
		]);
	}
});
