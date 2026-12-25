'use strict';
'require baseclass';
'require dom';
'require poll';
'require rpc';

var NS = 'http://www.w3.org/2000/svg';
var POLL_SECONDS = 5;

var COLORS = { ok: '#2e9e44', warn: '#e69500', bad: '#d93025' };

var callStatus = rpc.declare({ object: 'radxa', method: 'status', reject: true });
var callHistory = rpc.declare({ object: 'radxa', method: 'history', params: [ 'hours' ], reject: true });

function isNum(v) {
	return typeof(v) == 'number' && isFinite(v);
}

// Every text is passed as an array item: LuCI's E() turns those into text nodes,
// while a plain string would be parsed as HTML. USB and drive names are untrusted.
function text(v) {
	return [ (v == null || v === '') ? '—' : String(v) ];
}

function fmt(v, digits, unit) {
	return isNum(v) ? v.toFixed(digits) + (unit ? ' ' + unit : '') : null;
}

function scaled(v, base, units, digits) {
	if (!isNum(v))
		return null;

	var i = 0;
	while (v >= base && i < units.length - 1) {
		v /= base;
		i++;
	}

	return v.toFixed(i ? digits : 0) + ' ' + units[i];
}

function pad2(n) {
	return (n < 10 ? '0' : '') + n;
}

function hhmm(ts) {
	var d = new Date(ts * 1000);

	return pad2(d.getHours()) + ':' + pad2(d.getMinutes());
}

function svg(tag, attrs, children) {
	var node = document.createElementNS(NS, tag);

	for (var k in attrs)
		if (attrs[k] != null)
			node.setAttribute(k, attrs[k]);

	(children || []).forEach(function(child) {
		node.appendChild(typeof(child) == 'string' ? document.createTextNode(child) : child);
	});

	return node;
}

return baseclass.extend({
	COLORS: COLORS,

	isNum: isNum,
	text: text,
	fmt: fmt,
	svg: svg,

	status: function() {
		return L.resolveDefault(callStatus(), null).then(function(st) {
			return st && st.time ? st : null;
		});
	},

	history: function(hours) {
		return L.resolveDefault(callHistory(hours), null);
	},

	bytes: function(v) {
		return scaled(v, 1024, [ 'B', 'KiB', 'MiB', 'GiB', 'TiB' ], 1);
	},

	// Disk sizes as printed on the drive.
	capacity: function(v) {
		return scaled(v, 1000, [ 'B', 'kB', 'MB', 'GB', 'TB' ], 1);
	},

	byteRate: function(v) {
		var s = this.bytes(v);

		return s && s + '/s';
	},

	celsius: function(v) {
		return fmt(v, 1, '°C');
	},

	mhz: function(khz) {
		return isNum(khz) ? fmt(khz / 1000, 0, 'MHz') : null;
	},

	linkSpeed: function(mbps) {
		if (!isNum(mbps))
			return null;

		return mbps >= 1000 ? (mbps / 1000) + ' Gb/s' : mbps + ' Mb/s';
	},

	pcieLink: function(speed, width) {
		var m = String(speed || '').match(/^([0-9.]+) GT/);
		var gen = m && { '2.5': 1, '5.0': 2, '8.0': 3, '16.0': 4, '32.0': 5 }[m[1]];

		if (!m || !width)
			return null;

		return (gen ? 'PCIe %d.0'.format(gen) : m[1] + ' GT/s') + ' ×' + width;
	},

	duration: function(s) {
		if (!isNum(s))
			return null;

		var d = Math.floor(s / 86400), h = Math.floor(s / 3600) % 24, m = Math.floor(s / 60) % 60;

		return (d ? d + 'd ' : '') + h + 'h ' + m + 'm';
	},

	level: function(v, warn, bad) {
		if (!isNum(v))
			return null;

		return isNum(bad) && v >= bad ? 'bad' : isNum(warn) && v >= warn ? 'warn' : 'ok';
	},

	// Coloured text; state is 'ok', 'warn', 'bad' or null.
	mark: function(v, state) {
		if (v == null)
			return E('span', {}, [ '—' ]);

		return state ? E('strong', { 'style': 'color:' + COLORS[state] }, text(v)) : E('span', {}, text(v));
	},

	// rows: arrays of texts or nodes
	table: function(titles, rows) {
		if (!rows.length)
			return E('p', {}, [ E('em', {}, [ _('None') ]) ]);

		return E('div', { 'style': 'overflow-x:auto' }, [
			E('table', { 'class': 'table' }, [
				E('tr', { 'class': 'tr table-titles' }, titles.map(function(t) {
					return E('th', { 'class': 'th' }, [ t ]);
				}))
			].concat(rows.map(function(cells) {
				return E('tr', { 'class': 'tr' }, cells.map(function(c, i) {
					return E('td', { 'class': 'td', 'data-title': titles[i] }, dom.elem(c) ? [ c ] : text(c));
				}));
			})))
		]);
	},

	// pairs: [ [ label, text or node ], … ]
	facts: function(pairs) {
		return E('table', { 'class': 'table' }, pairs.map(function(p) {
			return E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left', 'width': '33%' }, [ p[0] ]),
				E('td', { 'class': 'td left' }, dom.elem(p[1]) ? [ p[1] ] : text(p[1]))
			]);
		}));
	},

	notices: function(st) {
		if (!st)
			return E('div', { 'class': 'alert-message warning' }, [
				_('The Radxa service is not running.') + ' ',
				E('a', { 'href': L.url('admin/status/radxa/controls') }, [ _('Open controls') ])
			]);

		var list = (st.alarms || []).concat(st.errors || []);

		return list.length
			? E('div', { 'class': 'alert-message warning' }, list.map(function(m) { return E('div', {}, [ m ]); }))
			: E('span');
	},

	// Page that refreshes itself. sections: [ { title, render(st), collapsed } ]
	page: function(title, st, sections) {
		var self = this, notice = E('div', {}, [ this.notices(st) ]);
		var boxes = sections.map(function(s) {
			return E('div', {}, st ? [ s.render(st) ] : []);
		});

		poll.add(function() {
			return self.status().then(function(now) {
				dom.content(notice, [ self.notices(now) ]);
				if (now)
					sections.forEach(function(s, i) { dom.content(boxes[i], [ s.render(now) ]); });
			});
		}, POLL_SECONDS);

		return E('div', {}, [ E('h2', {}, [ title ]), notice ].concat(sections.map(function(s, i) {
			if (s.collapsed)
				return E('div', { 'class': 'cbi-section' }, [
					E('details', {}, [
						E('summary', { 'style': 'cursor:pointer;font-weight:bold;margin:.5em 0' }, [ s.title ]),
						boxes[i]
					])
				]);

			return E('div', { 'class': 'cbi-section' }, (s.title ? [ E('h3', {}, [ s.title ]) ] : []).concat([ boxes[i] ]));
		})));
	},

	// lines: [ { label, color, index } ] with index into each point
	// opts: { step, digits, min, max, ticks, span, format }
	chart: function(points, lines, opts) {
		var W = Math.max(320, Math.min(800, window.innerWidth - 60)), H = 200;
		var X0 = 68, X1 = W - 10, Y0 = 10, Y1 = 170;
		var lo = null, hi = null, count = 0;

		points.forEach(function(p) {
			lines.forEach(function(l) {
				var v = p[l.index];
				if (!isNum(v))
					return;
				count++;
				lo = lo == null ? v : Math.min(lo, v);
				hi = hi == null ? v : Math.max(hi, v);
			});
		});

		if (points.length < 2 || count < 2)
			return null;

		var t0 = points[0][0], t1 = points[points.length - 1][0];
		var margin = (hi - lo) * 0.1;
		lo = isNum(opts.min) ? opts.min : lo - margin;
		hi = isNum(opts.max) ? opts.max : hi + margin;
		if (hi - lo < (opts.span || 1))
			hi = lo + (opts.span || 1);

		var sx = function(t) { return X0 + (t - t0) / (t1 - t0) * (X1 - X0); };
		var sy = function(v) { return Y1 - (v - lo) / (hi - lo) * (Y1 - Y0); };
		var label = function(x, y, anchor, s) {
			return svg('text', { x: x.toFixed(1), y: y.toFixed(1), 'font-size': 10, 'text-anchor': anchor,
				fill: 'currentColor', opacity: 0.7 }, [ s ]);
		};
		var nodes = [];

		for (var g = 0, ticks = opts.ticks || 4; g <= ticks; g++) {
			var gv = lo + (hi - lo) * g / ticks, gy = sy(gv);
			nodes.push(svg('line', { x1: X0, x2: X1, y1: gy.toFixed(1), y2: gy.toFixed(1),
				stroke: 'currentColor', opacity: 0.3, 'stroke-width': 0.5 }));
			nodes.push(label(X0 - 4, gy + 3, 'end', opts.format ? opts.format(gv) : gv.toFixed(opts.digits || 0)));
		}

		[ [ t0, 'start' ], [ (t0 + t1) / 2, 'middle' ], [ t1, 'end' ] ].forEach(function(x) {
			nodes.push(label(sx(x[0]), 186, x[1], hhmm(x[0])));
		});

		lines.forEach(function(l) {
			var seg = [], last = null;
			var flush = function() {
				if (seg.length > 1)
					nodes.push(svg('polyline', { fill: 'none', stroke: l.color, 'stroke-width': 1.5, points: seg.join(' ') }));
				else if (seg.length == 1)
					nodes.push(svg('circle', { r: 1.5, fill: l.color, cx: seg[0].split(',')[0], cy: seg[0].split(',')[1] }));
				seg = [];
			};

			points.forEach(function(p) {
				// Break the line while the service was stopped.
				if (!isNum(p[l.index]) || (last != null && p[0] - last > 3 * opts.step))
					flush();
				if (isNum(p[l.index])) {
					seg.push(sx(p[0]).toFixed(1) + ',' + sy(p[l.index]).toFixed(1));
					last = p[0];
				}
			});
			flush();
		});

		return svg('svg', { viewBox: '0 0 ' + W + ' ' + H, width: '100%', style: 'max-width:800px;display:block' }, nodes);
	}
});
