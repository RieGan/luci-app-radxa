// Physical port names per board. No I/O.

const BOARDS = {
	'radxa,rock-5b-plus': {
		usb: [
			{ id: 'usb3a', label: 'USB 3.0 Type-A, port A', keys: [ 'fc400000.usb:1' ] },
			// One physical port: SuperSpeed half and USB 2.0 halves.
			{ id: 'usb3b', label: 'USB 3.0 Type-A, port B',
			  keys: [ 'fcd00000.usb:1', 'fc880000.usb:1', 'fc8c0000.usb:1' ] },
			{ id: 'usb2_1', label: 'USB 2.0 Type-A 1', keys: [ 'fc800000.usb:1.1' ] },
			{ id: 'usb2_2', label: 'USB 2.0 Type-A 2', keys: [ 'fc800000.usb:1.2' ] },
			{ id: 'bt', label: 'Onboard Wi‑Fi/Bluetooth', keys: [ 'fc800000.usb:1.3' ] },
			{ id: 'm2b', label: 'M.2 B-key (modem slot)', keys: [ 'fc800000.usb:1.4' ] },
			{ id: 'hub', label: 'Onboard USB hub', keys: [ 'fc800000.usb:1' ] }
		],
		pcie: [
			{ id: 'm2m1', label: 'M.2 M-key 1', domain: '0000' },
			{ id: 'm2m2', label: 'M.2 M-key 2', domain: '0001' },
			{ id: 'wifi', label: 'Onboard Wi‑Fi', domain: '0002' },
			{ id: 'eth', label: 'Onboard 2.5G Ethernet', domain: '0004' }
		],
		unavailable: [ { id: 'usbc', label: 'USB-C' } ],
		phy_label: '2.5G Ethernet'
	}
};

const GENERIC = { usb: [], pcie: [], unavailable: [], phy_label: null };

export function get(name) {
	return BOARDS[name] ?? GENERIC;
};

// "/sys/devices/platform/fc400000.usb/xhci-hcd.4.auto/usb5/5-1/5-1.2" -> "fc400000.usb:1.2"
// Root hubs have an empty port path. null when the path is not a USB device.
export function usb_key(path) {
	let parts = split(path ?? '', '/');
	let root = null;

	for (let i = 1; i < length(parts); i++)
		if (match(parts[i], /^usb[0-9]+$/)) {
			root = i;
			break;
		}

	if (root == null)
		return null;

	let controller = parts[root - 1];
	if (match(controller, /^xhci-hcd\./) && root > 1)
		controller = parts[root - 2];

	let last = parts[length(parts) - 1];
	if (length(parts) - 1 == root)
		return controller + ':';

	let m = match(last, /^[0-9]+-([0-9.]+)$/);

	return m ? `${controller}:${m[1]}` : null;
};

export function usb_label(board, key) {
	for (let port in board.usb)
		if (key in port.keys)
			return port.label;

	return null;
};

export function pcie_label(board, domain) {
	for (let slot in board.pcie)
		if (slot.domain == domain)
			return slot.label;

	return null;
};
