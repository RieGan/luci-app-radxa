// Fan curve and kernel hand-over logic. No I/O.

// Trip temperatures (millidegrees) while the daemon drives the fan. If it dies,
// the kernel takes the fan back at the first one.
export const TRIP_FIRST = 80000;
export const TRIP_REST = 85000;

export const DEFAULT_CURVE = [ '45:1', '55:2', '62:3', '68:4', '73:5', '78:6' ];

const HYSTERESIS = 3;
const HANDOVER_AT = 80;
const HANDOVER_CLEAR = 75;

// -> { points: [[temp, level], …] } or { error }
export function parse_curve(list, max_level) {
	max_level ??= 6;
	if (type(list) != 'array' || length(list) < 2 || length(list) > 6)
		return { error: 'fan curve needs 2 to 6 points' };

	let points = [];

	for (let item in list) {
		let m = match(item, /^([0-9][0-9]):([0-9])$/);
		if (!m)
			return { error: `invalid fan curve point "${item}"` };

		let temp = int(m[1]), level = int(m[2]);
		if (temp < 30 || temp > 80)
			return { error: `fan curve temperature ${temp} is outside 30-80` };
		if (level > max_level)
			return { error: `fan curve level ${level} is above ${max_level}` };

		let last = points[length(points) - 1];
		if (last && temp <= last[0])
			return { error: 'fan curve temperatures must be ascending' };
		if (last && level < last[1])
			return { error: 'fan curve levels must not decrease' };

		push(points, [ temp, level ]);
	}

	if (points[length(points) - 1][1] != max_level)
		return { error: `the last fan curve point must be level ${max_level}` };

	return { points };
};

// UCI section -> { mode, points, level, error }. Anything invalid means 'auto'.
export function parse_config(raw, max_level) {
	let mode = raw?.mode ?? 'auto';
	max_level ??= 6;

	if (mode == 'auto')
		return { mode };

	if (mode == 'curve') {
		let curve = parse_curve(raw.point ?? DEFAULT_CURVE, max_level);

		return curve.error ? { mode: 'auto', error: curve.error } : { mode, points: curve.points };
	}

	if (mode == 'manual') {
		if (!match(raw.level ?? '', /^[0-9]$/) || int(raw.level) < 1 || int(raw.level) > max_level)
			return { mode: 'auto', error: `manual fan level must be 1 to ${max_level}` };

		return { mode, level: int(raw.level) };
	}

	return { mode: 'auto', error: `unknown fan mode "${mode}"` };
};

function level_at(points, temp) {
	let level = 0;

	for (let p in points)
		if (temp >= p[0])
			level = p[1];

	return level;
}

// Next level for `temp`; `current` is null when the daemon has just taken over.
export function step(points, temp, current) {
	let up = level_at(points, temp);
	if (current == null || up >= current)
		return up;

	// Leave a level only once the temperature is HYSTERESIS below its point.
	let down = 0;
	for (let p in points)
		if (temp > p[0] - HYSTERESIS)
			down = p[1];

	return min(current, down);
};

// Who drives the fan now: { owner: 'kernel'|'daemon', level, handover }.
// `state` is the previous return value (or null).
export function control(cfg, temp, state) {
	if (cfg.mode == 'auto' || temp == null)
		return { owner: 'kernel', handover: false };

	if (cfg.mode == 'curve')
		return {
			owner: 'daemon',
			handover: false,
			level: step(cfg.points, temp, state?.owner == 'daemon' ? state.level : null)
		};

	if (temp >= HANDOVER_AT || (state?.handover && temp >= HANDOVER_CLEAR))
		return { owner: 'kernel', handover: true };

	return { owner: 'daemon', handover: false, level: cfg.level };
};

// [{ index, type, temp }] -> the active trips with their raised temperature,
// coolest first. Critical and passive trips are never included.
export function raised_trips(trips) {
	let active = sort(filter(trips, (t) => t.type == 'active' && t.temp != null),
		(a, b) => a.temp - b.temp);

	return map(active, (t, i) => ({
		index: t.index,
		temp: t.temp,
		raised: max(t.temp, i ? TRIP_REST : TRIP_FIRST)
	}));
};

// The kernel only acts on trip crossings, so the fan must be left at a level that
// matches the temperature: off below the first trip, otherwise at least one level
// per crossed trip.
export function release_level(trips, temp, current, max_level) {
	if (temp == null)
		return max_level;

	let crossed = length(filter(trips, (t) => temp * 1000 >= t.temp));

	return crossed ? min(max_level, max(crossed, current ?? 0)) : 0;
};
