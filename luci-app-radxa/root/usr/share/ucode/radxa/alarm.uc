// Edge-triggered alerts. No I/O. Every update returns [{ prio, msg }].

const TEMP_SAMPLES = 3;
const TEMP_CLEAR = 5;
const DISK_CLEAR = 2;

function event(prio, msg) {
	return { prio, msg };
}

// limits: { cpu_temp, nvme_temp, disk_used, link }; 0 switches an alert off.
export function create(limits) {
	let temp_state = {}, disk_state = {}, link_state = {}, nvme_state = {}, dev_state = {};
	let disks_seen = false;

	return {
		set_limits: function(l) {
			limits = l;
		},

		// { key: { label, value, kind: 'cpu'|'nvme' } }
		temps: function(readings) {
			let events = [];

			for (let key, r in readings) {
				let st = (temp_state[key] ??= { count: 0, active: false });
				let limit = limits[r.kind + '_temp'];

				st.label = r.label;
				if (!limit) {
					st.count = 0;
					st.active = false;
				}
				else if (r.value == null) {
					continue;
				}
				else if (st.active) {
					if (r.value <= limit - TEMP_CLEAR) {
						st.active = false;
						st.count = 0;
						push(events, event('notice',
							sprintf('%s temperature back to normal: %.1f °C', r.label, r.value)));
					}
				}
				else if (r.value > limit) {
					if (++st.count >= TEMP_SAMPLES) {
						st.active = true;
						push(events, event('warning',
							sprintf('%s temperature high: %.1f °C (limit %d °C)', r.label, r.value, limit)));
					}
				}
				else {
					st.count = 0;
				}
			}

			return events;
		},

		// { "/mnt/data": percent }
		disks: function(usage) {
			let events = [];

			for (let mount, pct in usage) {
				let st = (disk_state[mount] ??= { active: false });
				let limit = limits.disk_used;

				if (!limit) {
					st.active = false;
				}
				else if (pct == null) {
					continue;
				}
				else if (!st.active && pct > limit) {
					st.active = true;
					if (disks_seen)
						push(events, event('warning',
							sprintf('%s is %.1f %% full (limit %d %%)', mount, pct, limit)));
				}
				else if (st.active && pct <= limit - DISK_CLEAR) {
					st.active = false;
					push(events, event('notice', sprintf('%s usage back to normal: %.1f %%', mount, pct)));
				}
			}

			for (let mount in keys(disk_state))
				if (!(mount in usage))
					delete disk_state[mount];

			disks_seen = true;

			return events;
		},

		// { eth0: { up, speed } }
		links: function(ports) {
			let events = [];

			for (let name, p in ports) {
				let st = link_state[name];

				if (st && limits.link) {
					if (st.up && !p.up)
						push(events, event('warning', `${name} link down`));
					else if (!st.up && p.up)
						push(events, event('notice',
							p.speed ? `${name} link up (${p.speed} Mb/s)` : `${name} link up`));
					else if (p.up && p.speed && st.speed && st.speed != p.speed)
						push(events, event('notice', `${name} speed changed from ${st.speed} to ${p.speed} Mb/s`));
				}

				link_state[name] = { up: p.up, speed: p.speed };
			}

			for (let name in keys(link_state))
				if (!(name in ports))
					delete link_state[name];

			return events;
		},

		// { nvme0: { label, critical_warning, media_errors } }
		nvme: function(drives) {
			let events = [];

			for (let name, d in drives) {
				let st = nvme_state[name];
				let warning = d.critical_warning ?? st?.warning ?? 0;
				let errors = d.media_errors ?? st?.errors;

				if (st && warning != st.warning)
					push(events, warning
						? event('err', sprintf('%s reports critical warning 0x%02x', d.label, warning))
						: event('notice', `${d.label} critical warning cleared`));

				if (st?.errors != null && errors > st.errors)
					push(events, event('err',
						`${d.label} media errors rose from ${st.errors} to ${errors}`));

				nvme_state[name] = { label: d.label, warning, errors };
			}

			return events;
		},

		// { key: label } of everything present now
		devices: function(present) {
			let events = [];

			for (let key, st in dev_state)
				if (st.present && !(key in present)) {
					st.present = false;
					push(events, event('warning', `${st.label} disappeared`));
				}

			for (let key, label in present) {
				if (dev_state[key] && !dev_state[key].present)
					push(events, event('notice', `${label} is back`));

				dev_state[key] = { present: true, label };
			}

			return events;
		},

		// Short texts of everything wrong right now, for the UI.
		active: function() {
			let res = [];

			for (let key, st in temp_state)
				if (st.active)
					push(res, `${st.label}: temperature above limit`);
			for (let mount, st in disk_state)
				if (st.active)
					push(res, `${mount}: usage above limit`);
			for (let name, st in nvme_state)
				if (st.warning)
					push(res, sprintf('%s: critical warning 0x%02x', st.label, st.warning));
			for (let key, st in dev_state)
				if (!st.present)
					push(res, `${st.label}: disappeared`);

			return res;
		}
	};
};
