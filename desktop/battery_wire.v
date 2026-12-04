// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module main

// Settings receives a bounded snapshot in the native app build payload. Keep
// the fixed application headers compatible with earlier desktop and app builds.
const battery_snapshot_header_size = 51
const battery_snapshot_sample_size = 10

fn encode_battery_snapshot(cache &BatteryCache) []u8 {
	history := &cache.history
	reading := cache.reading
	mut out := []u8{cap: battery_snapshot_header_size + history.count * battery_snapshot_sample_size}
	wire_put_u8(mut out, u8(history.count))
	wire_put_i32(mut out, reading.percent)
	wire_put_u8(mut out, u8(reading.source))
	wire_put_u8(mut out, u8(reading.status))
	wire_put_u64(mut out, reading.to_empty_s)
	wire_put_u64(mut out, reading.to_full_s)
	wire_put_u8(mut out, if reading.mains { 1 } else { 0 })
	wire_put_u8(mut out, if reading.mains_online { 1 } else { 0 })
	wire_put_u64(mut out, history.observed_ms)
	wire_put_u64(mut out, history.last_valid_ms)
	wire_put_u8(mut out, u8(history.trend))
	wire_put_u8(mut out, u8(history.discharge_percent))
	wire_put_u64(mut out, history.discharge_started_ms)
	for index in 0 .. history.count {
		sample := history.sample(index)
		wire_put_u64(mut out, sample.at_ms)
		wire_put_u8(mut out, u8(sample.percent))
		wire_put_u8(mut out, if sample.connected { 1 } else { 0 })
	}
	return out
}

fn decode_battery_snapshot(payload []u8) !BatteryCache {
	mut wire := WireReader{ data: payload }
	count := int(wire.take_u8()!)
	if count == 0 || count > battery_history_capacity
		|| payload.len != battery_snapshot_header_size + count * battery_snapshot_sample_size {
		return error('invalid battery snapshot size')
	}
	percent := wire.take_i32()!
	source := wire.take_u8()!
	status := wire.take_u8()!
	to_empty_s := wire.take_u64()!
	to_full_s := wire.take_u64()!
	mains := wire.take_u8()!
	mains_online := wire.take_u8()!
	observed_ms := wire.take_u64()!
	last_valid_ms := wire.take_u64()!
	trend := wire.take_u8()!
	discharge_percent := int(wire.take_u8()!)
	discharge_started_ms := wire.take_u64()!
	if percent < battery_io || percent > 100 || source > u8(BatterySource.supply)
		|| status > u8(BatteryStatus.full) || mains > 1 || mains_online > 1
		|| last_valid_ms > observed_ms || (percent >= 0 && last_valid_ms != observed_ms)
		|| trend > u8(BatteryTrend.charging) || discharge_percent > 100
		|| discharge_started_ms > last_valid_ms {
		return error('invalid battery snapshot state')
	}
	mut cache := BatteryCache{
		polled_ms:   observed_ms
		initialized: true
		value:       percent
		reading:     BatteryReading{
			percent:      percent
			source:       unsafe { BatterySource(source) }
			status:       unsafe { BatteryStatus(status) }
			to_empty_s:   to_empty_s
			to_full_s:    to_full_s
			mains:        mains == 1
			mains_online: mains_online == 1
		}
		history:     BatteryHistory{
			initialized:          true
			contiguous:           percent >= 0
			observed_ms:          observed_ms
			last_valid_ms:        last_valid_ms
			trend:                unsafe { BatteryTrend(trend) }
			discharge_percent:    discharge_percent
			discharge_started_ms: discharge_started_ms
		}
	}
	mut previous_ms := u64(0)
	for _ in 0 .. count {
		at_ms := wire.take_u64()!
		sample_percent := int(wire.take_u8()!)
		connected := wire.take_u8()!
		if at_ms < previous_ms || at_ms > last_valid_ms || sample_percent > 100 || connected > 1 {
			return error('invalid battery snapshot sample')
		}
		cache.history.append(at_ms, sample_percent, connected == 1)
		cache.history.last_percent = sample_percent
		previous_ms = at_ms
	}
	if percent >= 0 && cache.history.last_percent != percent {
		return error('invalid battery snapshot level')
	}
	return cache
}
