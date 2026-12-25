'use strict';
'require view';
'require form';
'require fs';
'require poll';
'require rpc';
'require uci';
'require ui';
'require radxa.common as radxa';

var DEFAULT_CURVE = [ '45:1', '55:2', '62:3', '68:4', '73:5', '78:6' ];

var callReboot = rpc.declare({ object: 'system', method: 'reboot', reject: true });

// The daemon checks again; this only gives the message before saving.
function curveError(list) {
	if (list.length < 2 || list.length > 6)
		return _('Enter 2 to 6 points.');

	var last = null;

	for (var i = 0; i < list.length; i++) {
		var m = String(list[i]).match(/^(\d\d):([0-6])$/);
		if (!m || +m[1] < 30 || +m[1] > 80)
			return _('Points look like 55:2, with 30–80 °C and level 0–6.');
		if (last && (+m[1] <= last[0] || +m[2] < last[1]))
			return _('Temperatures must rise and levels must not fall.');
		last = [ +m[1], +m[2] ];
	}

	return last[1] == 6 ? null : _('The last point must be level 6.');
}

function integer(min, max) {
	return 'and(uinteger,range(%d,%d))'.format(min, max);
}

function ping() {
	return ui.pingDevice(window.location.protocol.replace(':', ''));
}

// The answer can get lost when the network goes down: that is only an error while the board still answers.
function unlessGone(call) {
	return call.catch(function(e) {
		return ping().then(function() { throw e; }, function() {});
	});
}

function restart() {
	ui.showModal(_('Restarting…'), [
		E('p', { 'class': 'spinning' }, _('The page comes back when the board has started.'))
	]);

	return unlessGone(callReboot()).then(function() {
		ui.awaitReconnect();
	});
}

// The network goes down before the drives are unmounted, so silence alone is not enough.
function waitUntilOff(missed) {
	window.setTimeout(function() {
		ping().then(function() {
			waitUntilOff(0);
		}, function() {
			if (missed < 2)
				return waitUntilOff(missed + 1);

			ui.showModal(_('Shut down'), [
				E('p', {}, _('The board no longer answers. Wait 15 more seconds before you unplug the power.')),
				E('p', {}, _('To start it again, unplug the power and plug it back in.'))
			]);
		});
	}, 3000);
}

function shutDown() {
	ui.showModal(_('Shutting down…'), [
		E('p', { 'class': 'spinning' }, _('Do not unplug the power yet.'))
	]);

	return unlessGone(fs.exec('/sbin/poweroff').then(function(res) {
		if (res.code)
			throw new Error(res.stderr || _('Exit code %d').format(res.code));
	})).then(function() {
		poll.stop();
		waitUntilOff(0);
	});
}

function confirmPower(title, message, action) {
	return uci.changes().then(function(changes) {
		ui.showModal(title, [
			E('p', {}, message),
			Object.keys(changes || {}).length
				? E('p', { 'class': 'alert-message warning' }, _('There are unsaved changes. They will be lost.')) : '',
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'class': 'btn cbi-button-negative important',
					'click': ui.createHandlerFn(null, function() {
						return action().catch(function(e) {
							ui.hideModal();
							ui.addNotification(null, E('p', {}, [ title + ': ' + e.message ]), 'error');
						});
					})
				}, title)
			])
		]);
	});
}

function powerSection() {
	var readonly = !L.hasViewPermission() || null;

	return E('div', { 'class': 'cbi-section' }, [
		E('h3', {}, _('Power')),
		E('div', { 'class': 'cbi-section-descr' }, _('Services are stopped and drives unmounted first.')),
		E('button', {
			'class': 'btn cbi-button-action',
			'disabled': readonly,
			'click': ui.createHandlerFn(null, confirmPower, _('Restart'),
				_('Restart the board? The network is gone for a minute or two.'), restart)
		}, _('Restart')),
		' ',
		E('button', {
			'class': 'btn cbi-button-negative',
			'disabled': readonly,
			'click': ui.createHandlerFn(null, confirmPower, _('Shut down'),
				_('Shut down the board? It cannot be started remotely: someone has to unplug the power and plug it back in.'), shutDown)
		}, _('Shut down'))
	]);
}

return view.extend({
	load: function() {
		return radxa.status();
	},

	render: function(st) {
		var m, s, o;

		m = new form.Map('radxa', _('Controls'), _('Fan, CPU, LED and alert settings.'));

		s = m.section(form.NamedSection, 'fan', 'fan', _('Fan'),
			_('With a curve or a fixed level the kernel stays in charge of overheating: it takes the fan back at 80 °C if this service stops.'));
		s.addremove = false;

		o = s.option(form.ListValue, 'mode', _('Mode'));
		o.value('auto', _('Automatic (kernel)'));
		o.value('curve', _('Custom curve'));
		o.value('manual', _('Fixed level'));
		o.default = 'auto';
		o.rmempty = false;

		o = s.option(form.DynamicList, 'point', _('Curve points'),
			_('Temperature:level, for example 55:2. Two to six points, 30–80 °C, level 0 (off) to 6; the last one must be level 6. The fan slows down 3 °C below a point.'));
		o.depends('mode', 'curve');
		o.default = DEFAULT_CURVE;
		o.rmempty = false;
		o.validate = function(section_id, value) {
			return !value || /^\d\d:[0-6]$/.test(value) ? true : _('Points look like 55:2, with 30–80 °C and level 0–6.');
		};
		o.parse = function(section_id) {
			var error = this.isActive(section_id) ? curveError(L.toArray(this.formvalue(section_id))) : null;

			return error
				? Promise.reject(new TypeError(_('Curve points') + ': ' + error))
				: form.DynamicList.prototype.parse.call(this, section_id);
		};

		o = s.option(form.ListValue, 'level', _('Level'), _('From 80 °C the kernel takes over until the temperature is below 75 °C.'));
		for (var level = 1; level <= 6; level++)
			o.value(String(level));
		o.default = '3';
		o.depends('mode', 'manual');

		if (st && st.system.policies.length) {
			s = m.section(form.NamedSection, 'cpu', 'cpu', _('CPU'), _('Unchanged keeps the value the system started with.'));
			s.addremove = false;

			st.system.policies.forEach(function(p) {
				var cores = _('Cores %s').format(p.cpus.join(', '));

				o = s.option(form.ListValue, p.name + '_governor', cores + ': ' + _('governor'));
				o.value('', _('Unchanged'));
				p.governors.forEach(function(g) { o.value(g); });
				o.optional = true;

				o = s.option(form.ListValue, p.name + '_max_freq', cores + ': ' + _('maximum frequency'));
				o.value('', _('Unchanged'));
				p.frequencies.forEach(function(f) { o.value(String(f), radxa.mhz(f)); });
				o.optional = true;
			});
		}

		if (st) {
			var free = st.leds.filter(function(l) { return !l.managed; });
			var taken = st.leds.filter(function(l) { return l.managed; });
			var triggers = free.length ? free[0].triggers.filter(function(t) { return !/^kbd-/.test(t); }) : [];

			s = m.section(form.TableSection, 'led', _('LEDs'), taken.length
				? _('Managed in System → LED Configuration: %s').format(taken.map(function(l) { return l.name; }).join(', ')) : null);
			s.anonymous = true;
			s.addremove = true;

			o = s.option(form.ListValue, 'name', _('LED'));
			free.forEach(function(l) { o.value(l.name); });
			o.rmempty = false;

			o = s.option(form.ListValue, 'trigger', _('Trigger'));
			triggers.forEach(function(t) { o.value(t, t == 'none' ? _('none (fixed brightness)') : t); });
			o.default = 'none';
			o.rmempty = false;

			o = s.option(form.Value, 'brightness', _('Brightness'), _('0 is off'));
			o.datatype = 'uinteger';
			o.placeholder = '0';
			o.depends('trigger', 'none');
			o.validate = function(section_id, value) {
				var name = this.section.formvalue(section_id, 'name');
				var led = free.filter(function(l) { return l.name == name; })[0];

				return !value || !led || +value <= led.max ? true : _('This LED accepts 0 to %d.').format(led.max);
			};
		}

		s = m.section(form.NamedSection, 'alerts', 'alerts', _('Alerts'), _('Written to the system log. 0 switches a limit off.'));
		s.addremove = false;

		o = s.option(form.Value, 'cpu_temp', _('CPU temperature (°C)'));
		o.datatype = integer(0, 110);
		o.placeholder = '80';

		o = s.option(form.Value, 'nvme_temp', _('NVMe temperature (°C)'));
		o.datatype = integer(0, 110);
		o.placeholder = '70';

		o = s.option(form.Value, 'disk_used', _('Disk usage (%)'));
		o.datatype = integer(0, 100);
		o.placeholder = '90';

		o = s.option(form.Flag, 'link', _('Ethernet link changes'));
		o.default = '1';
		o.rmempty = false;

		s = m.section(form.NamedSection, 'main', 'radxa', _('Service'));
		s.addremove = false;

		o = s.option(form.Flag, 'enabled', _('Enabled'));
		o.default = '1';
		o.rmempty = false;

		o = s.option(form.Value, 'interval', _('Reading interval (seconds)'));
		o.datatype = integer(2, 60);
		o.placeholder = '5';

		o = s.option(form.Value, 'history_hours', _('History length (hours)'));
		o.datatype = integer(1, 72);
		o.placeholder = '24';

		return m.render().then(function(node) {
			return E('div', {}, [ radxa.notices(st), node, powerSection() ]);
		});
	}
});
