// SPDX-License-Identifier: GPL-2.0-or-later
module networkinterfaces

import encoding.binary
import time

fn test_traffic_interval_checks_whole_seconds() ! {
	assert traffic_interval('1')! == 1
	assert traffic_interval('10')! == 10
	for invalid in ['', '0', '11', '1.5', '1 ', '-1', '+1', '18446744073709551616'] {
		if _ := traffic_interval(invalid) {
			assert false, 'accepted an invalid network sampling duration'
		}
	}
}

fn test_network_traffic_delta_preserves_link_order_and_all_counter_columns() ! {
	lo := link_message(1, 'lo')
	eth := link_message(2, 'eth0')
	idle := TrafficInterface{name: 'lo'}
	first := TrafficInterface{
		name: 'eth0'
		receive: ReceiveCounters{0, 2, 3, 4, 5, 6, 7, 8}
		transmit: TransmitCounters{9, 10, 11, 12, 13, 14, 15, 16}
	}
	last := TrafficInterface{
		name: 'eth0'
		receive: ReceiveCounters{0xffffffffffffffff, 4, 6, 8, 10, 12, 14, 16}
		transmit: TransmitCounters{18, 20, 22, 24, 26, 28, 30, 32}
	}
	before := decode_traffic_sample([eth, lo], TrafficInventory{interfaces: [first, idle]}, [lo, eth], 10)!
	after := decode_traffic_sample([lo, eth], TrafficInventory{interfaces: [idle, last]}, [eth, lo],
		10 + 1301 * u64(time.millisecond))!
	result := compare_traffic_samples(before, after)!
	assert result.version == 1 && result.elapsed_ms == 1301
	assert result.interfaces == [TrafficDeltaInterface{index: 1, name: 'lo'}, TrafficDeltaInterface{
		index:    2
		name:     'eth0'
		receive:  ReceiveCounters{0xffffffffffffffff, 2, 3, 4, 5, 6, 7, 8}
		transmit: first.transmit
	}]
}

fn test_network_traffic_delta_refuses_inconsistent_samples() ! {
	lo := link_message(1, 'lo')
	mut eth := link_message(2, 'eth0')
	binary.little_endian_put_u16_at(mut eth, 1, 2)
	put_attribute(mut eth, 1, [u8(2), 1, 2, 3, 4, 5])
	stable := [lo, eth]
	mut changed_mac := link_message(2, 'eth0')
	binary.little_endian_put_u16_at(mut changed_mac, 1, 2)
	put_attribute(mut changed_mac, 1, [u8(2), 1, 2, 3, 4, 6])
	idle := TrafficInterface{name: 'lo'}
	first := TrafficInterface{name: 'eth0', transmit: TransmitCounters{collisions: 4}}
	traffic := TrafficInventory{interfaces: [idle, first]}
	time_before := u64(time.second)
	time_after := 2 * time_before
	before := decode_traffic_sample(stable, traffic, stable, time_before)!
	for invalid in [[lo, changed_mac], [lo, link_message(3, 'eth0')], [lo, link_message(2, 'new')]] {
		if _ := decode_traffic_sample(stable, traffic, invalid, time_after) {
			assert false, 'accepted an identity change within one sample'
		}
	}
	if _ := decode_traffic_sample(stable, TrafficInventory{interfaces: [idle, idle]}, stable, time_before) {
		assert false, 'accepted duplicate traffic rows'
	}
	replaced := decode_traffic_sample([lo, changed_mac], traffic, [lo, changed_mac], time_after)!
	restarted := decode_traffic_sample(stable, TrafficInventory{interfaces: [idle, TrafficInterface{name: 'eth0'}]},
		stable, time_after)!
	for invalid in [before, replaced, restarted] {
		if _ := compare_traffic_samples(before, invalid) {
			assert false, 'accepted an incomparable traffic sample'
		}
	}
}
