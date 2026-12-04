// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import accountcore
import tools.fleet.fleetcore
import x.json2

const fleet_absences_columns = 'host\taccount'
const fleet_drift_columns = 'host\taccount\tlocal-principal\tdirectory-principal'
const fleet_absences_header = 'vinix-ssh-reconciliation-fleet-absences\t1\n${fleet_absences_columns}\n'
const fleet_drift_header = 'vinix-ssh-reconciliation-fleet-drift\t1\n${fleet_drift_columns}\n'

enum FleetReviewList {
	absent
	drift
}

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

fn list_fleet_reviews(inventory string, directory string, approved string, host_names []string,
	list FleetReviewList) !string {
	receipt := load_scoped_fleet_receipt(inventory, directory, approved, host_names)!
	result := list.str()
	header := if list == .drift { fleet_drift_header } else { fleet_absences_header }
	mut rows := []string{}
	for entry in receipt.entries {
		if entry.report == '' { continue }
		for review in parse_review_batch(entry.report)! {
			if review.result != result { continue }
			rows << fleet_review_row(entry.host.name, review, list)
		}
	}
	rows.sort()
	return header + rows.join('')
}

fn fleet_review_row(host string, review accountcore.SshDirectoryReview, list FleetReviewList) string {
	identity := '${host}\t${review.snapshot.account}'
	return if list == .drift {
		'${identity}\t${review.snapshot.principal}\t${review.principal}\n'
	} else {
		identity + '\n'
	}
}
