'use strict';
'require view';
'require dom';
'require poll';
'require radxa.common as radxa';

var PALETTE = [ '#1f77b4', '#d62728', '#2ca02c', '#ff7f0e', '#9467bd', '#17becf' ];

function charts(series) {
	var temps = [], ports = [];

	series.forEach(function(name) {
		var m = name.match(/^(temp|rx)\.(.+)$/);
		if (m && m[1] == 'temp')
			temps.push([ name, { cpu: _('CPU'), ethernet: _('2.5G Ethernet') }[m[2]] || m[2] ]);
		else if (m)
			ports.push(m[2]);
	});

	return [
		{ title: _('Temperature (°C)'), lines: temps, opts: { digits: 1 } },
		{ title: _('CPU and memory (%)'), lines: [ [ 'cpu', _('CPU') ], [ 'mem', _('Memory') ] ], opts: { min: 0, max: 100 } },
		{ title: _('Fan speed level'), lines: [ [ 'fan', _('Level') ] ], opts: { min: 0, max: 6, ticks: 6 } }
	].concat(ports.sort().map(function(p) {
		return {
			title: _('Traffic on %s').format(p),
			lines: [ [ 'rx.' + p, _('Received') ], [ 'tx.' + p, _('Sent') ] ],
			opts: { min: 0, span: 1024, format: function(v) { return radxa.byteRate(v); } }
		};
	}));
}

function renderCharts(data) {
	if (!data || !data.points)
		return [ radxa.notices(null) ];

	var nodes = [];

	charts(data.series).forEach(function(c) {
		var lines = c.lines.map(function(l, i) {
			return { index: data.series.indexOf(l[0]) + 1, label: l[1], color: PALETTE[i % PALETTE.length] };
		}).filter(function(l) { return l.index > 0; });

		c.opts.step = data.step;
		var chart = lines.length ? radxa.chart(data.points, lines, c.opts) : null;
		if (!chart)
			return;

		nodes.push(E('div', { 'style': 'margin-bottom:1.2em' }, [
			E('div', { 'style': 'font-weight:bold' }, [ c.title ]),
			chart,
			E('div', { 'style': 'font-size:.9em' }, lines.map(function(l) {
				return E('span', { 'style': 'margin-right:1em;white-space:nowrap' }, [
					E('span', { 'style': 'display:inline-block;width:.8em;height:.8em;margin-right:.3em;background:' + l.color }),
					l.label
				]);
			}))
		]));
	});

	return nodes.length ? nodes : [ E('p', {}, [ _('Not enough data yet. One point is stored per minute.') ]) ];
}

return view.extend({
	load: function() {
		return radxa.history(6);
	},

	render: function(data) {
		var box = E('div', {}, renderCharts(data));
		var range = E('select', { 'class': 'cbi-input-select' }, [
			E('option', { 'value': '1' }, [ _('1 hour') ]),
			E('option', { 'value': '6', 'selected': 'selected' }, [ _('6 hours') ]),
			E('option', { 'value': '24' }, [ _('24 hours') ]),
			E('option', { 'value': '0' }, [ _('Everything stored') ])
		]);
		var refresh = function() {
			return radxa.history(+range.value).then(function(d) {
				dom.content(box, renderCharts(d));
			});
		};

		range.addEventListener('change', refresh);
		poll.add(refresh, 30);

		return E('div', {}, [
			E('h2', {}, [ _('History') ]),
			E('div', { 'class': 'cbi-section' }, [
				E('p', {}, [ E('label', {}, [ _('Show') + ' ', range ]) ]),
				box,
				E('p', { 'class': 'cbi-section-descr' }, [ _('Kept in RAM only and cleared by a reboot. The length is set on the Controls page.') ])
			])
		]);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
