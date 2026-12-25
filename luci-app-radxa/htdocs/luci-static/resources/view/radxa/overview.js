'use strict';
'require view';
'require radxa.common as radxa';

function find(list, pred) {
	return (list || []).filter(pred)[0] || null;
}

function shorten(s, max) {
	return s.length > max ? s.substring(0, max - 1) + '…' : s;
}

function zoneName(type) {
	return {
		'package-thermal': _('SoC package'),
		'bigcore0-thermal': _('Big cores 4–5'),
		'bigcore2-thermal': _('Big cores 6–7'),
		'littlecore-thermal': _('Little cores 0–3'),
		'center-thermal': _('SoC centre'),
		'gpu-thermal': _('GPU'),
		'npu-thermal': _('NPU')
	}[type] || type;
}

function hottest(st) {
	var temps = st.temps.zones.map(function(z) { return z.temp; }).filter(radxa.isNum);

	return temps.length ? Math.max.apply(null, temps) : null;
}

function tempLevel(v, limit) {
	return limit ? radxa.level(v, limit - 10, limit) : radxa.isNum(v) ? 'ok' : null;
}

function fanMode(fan) {
	if (fan.handover)
		return _('kernel (80 °C reached)');

	return { auto: _('automatic'), curve: _('custom curve'), manual: _('manual') }[fan.mode];
}

function tile(title, value, state, detail) {
	return E('div', { 'style': 'border:1px solid var(--border-color-medium, currentColor);border-radius:6px;padding:.6em .8em;min-width:0' }, [
		E('div', { 'style': 'opacity:.75' }, [ title ]),
		E('div', { 'style': 'font-size:1.5em;line-height:1.5' }, [ radxa.mark(value, state) ]),
		E('div', { 'style': 'font-size:.9em;opacity:.75;overflow-wrap:anywhere' }, radxa.text(detail))
	]);
}

function renderTiles(st) {
	var sys = st.system, mem = sys.memory || {}, fan = st.fan, temp = hottest(st);

	return E('div', { 'style': 'display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:.7em' }, [
		tile(_('Temperature'), radxa.celsius(temp), tempLevel(temp, st.limits.cpu_temp), _('Hottest SoC sensor')),
		tile(_('Fan'), fan ? _('Level %d of %d').format(fan.level, fan.max_level) : null, null,
			fan ? '%s, %s'.format(fanMode(fan), radxa.isNum(fan.pwm_percent) ? 'PWM ' + fan.pwm_percent + ' %' : '—') : _('No PWM fan')),
		tile(_('CPU'), radxa.fmt(sys.cpu_percent, 1, '%'), null, _('Load') + ' ' + (sys.load || []).join(' ')),
		tile(_('Memory'), radxa.fmt(mem.percent, 1, '%'), null,
			_('%s of %s free').format(radxa.bytes(mem.available) || '—', radxa.bytes(mem.total) || '—'))
	]);
}

// Board diagram ------------------------------------------------------------

function usbPort(st, id) {
	var port = find(st.usb.ports, function(p) { return p.id == id; });
	var name = port && port.devices[0];
	var dev = name && find(st.usb.devices, function(d) { return d.name == name; });

	return dev
		? { state: 'ok', text: radxa.linkSpeed(dev.speed) || '', title: dev.product || dev.id }
		: { state: null, text: _('Empty') };
}

function slot(st, label) {
	var card = find(st.pcie, function(p) { return p.label == label && !p.empty; });
	if (!card)
		return { state: null, text: _('Empty') };

	var drive = find(st.storage.nvme, function(n) { return n.address == card.address; });
	var composite = drive && drive.temps[0];
	var parts = [ drive ? drive.model : card.id, radxa.pcieLink(card.speed, card.width) ];
	if (composite)
		parts.push(radxa.celsius(composite.temp));

	var state = composite ? tempLevel(composite.temp, st.limits.nvme_temp) : 'ok';

	return { state: card.below_max && state == 'ok' ? 'warn' : state || 'ok', text: parts.filter(Boolean).join(' · ') };
}

function ethernet(st) {
	var port = find(st.net, function(n) { return n.driver == 'r8169'; });

	if (!port || !port.up)
		return { state: null, text: _('No link') };

	return { state: port.partner_limits ? 'warn' : 'ok', text: radxa.linkSpeed(port.speed) || _('Up') };
}

function wifi(st) {
	var card = find(st.pcie, function(p) { return p.label == 'Onboard Wi‑Fi' && !p.empty; });
	var port = find(st.net, function(n) { return n.kind == 'wifi' && n.up; });

	return card ? { state: port ? 'ok' : null, text: port ? port.name : _('Off') } : { state: null, text: _('Not found') };
}

function renderDiagram(st) {
	if (!st.board.mapped)
		return E('p', {}, [ _('There is no port map for this board. The Ports page lists everything by controller.') ]);

	var temp = hottest(st), modem = usbPort(st, 'm2b'), sd = st.storage.disks.filter(function(d) { return /^mmcblk/.test(d.name); });
	var boxes = [
		[ 14, 16, 58, 44, 'ports', 'USB-C', { state: null, text: _('No data'), title: _('Not available in this kernel') } ],
		[ 76, 16, 58, 44, 'ports', '2.5G LAN', ethernet(st) ],
		[ 138, 16, 58, 44, 'ports', 'USB3 A', usbPort(st, 'usb3a') ],
		[ 200, 16, 58, 44, 'ports', 'USB3 B', usbPort(st, 'usb3b') ],
		[ 262, 16, 58, 44, 'ports', 'USB2 1', usbPort(st, 'usb2_1') ],
		[ 324, 16, 62, 44, 'ports', 'USB2 2', usbPort(st, 'usb2_2') ],
		[ 14, 74, 120, 50, 'history', 'RK3588', { state: tempLevel(temp, st.limits.cpu_temp), text: radxa.celsius(temp) || '—' } ],
		[ 140, 74, 120, 50, 'controls', _('Fan'), st.fan
			? { state: 'ok', text: _('Level %d of %d').format(st.fan.level, st.fan.max_level) }
			: { state: null, text: _('Not found') } ],
		[ 266, 74, 120, 50, 'ports', 'Wi‑Fi', wifi(st) ],
		[ 14, 138, 372, 42, 'storage', 'M.2 M-key 1', slot(st, 'M.2 M-key 1') ],
		[ 14, 186, 372, 42, 'storage', 'M.2 M-key 2', slot(st, 'M.2 M-key 2') ],
		[ 14, 234, 372, 42, 'ports', _('M.2 B-key (modem)'),
			{ state: modem.state, text: modem.title ? modem.title + ' · ' + modem.text : modem.text } ],
		[ 14, 282, 372, 42, 'storage', 'SD / eMMC', sd.length
			? { state: 'ok', text: sd.map(function(d) { return d.type + ' ' + radxa.capacity(d.size); }).join(', ') }
			: { state: null, text: _('Empty') } ]
	];

	return E('div', {}, [
		radxa.svg('svg', { viewBox: '0 0 400 340', width: '100%', style: 'max-width:560px;display:block', role: 'img',
			'aria-label': _('Board diagram') }, [
			radxa.svg('rect', { x: 4, y: 4, width: 392, height: 332, rx: 8, fill: 'none', stroke: 'currentColor', opacity: 0.4 })
		].concat(boxes.map(function(b) {
			var x = b[0], y = b[1], w = b[2], h = b[3], s = b[6], color = radxa.COLORS[s.state];

			return radxa.svg('a', { href: L.url('admin/status/radxa', b[4]), style: 'color:inherit' }, [
				radxa.svg('title', {}, [ b[5] + ': ' + (s.title || s.text) ]),
				radxa.svg('rect', { x: x, y: y, width: w, height: h, rx: 4, fill: color || 'currentColor',
					'fill-opacity': color ? 0.15 : 0.04, stroke: color || 'currentColor', 'stroke-opacity': color ? 1 : 0.4 }),
				radxa.svg('text', { x: x + w / 2, y: y + h / 2 - 3, 'font-size': 11, 'font-weight': 'bold',
					'text-anchor': 'middle', fill: 'currentColor' }, [ b[5] ]),
				radxa.svg('text', { x: x + w / 2, y: y + h / 2 + 11, 'font-size': 10,
					'text-anchor': 'middle', fill: 'currentColor' }, [ shorten(s.text, Math.floor(w / 5.6)) ])
			]);
		}))),
		E('p', { 'class': 'cbi-section-descr' }, [
			_('Not to scale. Green: in use. Amber: slower than possible, or close to its temperature limit. Grey: empty or off.')
		])
	]);
}

// Tables -------------------------------------------------------------------

function renderTemps(st) {
	var rows = st.temps.zones.map(function(z) {
		return [ zoneName(z.type), radxa.mark(radxa.celsius(z.temp), tempLevel(z.temp, st.limits.cpu_temp)),
			z.trips.map(function(t) { return '%s %s'.format(radxa.celsius(t.temp) || '—', t.type); }).join(', ') ];
	}).concat(st.temps.sensors.map(function(s) {
		return [ s.label + (s.sensor ? ' (' + s.sensor + ')' : ''),
			radxa.mark(radxa.celsius(s.temp), s.drive ? tempLevel(s.temp, st.limits.nvme_temp) : null),
			s.max ? _('%s maximum').format(radxa.celsius(s.max)) : null ];
	}));

	return radxa.table([ _('Sensor'), _('Temperature'), _('Limits') ], rows);
}

function renderCpu(st) {
	return radxa.table([ _('Cores'), _('Usage'), _('Frequency'), _('Range'), _('Governor') ], st.system.policies.map(function(p) {
		return [ p.cpus.join(', '),
			p.cpus.map(function(c) { return radxa.fmt(st.system.cores[c], 0, '%') || '—'; }).join(', '),
			radxa.mhz(p.cur),
			'%s – %s'.format(radxa.mhz(p.min) || '—', radxa.mhz(p.max) || '—'),
			p.governor ];
	}));
}

function renderPower(st) {
	return radxa.table([ _('Rail'), _('State'), _('Voltage'), _('Users') ], st.power.map(function(r) {
		return [ r.name, r.state, radxa.isNum(r.microvolts) ? radxa.fmt(r.microvolts / 1e6, 3, 'V') : null, r.users ];
	}));
}

function renderLeds(st) {
	return radxa.table([ _('LED'), _('Trigger'), _('Brightness') ], st.leds.map(function(l) {
		return [ l.name, l.trigger, l.brightness == null ? null : l.brightness + ' / ' + l.max ];
	}));
}

function renderSystem(st) {
	var rtc = st.misc.rtc;

	return radxa.facts([
		[ _('Model'), st.board.model ],
		[ _('Kernel'), st.system.kernel ],
		[ _('Uptime'), radxa.duration(st.system.uptime) ],
		[ _('Real-time clock'), rtc ? '%s: %s %s UTC'.format(rtc.name, rtc.date, rtc.time) : null ],
		[ _('Watchdog'), st.misc.watchdog ? _('present') : _('not found') ]
	]);
}

return view.extend({
	load: function() {
		return radxa.status();
	},

	render: function(st) {
		return radxa.page(_('Radxa'), st, [
			{ title: null, render: renderTiles },
			{ title: _('Board'), render: renderDiagram },
			{ title: _('Temperatures'), render: renderTemps },
			{ title: _('CPU'), render: renderCpu },
			{ title: _('System'), render: renderSystem },
			{ title: _('Power rails'), render: renderPower, collapsed: true },
			{ title: _('LEDs'), render: renderLeds, collapsed: true }
		]);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
