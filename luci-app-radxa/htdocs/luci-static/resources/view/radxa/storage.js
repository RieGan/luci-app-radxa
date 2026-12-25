'use strict';
'require view';
'require radxa.common as radxa';

function rates(r) {
	return r ? _('%s read, %s written').format(radxa.byteRate(r.read) || '—', radxa.byteRate(r.write) || '—') : null;
}

function renderNvme(st) {
	if (!st.storage.nvme.length)
		return E('p', {}, [ E('em', {}, [ _('None') ]) ]);

	return E('div', {}, st.storage.nvme.map(function(n) {
		var s = n.smart || {}, limit = st.limits.nvme_temp;

		return E('div', {}, [
			E('h4', {}, [ (n.slot ? n.slot + ': ' : '') + (n.model || n.name) ]),
			radxa.facts([
				[ _('Device'), '%s, %s, %s %s'.format(n.name, radxa.capacity(n.size) || '—', _('firmware'), n.firmware || '—') ],
				[ _('Temperature'), E('span', {}, n.temps.map(function(t, i) {
					return E('span', {}, [ (i ? ', ' : '') + (t.sensor ? t.sensor + ' ' : ''),
						radxa.mark(radxa.celsius(t.temp), limit ? radxa.level(t.temp, limit - 10, limit) : null) ]);
				})) ],
				[ _('Critical warning'), radxa.isNum(s.critical_warning)
					? radxa.mark(s.critical_warning ? '0x' + s.critical_warning.toString(16) : _('none'), s.critical_warning ? 'bad' : 'ok') : null ],
				[ _('Wear'), radxa.isNum(s.percent_used) ? radxa.mark(s.percent_used + ' %', radxa.level(s.percent_used, 80, 100)) : null ],
				[ _('Available spare'), radxa.isNum(s.available_spare)
					? _('%d %% (minimum %d %%)').format(s.available_spare, s.spare_threshold) : null ],
				[ _('Media errors'), radxa.isNum(s.media_errors) ? radxa.mark(s.media_errors, s.media_errors ? 'bad' : 'ok') : null ],
				[ _('Power-on time'), radxa.isNum(s.power_on_hours) ? _('%d hours').format(s.power_on_hours) : null ],
				[ _('Unsafe shutdowns'), s.unsafe_shutdowns ],
				[ _('Activity'), rates(n.rates) ]
			])
		]);
	}));
}

function renderDisks(st) {
	return radxa.table([ _('Disk'), _('Type'), _('Model'), _('Size'), _('Activity') ], st.storage.disks.map(function(d) {
		return [ d.name, d.type, d.model, radxa.capacity(d.size), rates(d.rates) ];
	}));
}

function renderMounts(st) {
	return radxa.table([ _('Mounted on'), _('Device'), _('Filesystem'), _('Size'), _('Used') ], st.storage.mounts.map(function(m) {
		var limit = st.limits.disk_used, used = radxa.bytes(m.used);

		return [ m.mount, m.device, m.fs + (m.readonly ? ' (' + _('read-only') + ')' : ''), radxa.bytes(m.size),
			used == null ? null : radxa.mark('%s (%s)'.format(used, radxa.fmt(m.percent, 1, '%') || '—'),
				m.readonly || !limit ? null : radxa.level(m.percent, limit - 10, limit)) ];
	}));
}

return view.extend({
	load: function() {
		return radxa.status();
	},

	render: function(st) {
		return radxa.page(_('Storage'), st, [
			{ title: _('NVMe drives'), render: renderNvme },
			{ title: _('Other disks'), render: renderDisks },
			{ title: _('Filesystems'), render: renderMounts }
		]);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
