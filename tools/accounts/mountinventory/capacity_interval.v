// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module mountinventory

import strconv
import time

pub struct CapacityInterval {
pub:
	version    int = 1
	elapsed_ms u64
	before     Capacity
	after      Capacity
}

struct CapacitySample {
	at_ns    u64
	capacity Capacity
}

fn capacity_interval_seconds(value string) !int {
	message := 'filesystem capacity sampling duration must be 1 to 10 seconds'
	for byte in value {
		if byte < `0` || byte > `9` { return error(message) }
	}
	parsed := strconv.parse_uint(value, 10, 8) or { return error(message) }
	if parsed < 1 || parsed > 10 { return error(message) }
	return int(parsed)
}

fn capacity_interval_report(before CapacitySample, after CapacitySample) !CapacityInterval {
	if after.at_ns <= before.at_ns || after.at_ns - before.at_ns < u64(time.millisecond) {
		return error('filesystem capacity sampling clock did not advance')
	}
	return CapacityInterval{
		elapsed_ms: (after.at_ns - before.at_ns) / u64(time.millisecond)
		before:     before.capacity
		after:      after.capacity
	}
}

pub fn sample_capacity_interval(path string, duration string) !CapacityInterval {
	validate_capacity_path(path)!
	seconds := capacity_interval_seconds(duration)!
	return read_capacity_interval(path, seconds)
}
