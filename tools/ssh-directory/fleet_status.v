// SPDX-License-Identifier: GPL-2.0-or-later
module main

import tools.fleet.fleetcore
import x.json2

const fleet_absences_header = 'vinix-ssh-reconciliation-fleet-absences\t1\nhost\taccount\n'

struct FleetStatusCounts {
	format int = 1
	hosts  int
mut:
	empty_hosts int
	matching    int @[json: 'match']
	drift       int
	absent      int
}

fn load_scoped_fleet_receipt(inventory string, directory string, approved string, host_names []string) !FleetReceipt {
	receipt := load_approved_fleet_receipt(directory, approved)!
	hosts := fleetcore.select_hosts(fleetcore.read_inventory(inventory)!, host_names)!
	if hosts.len != receipt.entries.len {
		return error('the fleet directory receipt must cover exactly the selected hosts')
	}
	reviewed := fleetcore.select_hosts(receipt.entries.map(it.host), host_names)!
	if hosts != reviewed {
		return error('the inventory rows differ from the pinned fleet directory receipt')
	}
	return receipt
}

fn fleet_status(inventory string, directory string, approved string, host_names []string) !string {
	receipt := load_scoped_fleet_receipt(inventory, directory, approved, host_names)!
	mut counts := FleetStatusCounts{ hosts: receipt.entries.len }
	for entry in receipt.entries {
		if entry.report == '' {
			counts.empty_hosts++
			continue
		}
		for review in parse_review_batch(entry.report)! {
			match review.result {
				'match' { counts.matching++ }
				'drift' { counts.drift++ }
				'absent' { counts.absent++ }
				else { return error('invalid fleet directory result') }
			}
		}
	}
	return json2.encode(counts)
}

fn fleet_absences(inventory string, directory string, approved string, host_names []string) !string {
	receipt := load_scoped_fleet_receipt(inventory, directory, approved, host_names)!
	mut rows := []string{}
	for entry in receipt.entries {
		if entry.report == '' { continue }
		for review in parse_review_batch(entry.report)! {
			if review.result == 'absent' {
				rows << '${entry.host.name}\t${review.snapshot.account}\n'
			}
		}
	}
	rows.sort()
	return fleet_absences_header + rows.join('')
}
