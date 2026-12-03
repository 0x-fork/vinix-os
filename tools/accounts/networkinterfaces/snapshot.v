// SPDX-License-Identifier: GPL-2.0-or-later
module networkinterfaces

pub struct NetworkSnapshot {
pub:
	version    int = 1
	interfaces []SnapshotInterface
}

pub struct SnapshotInterface {
pub:
	link     Interface
	routes   []Route
	receive  ReceiveCounters
	transmit TransmitCounters
}

fn decode_snapshot(before [][]u8, addresses [][]u8, routes [][]u8, traffic TrafficInventory, after [][]u8) !NetworkSnapshot {
	links := decode_inventory(before, addresses)!.interfaces
	last := decode_inventory(after, [])!.interfaces
	if !matching_link_identities(links, last) {
		return error('network interface identities changed during the snapshot. Run the command again.')
	}
	route_inventory := routes_for_links(links, routes)!
	counters := traffic_in_link_order(links, traffic) or {
		return error('network traffic counters do not match the snapshot interfaces. Run the command again.')
	}
	mut interfaces := []SnapshotInterface{cap: links.len}
	for index, link in links {
		counter := counters[index]
		interfaces << SnapshotInterface{
			link:     link
			routes:   route_inventory.interfaces[index].routes
			receive:  counter.receive
			transmit: counter.transmit
		}
	}
	return NetworkSnapshot{ interfaces: interfaces }
}
