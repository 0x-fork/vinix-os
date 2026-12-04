// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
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

pub struct NetworkSummary {
pub:
	version    int = 1
	interfaces int
pub mut:
	admin_up            int
	lower_up            int
	ipv4_addresses      int
	ipv6_addresses      int
	ipv4_default_routes int
	ipv6_default_routes int
}

pub fn (snapshot &NetworkSnapshot) summary() NetworkSummary {
	mut summary := NetworkSummary{interfaces: snapshot.interfaces.len}
	for row in snapshot.interfaces {
		if row.link.admin_up { summary.admin_up++ }
		if row.link.lower_up { summary.lower_up++ }
		for address in row.link.addresses {
			match address.family {
				'ipv4' { summary.ipv4_addresses++ }
				'ipv6' { summary.ipv6_addresses++ }
				else {}
			}
		}
		for route in row.routes {
			if route.prefix != 0 { continue }
			match route.family {
				'ipv4' { summary.ipv4_default_routes++ }
				'ipv6' { summary.ipv6_default_routes++ }
				else {}
			}
		}
	}
	return summary
}

pub fn read_snapshot() !NetworkSnapshot {
	return read_link_snapshot('')
}

pub fn read_interface_snapshot(name string) !NetworkSnapshot {
	if !valid_traffic_name(name) { return error('invalid interface name for a network snapshot') }
	return read_link_snapshot(name)
}

fn decode_snapshot(before [][]u8, addresses [][]u8, routes [][]u8, traffic TrafficInventory,
	after [][]u8, name string) !NetworkSnapshot {
	links := decode_named_inventory(before, addresses, name)!.interfaces
	last := decode_named_inventory(after, [], name)!.interfaces
	if !matching_link_identities(links, last) {
		return error('network interface identities changed during the snapshot. Run the command again.')
	}
	route_inventory := routes_for_links(links, routes, name != '')!
	selected_traffic := if name != '' {
		TrafficInventory{interfaces: traffic.interfaces.filter(it.name == name)}
	} else {
		traffic
	}
	counters := traffic_in_link_order(links, selected_traffic) or {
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
