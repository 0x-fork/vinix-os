// SPDX-License-Identifier: GPL-2.0-or-later
module networkinterfaces

import strconv
import time

pub struct TrafficDelta {
pub:
	version    int = 1
	elapsed_ms u64
	interfaces []TrafficDeltaInterface
}

pub struct TrafficDeltaInterface {
pub:
	index    u32
	name     string
	receive  ReceiveCounters
	transmit TransmitCounters
}

struct TrafficSample {
	at_ns    u64
	links    []Interface
	counters []TrafficInterface
}

fn traffic_interval(value string) !int {
	message := 'network traffic sampling duration must be 1 to 10 seconds'
	for byte in value {
		if byte < `0` || byte > `9` { return error(message) }
	}
	seconds := strconv.parse_uint(value, 10, 8) or { return error(message) }
	if seconds < 1 || seconds > 10 { return error(message) }
	return int(seconds)
}

fn decode_traffic_sample(before [][]u8, traffic TrafficInventory, after [][]u8, at_ns u64) !TrafficSample {
	links := decode_inventory(before, [])!.interfaces
	verified := decode_inventory(after, [])!.interfaces
	if !matching_link_identities(links, verified) {
		return error('network interface identities changed during the traffic sample. Run the command again.')
	}
	counters := traffic_in_link_order(links, traffic) or {
		return error('network traffic counters do not match the sampled interfaces. Run the command again.')
	}
	return TrafficSample{at_ns: at_ns, links: links, counters: counters}
}

fn counter_delta(first u64, last u64) !u64 {
	if last < first { return error('network traffic counters went backwards. Run the command again.') }
	return last - first
}

fn receive_delta(first ReceiveCounters, last ReceiveCounters) !ReceiveCounters {
	return ReceiveCounters{
		bytes:      counter_delta(first.bytes, last.bytes)!
		packets:    counter_delta(first.packets, last.packets)!
		errors:     counter_delta(first.errors, last.errors)!
		dropped:    counter_delta(first.dropped, last.dropped)!
		fifo:       counter_delta(first.fifo, last.fifo)!
		frame:      counter_delta(first.frame, last.frame)!
		compressed: counter_delta(first.compressed, last.compressed)!
		multicast:  counter_delta(first.multicast, last.multicast)!
	}
}

fn transmit_delta(first TransmitCounters, last TransmitCounters) !TransmitCounters {
	return TransmitCounters{
		bytes:      counter_delta(first.bytes, last.bytes)!
		packets:    counter_delta(first.packets, last.packets)!
		errors:     counter_delta(first.errors, last.errors)!
		dropped:    counter_delta(first.dropped, last.dropped)!
		fifo:       counter_delta(first.fifo, last.fifo)!
		collisions: counter_delta(first.collisions, last.collisions)!
		carrier:    counter_delta(first.carrier, last.carrier)!
		compressed: counter_delta(first.compressed, last.compressed)!
	}
}

fn compare_traffic_samples(before TrafficSample, after TrafficSample) !TrafficDelta {
	if after.at_ns <= before.at_ns || after.at_ns - before.at_ns < u64(time.millisecond) {
		return error('network traffic sampling clock did not advance')
	}
	if !matching_link_identities(before.links, after.links) {
		return error('network interface identities changed between traffic samples. Run the command again.')
	}
	mut interfaces := []TrafficDeltaInterface{cap: after.links.len}
	for i, link in after.links {
		first := before.counters[i]
		last := after.counters[i]
		interfaces << TrafficDeltaInterface{
			index:    link.index
			name:     link.name
			receive:  receive_delta(first.receive, last.receive)!
			transmit: transmit_delta(first.transmit, last.transmit)!
		}
	}
	return TrafficDelta{
		elapsed_ms: (after.at_ns - before.at_ns) / u64(time.millisecond)
		interfaces: interfaces
	}
}

pub fn sample_traffic_delta(duration string) !TrafficDelta {
	seconds := traffic_interval(duration)!
	before := read_traffic_sample()!
	time.sleep(seconds * time.second)
	after := read_traffic_sample()!
	return compare_traffic_samples(before, after)
}
