'use strict';
'require view';
'require radxa.common as radxa';

function linkCell(n) {
	if (!n.up)
		return radxa.mark(_('down'), null);

	var speed = [ radxa.linkSpeed(n.speed), n.duplex ].filter(Boolean).join(' ');
	var nodes = [ radxa.mark(speed || _('up'), 'ok') ];

	if (n.partner_limits)
		nodes.push(E('div', { 'style': 'font-size:.9em' }, [
			_('The other end offers at most %s; this port supports %s. Check the switch port, cable or adapter.')
				.format(radxa.linkSpeed(n.partner_max), radxa.linkSpeed(n.port_max))
		]));

	return E('div', {}, nodes);
}

function counters(total, rate) {
	return '%s (%s)'.format(radxa.bytes(total) || '—', radxa.byteRate(rate) || '—');
}

function renderNet(st) {
	return radxa.table([ _('Port'), _('Link'), _('Best common speed'), _('Received'), _('Sent'), _('Errors'), _('Driver'), _('MAC address') ],
		st.net.map(function(n) {
			return [ n.name + ' (' + ({ ethernet: 'Ethernet', wifi: 'Wi‑Fi', wwan: _('mobile') }[n.kind] || n.kind) + ')',
				linkCell(n), radxa.linkSpeed(n.best_common), counters(n.rx, n.rx_rate), counters(n.tx, n.tx_rate),
				radxa.isNum(n.rx_errors) && radxa.isNum(n.tx_errors) ? n.rx_errors + n.tx_errors : null, n.driver, n.mac ];
		}));
}

function renderPcie(st) {
	return radxa.table([ _('Slot'), _('Device'), _('Link'), _('Slot / card maximum'), _('Driver') ], st.pcie.map(function(p) {
		if (p.empty)
			return [ p.label, _('Empty'), null, null, null ];

		var link = radxa.pcieLink(p.speed, p.width);

		return [ p.label || p.address, '%s (%s)'.format(p['class'] || '—', p.id),
			radxa.mark(p.below_max ? link + ' — ' + _('running below maximum') : link, p.below_max ? 'warn' : 'ok'),
			'%s / %s'.format(radxa.pcieLink(p.slot_max_speed, p.slot_max_width) || '—',
				radxa.pcieLink(p.max_speed, p.max_width) || '—'),
			p.driver ];
	}));
}

function deviceName(d) {
	return [ d.manufacturer, d.product ].filter(Boolean).join(' ') || d.id;
}

function renderUsbPorts(st) {
	if (!st.usb.ports.length)
		return E('p', {}, [ _('There is no port map for this board. See the USB devices below.') ]);

	return radxa.table([ _('Port'), _('Device'), _('Speed') ], st.usb.ports.map(function(p) {
		var devices = st.usb.devices.filter(function(d) { return p.devices.indexOf(d.name) >= 0; });

		return [ p.label, devices.length ? devices.map(deviceName).join(', ') : _('Empty'),
			devices.map(function(d) { return radxa.linkSpeed(d.speed) || '—'; }).join(', ') ];
	}).concat(st.usb.unavailable.map(function(p) {
		return [ p.label, _('Not available in this kernel'), null ];
	})));
}

function renderUsbTree(st) {
	var rows = [];

	function add(d, depth) {
		var drivers = [];
		d.interfaces.forEach(function(i) {
			var name = i.driver || _('no driver');
			if (drivers.indexOf(name) < 0)
				drivers.push(name);
		});

		rows.push([
			E('div', { 'style': 'padding-left:%dem'.format(depth * 1.2) }, [ (depth ? '└ ' : '') + deviceName(d) ]),
			d.label || String(d.key).replace(/:$/, ''), d.id, radxa.linkSpeed(d.speed), drivers.join(', '), d.max_power
		]);

		st.usb.devices.forEach(function(child) {
			if (child.parent == d.name)
				add(child, depth + 1);
		});
	}

	st.usb.devices.forEach(function(d) {
		if (d.parent == null)
			add(d, 0);
	});

	return radxa.table([ _('Device'), _('Port'), _('ID'), _('Speed'), _('Drivers'), _('Max. power') ], rows);
}

return view.extend({
	load: function() {
		return radxa.status();
	},

	render: function(st) {
		return radxa.page(_('Ports'), st, [
			{ title: _('Network'), render: renderNet },
			{ title: _('PCIe'), render: renderPcie },
			{ title: _('USB ports'), render: renderUsbPorts },
			{ title: _('USB devices'), render: renderUsbTree }
		]);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
