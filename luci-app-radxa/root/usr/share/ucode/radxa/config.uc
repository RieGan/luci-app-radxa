// UCI -> validated settings. No I/O.
// Every problem is added to `errors` and the default (or "untouched") is used.

const RANGES = {
	interval: [ 5, 2, 60 ],
	history_hours: [ 24, 1, 72 ],
	cpu_temp: [ 80, 0, 110 ],
	nvme_temp: [ 70, 0, 110 ],
	disk_used: [ 90, 0, 100 ]
};

function ranged(section, name, errors) {
	let raw = section?.[name], range = RANGES[name];
	let def = range[0], lo = range[1], hi = range[2];

	if (raw == null)
		return def;

	if (!match(raw, /^[0-9]{1,4}$/) || int(raw) < lo || int(raw) > hi) {
		push(errors, `${name} must be ${lo} to ${hi}, using ${def}`);
		return def;
	}

	return int(raw);
}

// `raw` is uci.get_all('radxa').
export function general(raw, errors) {
	return {
		interval: ranged(raw?.main, 'interval', errors),
		history_hours: ranged(raw?.main, 'history_hours', errors),
		alerts: {
			cpu_temp: ranged(raw?.alerts, 'cpu_temp', errors),
			nvme_temp: ranged(raw?.alerts, 'nvme_temp', errors),
			disk_used: ranged(raw?.alerts, 'disk_used', errors),
			link: raw?.alerts?.link != '0'
		}
	};
};

// policies: [{ name, governors[], min, max, hw_min, hw_max }]
// -> { policy0: { governor, max_freq } } with only valid, configured values
export function cpu(raw, policies, errors) {
	let res = {};

	for (let p in policies) {
		let governor = raw?.cpu?.[p.name + '_governor'];
		let max_freq = raw?.cpu?.[p.name + '_max_freq'];

		if (governor != null) {
			if (type(governor) == 'string' && governor in p.governors)
				(res[p.name] ??= {}).governor = governor;
			else
				push(errors, `${p.name}: governor "${governor}" is not available`);
		}

		if (max_freq != null) {
			let khz = match(max_freq, /^[0-9]{1,9}$/) ? int(max_freq) : null;
			if (khz != null && p.hw_max != null && khz >= max(p.hw_min, p.min) && khz <= p.hw_max)
				(res[p.name] ??= {}).max_freq = khz;
			else
				push(errors, `${p.name}: maximum frequency "${max_freq}" is out of range`);
		}
	}

	return res;
};

// known: { name: { triggers[], max } } from /sys/class/leds
// managed: names configured in /etc/config/system
export function leds(raw, known, managed, errors) {
	let res = {};

	for (let id, s in raw) {
		if (s['.type'] != 'led')
			continue;

		let name = s.name;
		if (type(name) != 'string' || !(name in known)) {
			push(errors, `LED "${name ?? ''}" does not exist`);
			continue;
		}

		if (name in managed) {
			push(errors, `LED "${name}" is managed in System → LED Configuration`);
			continue;
		}

		let trigger = s.trigger ?? 'none', brightness = null;
		if (!(trigger in known[name].triggers)) {
			push(errors, `LED "${name}": trigger "${trigger}" is not available`);
			continue;
		}

		if (s.brightness != null) {
			brightness = match(s.brightness, /^[0-9]{1,4}$/) ? int(s.brightness) : null;
			if (brightness == null || brightness > known[name].max) {
				push(errors, `LED "${name}": brightness must be 0 to ${known[name].max}`);
				continue;
			}
		}

		// With any other trigger the kernel drives the brightness itself.
		res[name] = trigger == 'none' && brightness != null ? { trigger, brightness } : { trigger };
	}

	return res;
};

// Works out what to write when settings change, so that a value the user no longer
// sets goes back to what it was before.
//   desired  { key: { attr: value } }
//   original { key: { attr: value } }  values saved before our first write
//   current  { key: { attr: value } }
//   whole    save every attribute of a key we touch, not only the ones we set
// -> { writes: [[key, { attr: value }]], original }
export function changes(desired, original, current, whole) {
	let writes = [], saved = {};

	for (let key, now in current) {
		let out = {};

		for (let attr, value in now) {
			let want = desired[key]?.[attr], old = original[key]?.[attr];

			if (want != null) {
				(saved[key] ??= {})[attr] = old ?? value;
				if (want != value)
					out[attr] = want;
			}
			else {
				if (whole && desired[key])
					(saved[key] ??= {})[attr] = old ?? value;
				if (old != null && old != value)
					out[attr] = old;
			}
		}

		if (length(out))
			push(writes, [ key, out ]);
	}

	return { writes, original: saved };
};
