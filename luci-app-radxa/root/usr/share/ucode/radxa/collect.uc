// Reads /sys and /proc. A missing file always becomes null.

import { readfile, lsdir, realpath, access } from 'fs';
import * as parse from 'radxa.parse';
import * as boards from 'radxa.boards';

const THERMAL = '/sys/class/thermal';
const CPUFREQ = '/sys/devices/system/cpu/cpufreq';

export function read(path) {
	let s = readfile(path);

	return s == null ? null : (trim(s) || null);
};

const num = (path) => parse.num(read(path));

function natural(names) {
	return sort(names ?? [], (a, b) => length(a) - length(b) || (a < b ? -1 : a > b ? 1 : 0));
}

function list(dir, pattern) {
	return natural(lsdir(dir, pattern));
}

function base(path) {
	return path == null ? null : replace(path, /^.*\//, '');
}

const link = (path) => base(realpath(path));

export function board() {
	return {
		name: read('/tmp/sysinfo/board_name'),
		model: read('/tmp/sysinfo/model')
	};
};

// Thermal ------------------------------------------------------------------

export function zones() {
	return map(list(THERMAL, /^thermal_zone[0-9]+$/), (name) => ({
		dir: `${THERMAL}/${name}`,
		type: read(`${THERMAL}/${name}/type`)
	}));
};

export function zone_temp(zone) {
	return parse.celsius(read(`${zone.dir}/temp`));
};

export function trips(zone) {
	let res = [];

	for (let i = 0; access(`${zone.dir}/trip_point_${i}_type`); i++)
		push(res, {
			index: i,
			type: read(`${zone.dir}/trip_point_${i}_type`),
			temp: num(`${zone.dir}/trip_point_${i}_temp`)
		});

	return res;
};

// The pwm-fan cooling device, its PWM file and the thermal zone that drives it.
export function find_fan(all_zones) {
	for (let name in list(THERMAL, /^cooling_device[0-9]+$/)) {
		let dir = `${THERMAL}/${name}`;
		if (read(`${dir}/type`) != 'pwm-fan')
			continue;

		let fan = { dir, max_level: num(`${dir}/max_state`), pwm: null, zone: null };

		for (let hw in list('/sys/class/hwmon'))
			if (read(`/sys/class/hwmon/${hw}/name`) == 'pwmfan')
				fan.pwm = `/sys/class/hwmon/${hw}/pwm1`;

		for (let zone in all_zones)
			for (let cdev in list(zone.dir, /^cdev[0-9]+$/))
				if (link(`${zone.dir}/${cdev}`) == name)
					fan.zone = zone;

		return fan;
	}

	return null;
};

// hwmon sensors that are not just another view of a thermal zone
export function sensors(all_zones, phy_label) {
	let res = [];
	let covered = map(all_zones, (z) => replace(z.type ?? '', /-/g, '_'));

	for (let hw in list('/sys/class/hwmon')) {
		let dir = `/sys/class/hwmon/${hw}`, name = read(`${dir}/name`);
		if (!name || name in covered)
			continue;

		let drive = name == 'nvme' ? link(`${dir}/device`) : null;

		for (let file in list(dir, /^temp[0-9]+_input$/)) {
			let prefix = `${dir}/${replace(file, /_input$/, '')}`;
			let sensor = read(`${prefix}_label`), limit = parse.celsius(read(`${prefix}_max`));

			push(res, {
				chip: name,
				drive,
				sensor,
				label: match(name, /^r8169_/) ? (phy_label ?? 'Ethernet PHY') : (drive ?? name),
				temp: parse.celsius(read(`${prefix}_input`)),
				// Drives report 65261 °C when a sensor has no limit.
				max: limit != null && limit < 200 ? limit : null
			});
		}
	}

	return res;
};

// CPU ----------------------------------------------------------------------

export function policies() {
	return map(list(CPUFREQ, /^policy[0-9]+$/), (name) => {
		let dir = `${CPUFREQ}/${name}`;
		let words = (file) => filter(split(read(`${dir}/${file}`) ?? '', /[ ]+/), length);
		let numbers = (file) => map(words(file), (w) => int(w));

		return {
			name,
			dir,
			cpus: numbers('related_cpus'),
			cur: num(`${dir}/scaling_cur_freq`),
			min: num(`${dir}/scaling_min_freq`),
			max: num(`${dir}/scaling_max_freq`),
			hw_min: num(`${dir}/cpuinfo_min_freq`),
			hw_max: num(`${dir}/cpuinfo_max_freq`),
			frequencies: numbers('scaling_available_frequencies'),
			governor: read(`${dir}/scaling_governor`),
			governors: words('scaling_available_governors')
		};
	});
};

export function system() {
	return {
		kernel: read('/proc/sys/kernel/osrelease'),
		uptime: int(split(read('/proc/uptime') ?? '0', ' ')[0]),
		load: map(slice(split(read('/proc/loadavg') ?? '', ' '), 0, 3), (v) => parse.num(v))
	};
};

// Network ------------------------------------------------------------------

export function net_ports() {
	let res = {};

	for (let name in list('/sys/class/net')) {
		let dir = `/sys/class/net/${name}`;
		if (!access(`${dir}/device`))
			continue;

		let speed = num(`${dir}/speed`);
		let kind = access(`${dir}/phy80211`) ? 'wifi'
			: match(read(`${dir}/uevent`) ?? '', /DEVTYPE=wwan/) ? 'wwan'
			: num(`${dir}/type`) == 1 ? 'ethernet' : 'other';

		res[name] = {
			kind,
			up: num(`${dir}/carrier`) == 1,
			speed: speed > 0 ? speed : null,
			rx: num(`${dir}/statistics/rx_bytes`),
			tx: num(`${dir}/statistics/tx_bytes`)
		};
	}

	return res;
};

export function net_details(name) {
	let dir = `/sys/class/net/${name}`;

	return {
		operstate: read(`${dir}/operstate`),
		duplex: read(`${dir}/duplex`),
		driver: link(`${dir}/device/driver`),
		mac: read(`${dir}/address`),
		rx_errors: num(`${dir}/statistics/rx_errors`),
		tx_errors: num(`${dir}/statistics/tx_errors`),
		rx_dropped: num(`${dir}/statistics/rx_dropped`),
		tx_dropped: num(`${dir}/statistics/tx_dropped`)
	};
};

// PCIe ---------------------------------------------------------------------

const PCI = '/sys/bus/pci/devices';

function pci_link(dir) {
	return {
		speed: read(`${dir}/current_link_speed`),
		width: num(`${dir}/current_link_width`),
		max_speed: read(`${dir}/max_link_speed`),
		max_width: num(`${dir}/max_link_width`)
	};
}

function pci_endpoints() {
	return filter(list(PCI), (address) => index(read(`${PCI}/${address}/class`) ?? '', '0x0604') != 0);
}

export function pcie(board) {
	let res = [], used = {};

	for (let address in pci_endpoints()) {
		let dir = `${PCI}/${address}`, domain = substr(address, 0, 4);
		let parent = match(realpath(dir) ?? '', /\/([0-9a-f:.]+)\/[^\/]+$/);
		let card = pci_link(dir);
		let slot = parent && access(`${PCI}/${parent[1]}`) ? pci_link(`${PCI}/${parent[1]}`) : null;

		used[domain] = true;
		push(res, {
			address,
			label: boards.pcie_label(board, domain),
			id: sprintf('%s:%s', substr(read(`${dir}/vendor`) ?? '0x????', 2),
				substr(read(`${dir}/device`) ?? '0x????', 2)),
			class: parse.pci_class(read(`${dir}/class`)),
			driver: link(`${dir}/driver`),
			...card,
			slot_max_speed: slot?.max_speed,
			slot_max_width: slot?.max_width,
			below_max: parse.pcie_below_max(card, slot)
		});
	}

	for (let slot in board.pcie)
		if (!used[slot.domain])
			push(res, { address: null, label: slot.label, empty: true });

	return res;
};

// USB ----------------------------------------------------------------------

const USB = '/sys/bus/usb/devices';

export function usb(board) {
	let devices = [], by_key = {}, interfaces = {};
	let names = list(USB);

	for (let name in names) {
		let m = match(name, /^([^:]+):[0-9]+\.([0-9]+)$/);
		if (m)
			push(interfaces[m[1]] ??= [], {
				number: int(m[2]),
				class: read(`${USB}/${name}/bInterfaceClass`),
				driver: link(`${USB}/${name}/driver`)
			});
	}

	for (let name in names) {
		if (index(name, ':') >= 0)
			continue;

		let dir = `${USB}/${name}`, path = realpath(dir), key = boards.usb_key(path);

		push(by_key[key] ??= [], name);
		push(devices, {
			name,
			key,
			parent: match(name, /^usb/) ? null : base(replace(path, /\/[^\/]+$/, '')),
			label: boards.usb_label(board, key),
			product: read(`${dir}/product`),
			manufacturer: read(`${dir}/manufacturer`),
			id: sprintf('%s:%s', read(`${dir}/idVendor`) ?? '????', read(`${dir}/idProduct`) ?? '????'),
			speed: num(`${dir}/speed`),
			max_power: read(`${dir}/bMaxPower`),
			interfaces: interfaces[name] ?? []
		});
	}

	return {
		devices,
		ports: map(board.usb, (port) => {
			let found = [];
			for (let key in port.keys)
				push(found, ...(by_key[key] ?? []));
			return { id: port.id, label: port.label, devices: found };
		}),
		unavailable: board.unavailable
	};
};

// What must not disappear silently: PCIe endpoints and devices in mapped USB ports.
export function presence(board) {
	let res = {};

	for (let address in pci_endpoints()) {
		let label = boards.pcie_label(board, substr(address, 0, 4));
		res[address] = label ? `${label}: PCIe device ${address}` : `PCIe device ${address}`;
	}

	if (length(board.usb))
		for (let name in list(USB)) {
			if (index(name, ':') >= 0 || index(name, 'usb') == 0)
				continue;

			let key = boards.usb_key(realpath(`${USB}/${name}`));
			let label = boards.usb_label(board, key);
			if (label)
				res[key] = `${label}: USB device`;
		}

	return res;
};

// Storage ------------------------------------------------------------------

export function nvme_names() {
	return list('/sys/class/nvme', /^nvme[0-9]+$/);
};

export function nvme(board) {
	return map(nvme_names(), (name) => {
		let dir = `/sys/class/nvme/${name}`, address = read(`${dir}/address`);
		let size = null, disks = [];

		for (let ns in list('/sys/block', /^nvme[0-9]+n[0-9]+$/))
			if (index(ns, name + 'n') == 0) {
				push(disks, ns);
				size = (size ?? 0) + (num(`/sys/block/${ns}/size`) ?? 0) * 512;
			}

		return {
			name,
			disks,
			size,
			address,
			slot: boards.pcie_label(board, substr(address ?? '', 0, 4)),
			model: read(`${dir}/model`),
			firmware: read(`${dir}/firmware_rev`),
			state: read(`${dir}/state`)
		};
	});
};

// SD, eMMC, SATA and USB disks. Empty card readers and modem "disks" have size 0.
export function disks() {
	let res = [];

	for (let name in list('/sys/block', /^(mmcblk[0-9]+|sd[a-z]+)$/)) {
		let dir = `/sys/block/${name}`, sectors = num(`${dir}/size`);
		if (!sectors)
			continue;

		push(res, {
			name,
			size: sectors * 512,
			model: read(`${dir}/device/name`) ?? read(`${dir}/device/model`),
			type: index(name, 'mmcblk') ? 'disk' : (read(`${dir}/device/type`) == 'SD' ? 'SD card' : 'eMMC')
		});
	}

	return res;
};

export function mounts() {
	return parse.mounts(readfile('/proc/mounts'));
};

// Power rails, LEDs and the rest -------------------------------------------

export function regulators() {
	let res = [];

	for (let name in list('/sys/class/regulator', /^regulator\.[0-9]+$/)) {
		let dir = `/sys/class/regulator/${name}`, rail = read(`${dir}/name`);
		if (!rail || rail == 'regulator-dummy')
			continue;

		push(res, {
			name: rail,
			state: read(`${dir}/state`),
			microvolts: num(`${dir}/microvolts`),
			users: num(`${dir}/num_users`)
		});
	}

	return sort(res, (a, b) => a.name < b.name ? -1 : 1);
};

export function leds() {
	let res = {};

	for (let name in sort(lsdir('/sys/class/leds') ?? [])) {
		let dir = `/sys/class/leds/${name}`, trigger = parse.trigger(read(`${dir}/trigger`));

		res[name] = {
			trigger: trigger.current,
			triggers: trigger.available,
			brightness: num(`${dir}/brightness`),
			max: num(`${dir}/max_brightness`)
		};
	}

	return res;
};

export function misc() {
	let rtc = list('/sys/class/rtc')[0], dir = `/sys/class/rtc/${rtc}`;

	return {
		rtc: rtc ? { name: read(`${dir}/name`), date: read(`${dir}/date`), time: read(`${dir}/time`) } : null,
		watchdog: length(list('/sys/class/watchdog')) > 0
	};
};
