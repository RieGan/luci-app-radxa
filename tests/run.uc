// Unit tests for the pure modules. Run from the repo root:
//   ucode -L luci-app-radxa/root/usr/share/ucode tests/run.uc
'use strict';

import { readfile } from 'fs';
import * as alarm from 'radxa.alarm';
import * as boards from 'radxa.boards';
import * as config from 'radxa.config';
import * as fan from 'radxa.fan';
import * as history from 'radxa.history';
import * as parse from 'radxa.parse';

let failures = 0, count = 0;

function eq(got, want, what) {
	let a = sprintf('%J', got), b = sprintf('%J', want);
	if (a != b)
		die(`${what ? what + ': ' : ''}expected ${b}, got ${a}`);
}

function test(name, fn) {
	count++;
	try {
		fn();
		print(`ok   ${name}\n`);
	}
	catch (e) {
		failures++;
		print(`FAIL ${name}\n     ${e.message}\n`);
	}
}

const fixture = (name) => readfile(`tests/fixtures/${name}`);

const rock = boards.get('radxa,rock-5b-plus');
const PLATFORM = '/sys/devices/platform';

// boards --------------------------------------------------------------------

test('boards: USB path to key', () => {
	eq(boards.usb_key(`${PLATFORM}/fc800000.usb/usb2/2-1/2-1.4`), 'fc800000.usb:1.4');
	eq(boards.usb_key(`${PLATFORM}/fc400000.usb/xhci-hcd.4.auto/usb6/6-1`), 'fc400000.usb:1', 'extra xhci component');
	eq(boards.usb_key(`${PLATFORM}/fc400000.usb/xhci-hcd.4.auto/usb6`), 'fc400000.usb:', 'root hub');
	eq(boards.usb_key('/sys/devices/pci0000:00/0000:00:14.0/usb1/1-2/1-2.3'), '0000:00:14.0:2.3', 'PCI controller');
	eq(boards.usb_key('/sys/devices/virtual/net/lo'), null);
	eq(boards.usb_key(null), null);
});

test('boards: USB key to label', () => {
	eq(boards.usb_label(rock, 'fc400000.usb:1'), 'USB 3.0 Type-A, port A');
	for (let key in [ 'fcd00000.usb:1', 'fc880000.usb:1', 'fc8c0000.usb:1' ])
		eq(boards.usb_label(rock, key), 'USB 3.0 Type-A, port B', key);
	eq(boards.usb_label(rock, 'fc800000.usb:1.1'), 'USB 2.0 Type-A 1');
	eq(boards.usb_label(rock, 'fc800000.usb:1.2'), 'USB 2.0 Type-A 2');
	eq(boards.usb_label(rock, 'fc800000.usb:1.3'), 'Onboard Wi‑Fi/Bluetooth');
	eq(boards.usb_label(rock, 'fc800000.usb:1.4'), 'M.2 B-key (modem slot)');
	eq(boards.usb_label(rock, 'fc800000.usb:1'), 'Onboard USB hub');
	eq(boards.usb_label(rock, 'fc800000.usb:1.4.1'), null, 'device behind a mapped port');
	eq(boards.usb_label(boards.get('radxa,other'), 'fc800000.usb:1.4'), null, 'unknown board');
});

test('boards: PCI domain to label', () => {
	eq(boards.pcie_label(rock, '0000'), 'M.2 M-key 1');
	eq(boards.pcie_label(rock, '0001'), 'M.2 M-key 2');
	eq(boards.pcie_label(rock, '0002'), 'Onboard Wi‑Fi');
	eq(boards.pcie_label(rock, '0004'), 'Onboard 2.5G Ethernet');
	eq(boards.pcie_label(rock, '0003'), null);
});

// parse ---------------------------------------------------------------------

test('parse: numbers, missing files stay null', () => {
	eq(parse.num('42\n'), 42);
	eq(parse.num('-3.5'), -3.5);
	eq(parse.num(''), null);
	eq(parse.num(null), null);
	eq(parse.num('12abc'), null);
	eq(parse.celsius('55461'), 55.5);
	eq(parse.celsius(null), null);
});

test('parse: CPU load between two /proc/stat reads', () => {
	let a = parse.cpu_times(fixture('stat_1.txt')), b = parse.cpu_times(fixture('stat_2.txt'));
	eq(parse.cpu_percent(a.cpu, b.cpu), 33.3);
	eq(parse.cpu_percent(a.cpu0, b.cpu0), 50.0);
	eq(parse.cpu_percent(null, b.cpu), null);
	eq(parse.cpu_percent(b.cpu, b.cpu), null, 'no time passed');
});

test('parse: memory', () => {
	let m = parse.meminfo('MemTotal:        1000 kB\nMemFree:          100 kB\nMemAvailable:    750 kB\n');
	eq([ m.total, m.available, m.percent ], [ 1024000, 768000, 25.0 ]);
	eq(parse.meminfo(''), null);
});

test('parse: diskstats and rates', () => {
	let d = parse.diskstats(fixture('diskstats.txt'));
	eq(d.nvme1n1, { read: 15346 * 512, write: 1896 * 512 });
	eq(parse.rate(1000, 6000, 5), 1000);
	eq(parse.rate(6000, 1000, 5), null, 'counter reset');
	eq(parse.rate(null, 1000, 5), null);
});

test('parse: mounts, one per device, only block devices', () => {
	let m = parse.mounts(fixture('mounts.txt'));
	eq(map(m, (x) => x.mount), [ '/rom', '/overlay', '/mnt/storage', '/mnt/data' ]);
	eq(map(m, (x) => x.readonly), [ true, false, false, false ]);
	eq(parse.mounts('/dev/sda1 /mnt/my\\040disk ext4 rw 0 0\n')[0].mount, '/mnt/my disk');
});

test('parse: df', () => {
	let d = parse.df(fixture('df.txt') + '/dev/sda1  100  60  20  75% /mnt/my disk\n');
	eq(d['/rom'].percent, 100.0);
	eq(d['/overlay'].size, 122091456 * 1024);
	eq(d['/mnt/my disk'].percent, 75.0);
});

test('parse: LED trigger list', () => {
	eq(parse.trigger('none timer [mmc0] phy0rx'), { current: 'mmc0', available: [ 'none', 'timer', 'mmc0', 'phy0rx' ] });
	eq(parse.trigger(null), { current: null, available: [] });
});

const X2_SLOT = { max_speed: '8.0 GT/s PCIe', max_width: 2 };

test('parse: PCIe x4 card in an x2 slot is not below maximum', () => {
	eq(parse.pcie_below_max({ speed: '8.0 GT/s PCIe', width: 2, max_speed: '8.0 GT/s PCIe', max_width: 4 }, X2_SLOT), false);
});

test('parse: PCIe below maximum only when slot and card support more', () => {
	eq(parse.pcie_below_max({ speed: '8.0 GT/s PCIe', width: 1, max_speed: '8.0 GT/s PCIe', max_width: 4 }, X2_SLOT), true, 'width');
	eq(parse.pcie_below_max({ speed: '2.5 GT/s PCIe', width: 2, max_speed: '8.0 GT/s PCIe', max_width: 4 }, X2_SLOT), true, 'speed');
	eq(parse.pcie_below_max({ speed: '2.5 GT/s PCIe', width: 1, max_speed: '2.5 GT/s PCIe', max_width: 1 },
		{ max_speed: '5.0 GT/s PCIe', max_width: 1 }), false, 'slow card in a faster slot');
	eq(parse.pcie_below_max({ speed: 'Unknown', width: 2, max_speed: '8.0 GT/s PCIe', max_width: 2 }, X2_SLOT), false);
	eq(parse.pcie_below_max({ speed: '2.5 GT/s PCIe', width: 1 }, null), false, 'no slot data');
});

test('parse: link partner hint', () => {
	eq(parse.link_modes(json(fixture('network_device.json'))),
		{ port_max: 2500, partner_max: 100, best_common: 100, partner_limits: true });
	eq(parse.link_modes({ 'link-supported': [ '1000baseT-F' ], 'link-advertising': [ '1000baseT-F' ],
		'link-partner-advertising': [ '1000baseT-F', '2500baseT-F' ] }).partner_limits, false);
	eq(parse.link_modes(null), { port_max: null, partner_max: null, best_common: null, partner_limits: false });
});

test('parse: nvme smart-log', () => {
	let s = parse.smart(fixture('smart.json'));
	eq(s.critical_warning, 0);
	eq(type(s.percent_used), 'int');
	eq(type(s.media_errors), 'int');
	eq(type(s.power_on_hours), 'int');
	eq(parse.smart(''), null);
	eq(parse.smart('NVMe status: error'), null);
	eq(parse.smart('{"critical_warning":{"value":4},"percent_used":1}').critical_warning, 4);
});

// fan -----------------------------------------------------------------------

const curve = (list) => fan.parse_curve(list).points;
const DEFAULT = curve(fan.DEFAULT_CURVE);

test('fan: default curve is valid', () => {
	eq(length(DEFAULT), 6);
	eq(fan.parse_config({ mode: 'curve' }).points, DEFAULT);
});

test('fan: curve steps up at each point, without interpolation', () => {
	eq(map([ 20, 44.9, 45, 54.9, 55, 62, 68, 73, 77.9, 78, 95 ], (t) => fan.step(DEFAULT, t, null)),
		[ 0, 0, 1, 1, 2, 3, 4, 5, 5, 6, 6 ]);
	eq(fan.step(DEFAULT, 70, 1), 4, 'several steps at once');
});

test('fan: steps down only 3 °C below the point', () => {
	eq(fan.step(DEFAULT, 61, 3), 3);
	eq(fan.step(DEFAULT, 59.1, 3), 3);
	eq(fan.step(DEFAULT, 59, 3), 2);
	eq(fan.step(DEFAULT, 43, 1), 1);
	eq(fan.step(DEFAULT, 42, 1), 0);
	eq(fan.step(DEFAULT, 40, 6), 0, 'large drop');
	eq(fan.step(DEFAULT, 53, 6), 2, 'large drop still keeps the hysteresis of the lower point');
});

test('fan: invalid curves are rejected', () => {
	let bad = {
		'one point': [ '78:6' ],
		'seven points': [ '30:0', '35:1', '40:2', '45:3', '50:4', '55:5', '60:6' ],
		'descending temperature': [ '60:2', '50:6' ],
		'equal temperature': [ '60:2', '60:6' ],
		'decreasing level': [ '40:3', '50:2', '60:6' ],
		'last level is not 6': [ '40:3', '60:5' ],
		'too cold': [ '29:1', '60:6' ],
		'too hot': [ '40:1', '81:6' ],
		'level above 6': [ '40:1', '60:7' ],
		'not a point': [ '40:1; reboot', '60:6' ],
		'empty': []
	};
	for (let name, list in bad) {
		eq(type(fan.parse_curve(list).error), 'string', name);
		let cfg = fan.parse_config({ mode: 'curve', point: list });
		eq([ cfg.mode, type(cfg.error) ], [ 'auto', 'string' ], name);
	}
	eq(type(fan.parse_curve('40:1').error), 'string', 'not a list');
});

test('fan: invalid mode or manual level falls back to auto', () => {
	for (let level in [ null, '0', '7', 'x', '1;' ]) {
		let cfg = fan.parse_config({ mode: 'manual', level });
		eq([ cfg.mode, type(cfg.error) ], [ 'auto', 'string' ], level);
	}
	eq(fan.parse_config({ mode: 'manual', level: '4' }), { mode: 'manual', level: 4 });
	eq(fan.parse_config({ mode: 'off' }).mode, 'auto');
	eq(fan.parse_config(null), { mode: 'auto' });
});

test('fan: manual mode hands over at 80 °C and returns below 75 °C', () => {
	let cfg = { mode: 'manual', level: 2 }, st = null, owners = [];
	for (let t in [ 60, 79.9, 80, 90, 78, 75, 74.9, 79 ]) {
		st = fan.control(cfg, t, st);
		push(owners, st.owner);
	}
	eq(owners, [ 'daemon', 'daemon', 'kernel', 'kernel', 'kernel', 'kernel', 'daemon', 'daemon' ]);
});

test('fan: kernel keeps the fan in auto mode or without a temperature', () => {
	eq(fan.control({ mode: 'auto' }, 50, null).owner, 'kernel');
	eq(fan.control({ mode: 'manual', level: 3 }, null, null).owner, 'kernel');
	eq(fan.control({ mode: 'curve', points: DEFAULT }, null, null).owner, 'kernel');
});

test('fan: curve state keeps its hysteresis between samples', () => {
	let cfg = { mode: 'curve', points: DEFAULT }, st = null, levels = [];
	for (let t in [ 56, 53, 52, 85 ]) {
		st = fan.control(cfg, t, st);
		push(levels, st.level);
	}
	eq(levels, [ 2, 2, 1, 6 ]);
});

test('fan: only active trips are raised', () => {
	let trips = [
		{ index: 0, type: 'critical', temp: 115000 },
		{ index: 1, type: 'active', temp: 55000 },
		{ index: 2, type: 'active', temp: 65000 },
		{ index: 3, type: 'passive', temp: 85000 }
	];
	eq(map(fan.raised_trips(trips), (t) => [ t.index, t.temp, t.raised ]),
		[ [ 1, 55000, 80000 ], [ 2, 65000, 85000 ] ]);
});

test('fan: level left behind for the kernel', () => {
	let trips = [ { index: 1, temp: 55000 }, { index: 2, temp: 65000 } ];
	eq(fan.release_level(trips, 50, 4, 6), 0, 'below the first trip');
	eq(fan.release_level(trips, 60, 4, 6), 4);
	eq(fan.release_level(trips, 70, 0, 6), 2, 'at least one level per crossed trip');
	eq(fan.release_level(trips, null, 1, 6), 6, 'unknown temperature');
});

// alarm ---------------------------------------------------------------------

const LIMITS = { cpu_temp: 80, nvme_temp: 70, disk_used: 90, link: true };
const msgs = (events) => map(events, (e) => `${e.prio}: ${e.msg}`);

test('alarm: temperature needs 3 samples and clears 5 °C below', () => {
	let a = alarm.create(LIMITS), log = [];
	let feed = (v) => push(log, ...msgs(a.temps({ cpu: { label: 'CPU', kind: 'cpu', value: v } })));
	for (let v in [ 81, 81, 79, 81, 81 ])
		feed(v);
	eq(log, [], 'interrupted runs');
	feed(82);
	feed(83);
	eq(log, [ 'warning: CPU temperature high: 82.0 °C (limit 80 °C)' ]);
	feed(75.1);
	eq(length(log), 1);
	feed(75);
	feed(74);
	eq(log[1], 'notice: CPU temperature back to normal: 75.0 °C');
	eq(length(log), 2);
});

test('alarm: changing the limit gives one warning and one clear', () => {
	let a = alarm.create({ ...LIMITS, cpu_temp: 40 }), log = [];
	let feed = () => push(log, ...msgs(a.temps({ cpu: { label: 'CPU', kind: 'cpu', value: 55 } })));
	for (let i = 0; i < 6; i++)
		feed();
	eq(length(log), 1);
	eq(a.active(), [ 'CPU: temperature above limit' ]);
	a.set_limits(LIMITS);
	for (let i = 0; i < 6; i++)
		feed();
	eq(length(log), 2);
	eq(a.active(), []);
});

test('alarm: disk usage clears 2 % below, initial state is silent', () => {
	let a = alarm.create(LIMITS);
	eq(a.disks({ '/a': 95, '/b': 50 }), []);
	eq(msgs(a.disks({ '/a': 95, '/b': 90.5 })), [ 'warning: /b is 90.5 % full (limit 90 %)' ]);
	eq(a.disks({ '/a': 95, '/b': 88.1 }), []);
	eq(msgs(a.disks({ '/a': 95, '/b': 88 })), [ 'notice: /b usage back to normal: 88.0 %' ]);
});

test('alarm: link edges and speed change', () => {
	let a = alarm.create(LIMITS), port = (up, speed) => msgs(a.links({ eth0: { up, speed } }));
	eq(port(false, null), [], 'initial state');
	eq(port(true, 1000), [ 'notice: eth0 link up (1000 Mb/s)' ]);
	eq(port(true, 1000), []);
	eq(port(true, 100), [ 'notice: eth0 speed changed from 1000 to 100 Mb/s' ]);
	eq(port(false, null), [ 'warning: eth0 link down' ]);
	a.set_limits({ ...LIMITS, link: false });
	eq(port(true, 100), [], 'switched off');
});

test('alarm: NVMe warning bits and media errors', () => {
	let a = alarm.create(LIMITS);
	let feed = (w, e) => msgs(a.nvme({ nvme0: { label: 'nvme0', critical_warning: w, media_errors: e } }));
	eq(feed(0, 7), []);
	eq(feed(0, 7), []);
	eq(feed(4, 9), [ 'err: nvme0 reports critical warning 0x04', 'err: nvme0 media errors rose from 7 to 9' ]);
	eq(feed(4, 9), []);
	eq(feed(0, 9), [ 'notice: nvme0 critical warning cleared' ]);
});

test('alarm: device disappears and returns', () => {
	let a = alarm.create(LIMITS);
	eq(a.devices({ x: 'Slot 1' }), []);
	eq(msgs(a.devices({})), [ 'warning: Slot 1 disappeared' ]);
	eq(a.devices({}), []);
	eq(a.active(), [ 'Slot 1: disappeared' ]);
	eq(msgs(a.devices({ x: 'Slot 1', y: 'Slot 2' })), [ 'notice: Slot 1 is back' ]);
});

// history -------------------------------------------------------------------

test('history: length limit, new series, save and load', () => {
	let h = history.create(1), t = 1000000;
	for (let i = 0; i < 100; i++)
		h.push(t + i * 60, i < 50 ? { a: i } : { a: i, b: 1 });
	let v = h.view(t + 99 * 60, 1, 720);
	eq(v.series, [ 'a', 'b' ]);
	eq(length(v.points), 61);
	eq(v.points[60], [ t + 99 * 60, 99, 1 ]);

	let copy = history.create(1);
	eq(copy.load(json(sprintf('%J', h.dump())), t + 99 * 60), true);
	eq(copy.view(t + 99 * 60, 1, 720), v);
	eq(copy.load(null, t), false);
	eq(copy.load({ series: 1, points: [] }, t), false);
});

test('history: averaged down for long ranges', () => {
	let h = history.create(72), t = 1200000;
	for (let i = 0; i < 4320; i++)
		h.push(t + i * 60, { a: i % 2 ? 10 : 20 });
	let v = h.view(t + 4319 * 60, 72, 720);
	eq(v.step, 360);
	eq(length(v.points) <= 721, true);
	eq(v.points[5][1], 15.0);
});

test('history: points from the future are dropped when the clock steps back', () => {
	let h = history.create(1);
	h.push(5000, { a: 1 });
	h.push(1000, { a: 2 });
	eq(h.dump().points, [ [ 1000, 2 ] ]);
});

// config --------------------------------------------------------------------

test('config: defaults and range checks', () => {
	let errors = [], c = config.general(null, errors);
	eq(c, { interval: 5, history_hours: 24, alerts: { cpu_temp: 80, nvme_temp: 70, disk_used: 90, link: true } });
	eq(errors, []);
	c = config.general({ main: { interval: '1', history_hours: '72' }, alerts: { cpu_temp: '40;', link: '0' } }, errors);
	eq([ c.interval, c.history_hours, c.alerts.cpu_temp, c.alerts.link ], [ 5, 72, 80, false ]);
	eq(length(errors), 2);
});

const POLICIES = [ { name: 'policy0', governors: [ 'performance', 'schedutil' ],
	min: 1008000, max: 1800000, hw_min: 1008000, hw_max: 1800000 } ];

test('config: CPU values must be offered by the kernel', () => {
	let check = (cpu) => { let e = []; return [ config.cpu({ cpu }, POLICIES, e), length(e) ]; };
	eq(check({}), [ {}, 0 ]);
	eq(check({ policy0_governor: 'performance', policy0_max_freq: '1416000' }),
		[ { policy0: { governor: 'performance', max_freq: 1416000 } }, 0 ]);
	eq(check({ policy0_governor: 'ondemand' }), [ {}, 1 ]);
	eq(check({ policy0_max_freq: '1000000' }), [ {}, 1 ]);
	eq(check({ policy0_max_freq: '9000000' }), [ {}, 1 ]);
	eq(check({ policy0_max_freq: '1416000\n' }), [ {}, 1 ]);
});

test('config: LEDs must exist, path traversal is rejected', () => {
	let known = { 'blue:status': { triggers: [ 'none', 'heartbeat' ], max: 1 }, taken: { triggers: [ 'none' ], max: 1 } };
	let check = (led) => {
		let e = [];
		return [ config.leds({ a: { '.type': 'led', ...led } }, known, [ 'taken' ], e), length(e) ];
	};
	eq(check({ name: 'blue:status', trigger: 'heartbeat', brightness: '1' }), [ { 'blue:status': { trigger: 'heartbeat' } }, 0 ]);
	eq(check({ name: 'blue:status', brightness: '1' }), [ { 'blue:status': { trigger: 'none', brightness: 1 } }, 0 ]);
	for (let bad in [ { name: '../../class/thermal' }, { name: '' }, {}, { name: 'taken', brightness: '1' },
			{ name: 'blue:status', trigger: 'evil' }, { name: 'blue:status', brightness: '2' },
			{ name: 'blue:status', brightness: '-1' } ])
		eq(check(bad), [ {}, 1 ], sprintf('%J', bad));
});

test('config: removing an option restores the value from before', () => {
	let cur = { policy0: { governor: 'schedutil', max_freq: 1800000 } };
	let r = config.changes({ policy0: { governor: 'performance' } }, {}, cur);
	eq(r, { writes: [ [ 'policy0', { governor: 'performance' } ] ], original: { policy0: { governor: 'schedutil' } } });

	cur.policy0.governor = 'performance';
	r = config.changes({ policy0: { governor: 'performance' } }, r.original, cur);
	eq(r, { writes: [], original: { policy0: { governor: 'schedutil' } } }, 'no change');

	r = config.changes({}, r.original, cur);
	eq(r, { writes: [ [ 'policy0', { governor: 'schedutil' } ] ], original: {} });

	cur.policy0.governor = 'powersave';
	eq(config.changes({}, {}, cur), { writes: [], original: {} }, 'never touched');
});

test('config: an LED gets its trigger and brightness back', () => {
	let r = config.changes({ led: { trigger: 'heartbeat' } }, {}, { led: { trigger: 'none', brightness: 1 } }, true);
	eq(r.original, { led: { trigger: 'none', brightness: 1 } });
	eq(config.changes({}, r.original, { led: { trigger: 'heartbeat', brightness: 0 } }, true).writes,
		[ [ 'led', { trigger: 'none', brightness: 1 } ] ]);
});

print(`\n${count - failures}/${count} passed\n`);
exit(failures ? 1 : 0);
