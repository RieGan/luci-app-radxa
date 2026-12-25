// Parsers for /proc, /sys, ubus and nvme-cli output. No I/O.

export function num(s) {
	if (type(s) in [ 'int', 'double' ])
		return s;

	s = trim(s ?? '');
	if (!match(s, /^-?[0-9]+(\.[0-9]+)?$/))
		return null;

	return index(s, '.') >= 0 ? +s : int(s);
};

export function round1(v) {
	return v == null ? null : int(v * 10 + (v < 0 ? -0.5 : 0.5)) / 10.0;
};

// Sensor files hold millidegrees.
export function celsius(s) {
	let v = num(s);

	return v == null ? null : round1(v / 1000.0);
};

// { cpu: [busy, total], cpu0: … }
export function cpu_times(text) {
	let res = {};

	for (let line in split(text ?? '', '\n')) {
		let f = split(trim(line), /[ ]+/);
		if (!match(f[0], /^cpu[0-9]*$/))
			continue;

		let total = 0;
		for (let i = 1; i <= 8; i++)
			total += int(f[i] ?? 0);

		res[f[0]] = [ total - int(f[4]) - int(f[5]), total ];
	}

	return res;
};

// Busy percentage between two cpu_times() entries.
export function cpu_percent(prev, cur) {
	if (!prev || !cur || cur[1] <= prev[1])
		return null;

	let pct = (cur[0] - prev[0]) * 100.0 / (cur[1] - prev[1]);

	return round1(min(100, max(0, pct)));
};

export function meminfo(text) {
	let kb = {};

	for (let line in split(text ?? '', '\n')) {
		let m = match(line, /^([A-Za-z]+):[ ]+([0-9]+) kB/);
		if (m)
			kb[m[1]] = int(m[2]);
	}

	if (!kb.MemTotal)
		return null;

	let available = kb.MemAvailable ?? kb.MemFree;

	return {
		total: kb.MemTotal * 1024,
		available: available * 1024,
		percent: round1((kb.MemTotal - available) * 100.0 / kb.MemTotal),
		swap_total: (kb.SwapTotal ?? 0) * 1024,
		swap_free: (kb.SwapFree ?? 0) * 1024
	};
};

// { nvme0n1: { read, write } } in bytes since boot
export function diskstats(text) {
	let res = {};

	for (let line in split(text ?? '', '\n')) {
		let f = split(trim(line), /[ ]+/);
		if (length(f) >= 10)
			res[f[2]] = { read: int(f[5]) * 512, write: int(f[9]) * 512 };
	}

	return res;
};

// Bytes per second between two counter values; null after a counter reset.
export function rate(prev, cur, seconds) {
	if (prev == null || cur == null || cur < prev || !(seconds > 0))
		return null;

	return int((cur - prev) / (seconds * 1.0));
};

function unescape(s) {
	return replace(s, /\\([0-7][0-7][0-7])/g,
		(m, oct) => chr(int(substr(oct, 0, 1)) * 64 + int(substr(oct, 1, 1)) * 8 + int(substr(oct, 2, 1))));
}

// Filesystems backed by a block device, first mount point of each device only.
export function mounts(text) {
	let res = [], seen = {};

	for (let line in split(text ?? '', '\n')) {
		let f = split(line, ' ');
		if (length(f) < 4 || index(f[0], '/dev/') != 0 || seen[f[0]])
			continue;

		seen[f[0]] = true;
		push(res, {
			device: f[0],
			mount: unescape(f[1]),
			fs: f[2],
			readonly: 'ro' in split(f[3], ',')
		});
	}

	return res;
};

// `df -kP` -> { "/mnt/data": { size, used, percent } }
export function df(text) {
	let res = {};

	for (let line in split(text ?? '', '\n')) {
		let m = match(line, /^.+[ ]+([0-9]+)[ ]+([0-9]+)[ ]+([0-9]+)[ ]+[0-9]+%[ ]+(\/.*)$/);
		if (!m)
			continue;

		let used = int(m[2]), avail = int(m[3]);
		res[m[4]] = {
			size: int(m[1]) * 1024,
			used: used * 1024,
			percent: used + avail > 0 ? round1(used * 100.0 / (used + avail)) : null
		};
	}

	return res;
};

// "[none] timer heartbeat" -> { current, available[] }
export function trigger(text) {
	let res = { current: null, available: [] };

	for (let word in split(trim(text ?? ''), /[ ]+/)) {
		let m = match(word, /^\[(.+)\]$/);
		if (m)
			res.current = m[1];
		if (length(word))
			push(res.available, m ? m[1] : word);
	}

	return res;
};

// "8.0 GT/s PCIe" -> 8.0; "Unknown" -> null
export function gts(s) {
	let m = match(s ?? '', /^([0-9.]+) GT\/s/);

	return m ? +m[1] : null;
};

function lower(cur, a, b) {
	return cur != null && a != null && b != null && cur < min(a, b);
}

// True only when slot and card both support more than the current link.
export function pcie_below_max(card, slot) {
	if (!card || !slot)
		return false;

	return lower(gts(card.speed), gts(card.max_speed), gts(slot.max_speed)) ||
	       lower(num(card.width), num(card.max_width), num(slot.max_width));
};

const PCI_CLASSES = {
	'0106': 'SATA controller',
	'0108': 'NVMe storage',
	'0200': 'Ethernet controller',
	'0280': 'Wireless network controller',
	'0300': 'Display controller',
	'0400': 'Video device',
	'0480': 'Multimedia controller',
	'0604': 'PCI bridge',
	'0c03': 'USB controller',
	'0d40': 'Wireless broadband controller',
	'1200': 'Processing accelerator'
};

export function pci_class(id) {
	let code = substr(id ?? '', 2, 4);

	return PCI_CLASSES[code] ?? (code ? `Class ${code}` : null);
};

function best_mode(modes) {
	let best = null;

	for (let mode in modes) {
		let m = match(mode, /^([0-9]+)base/);
		if (m && (best == null || int(m[1]) > best))
			best = int(m[1]);
	}

	return best;
}

// Uses netifd's link mode lists. `partner_limits` is set when the port could go
// faster but the other end does not offer it.
export function link_modes(dev) {
	let ours = dev?.['link-advertising'], theirs = dev?.['link-partner-advertising'];
	let res = {
		port_max: best_mode(dev?.['link-supported']),
		partner_max: best_mode(theirs),
		best_common: null,
		partner_limits: false
	};

	if (length(theirs))
		res.best_common = best_mode(filter(ours ?? [], (m) => m in theirs));

	res.partner_limits = res.port_max != null && res.partner_max != null &&
		res.partner_max < res.port_max;

	return res;
};

// `nvme smart-log -o json`
export function smart(text) {
	let j;

	try {
		j = json(text);
	}
	catch (e) {
		return null;
	}

	if (type(j) != 'object' || (j.percent_used == null && j.percentage_used == null))
		return null;

	let warning = j.critical_warning;
	if (type(warning) == 'object')
		warning = warning.value;

	return {
		critical_warning: num(warning),
		percent_used: num(j.percent_used ?? j.percentage_used),
		available_spare: num(j.avail_spare),
		spare_threshold: num(j.spare_thresh),
		media_errors: num(j.media_errors),
		power_on_hours: num(j.power_on_hours),
		unsafe_shutdowns: num(j.unsafe_shutdowns)
	};
};
