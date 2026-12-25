// Ring of samples held in RAM. No I/O.
// A point is [timestamp, value of series[0], value of series[1], …].

import { round1 } from 'radxa.parse';

const MAX_SERIES = 48;

export const STEP = 60;

export function create(hours) {
	let series = [], points = [];

	function trim_old(now) {
		let cutoff = now - hours * 3600;

		// The clock can step back (time sync after boot): drop points from the future.
		while (length(points) && points[length(points) - 1][0] > now)
			pop(points);
		while (length(points) && points[0][0] < cutoff)
			shift(points);
	}

	return {
		set_hours: function(h) {
			hours = h;
		},

		push: function(now, values) {
			trim_old(now);

			for (let name in keys(values))
				if (!(name in series) && length(series) < MAX_SERIES)
					push(series, name);

			push(points, [ now, ...map(series, (name) => values[name]) ]);
		},

		dump: function() {
			return { series, points };
		},

		load: function(data, now) {
			if (type(data?.series) != 'array' || type(data?.points) != 'array')
				return false;

			series = filter(data.series, (s) => type(s) == 'string');
			points = filter(data.points, (p) => type(p) == 'array' && type(p[0]) == 'int');
			trim_old(now);

			return true;
		},

		// The last `h` hours, averaged down to about `limit` points.
		view: function(now, h, limit) {
			h = min(h, hours);

			let cutoff = now - h * 3600;
			let width = max(STEP, int((h * 3600 + limit - 1) / limit));
			let selected = filter(points, (p) => p[0] >= cutoff && p[0] <= now);

			if (width == STEP)
				return { series, points: selected, step: STEP };

			let res = [], bucket = null, group = [];
			let flush = function() {
				if (!length(group))
					return;

				let out = [ group[length(group) / 2][0] ];
				for (let i = 1; i <= length(series); i++) {
					let sum = 0.0, n = 0;
					for (let p in group)
						if (p[i] != null) {
							sum += p[i];
							n++;
						}
					push(out, n ? round1(sum / n) : null);
				}
				push(res, out);
				group = [];
			};

			for (let p in selected) {
				let id = p[0] / width;
				if (id != bucket)
					flush();
				bucket = id;
				push(group, p);
			}
			flush();

			return { series, points: res, step: width };
		}
	};
};
