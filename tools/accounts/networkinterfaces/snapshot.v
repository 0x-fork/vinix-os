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
	counters_changed := 'network traffic counters do not match the snapshot interfaces. Run the command again.'
	if traffic.interfaces.len != links.len { return error(counters_changed) }
	mut by_name := map[string]TrafficInterface{}
	for counter in traffic.interfaces {
		by_name[counter.name] = counter
	}
	mut interfaces := []SnapshotInterface{cap: links.len}
	for index, link in links {
		counter := by_name[link.name] or { return error(counters_changed) }
		by_name.delete(link.name)
		interfaces << SnapshotInterface{
			link:     link
			routes:   route_inventory.interfaces[index].routes
			receive:  counter.receive
			transmit: counter.transmit
		}
	}
	return NetworkSnapshot{ interfaces: interfaces }
}
