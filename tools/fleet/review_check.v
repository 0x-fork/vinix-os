// SPDX-License-Identifier: GPL-2.0-or-later
module main

import os
import tools.fleet.fleetcore
import tools.packages.pkgprotocol
import tools.sourcecommand
import x.json2

struct ReviewSpace {
	needed_bytes    u64
	available_bytes u64
	reserve_bytes   u64
	sufficient      bool
}

struct ReviewHostCheck {
	host   string
	status string
	space  ?ReviewSpace
}

struct FleetReviewCheck {
	format        int = 1
	architecture  string
	review_sha256 string
	lock_sha256   string
	hosts         []ReviewHostCheck
}

fn same_review_terms(approved pkgprotocol.Review, current pkgprotocol.Review) bool {
	// Available bytes and the cache-dependent estimate are sampled separately
	// from the deployment terms. The reserve is part of the approved policy.
	return pkgprotocol.Review{ ...approved, disk_available: 0, disk_needed: 0 } ==
		pkgprotocol.Review{ ...current, disk_available: 0, disk_needed: 0 }
}

fn check_review_host(ssh string, pins string, receipt Receipt, host fleetcore.Host,
	approved pkgprotocol.Review, versions map[string]string) !(string, ReviewSpace) {
	mut current := request_review(ssh, pins, host, receipt.architecture, receipt.names,
		receipt.lock_sha256)!
	defer { current.close() }
	if !review_covers_lock(current, versions) {
		return error('${host.name} review differs from the complete locked package set')
	}
	status := if same_review_terms(approved, current) { 'match' } else { 'changed' }
	return status, ReviewSpace{
		needed_bytes:    current.disk_needed
		available_bytes: current.disk_available
		reserve_bytes:   current.disk_reserve
		sufficient:      current.space_sufficient()
	}
}

fn live_review_operation(args []string, rollout bool) !int {
	receipt, hosts := approved_hosts(args[0], args[1], args[2], [])!
	if rollout { require_apply_terminal('apply-all')! }
	versions := locked_versions(args[3], receipt.lock_sha256, receipt.architecture, receipt.names)!
	mut entries := receipt.entries.clone()
	entries.sort(a.host.name < b.host.name)
	mut approved := []pkgprotocol.Review{cap: entries.len}
	defer {
		for mut review in approved {
			review.close()
		}
	}
	// Validate all approved proposals before making the first connection.
	for entry in entries {
		approved << checked_locked_review(entry, versions)!
	}
	ssh := os.find_abs_path_of_executable('ssh')!
	work := sourcecommand.temporary('vinix-fleet')!
	defer { os.rmdir_all(work) or {} }
	pins := fleetcore.ssh_pins(work, hosts)!
	mut statuses := []ReviewHostCheck{cap: hosts.len}
	mut code := 0
	for index, host in hosts {
		status, space := check_review_host(ssh, pins, receipt, host, approved[index], versions) or {
			eprintln('vinix-fleet: ${err}')
			statuses << ReviewHostCheck{ host: host.name, status: 'unavailable' }
			code = 1
			continue
		}
		if code == 0 && (status == 'changed' || !space.sufficient) {
			code = 3
		}
		statuses << ReviewHostCheck{ host: host.name, status: status, space: space }
	}
	if rollout {
		println('Fleet rollout preflight')
		for check in statuses {
			if space := check.space {
				budget := if space.sufficient { 'sufficient' } else { 'insufficient' }
				println('${check.host} ${check.status}, space ${budget}')
			} else {
				println('${check.host} ${check.status}')
			}
		}
		if code != 0 {
			eprintln('vinix-fleet: fleet preflight withheld the rollout')
			apply_summary(hosts, 0, false)
			return code
		}
		// Reuse the verified receipt and pinned hosts for the interactive phase.
		// The remote application still checks each original fingerprint.
		return apply_all(ssh, pins, receipt, hosts, args[2])
	}
	println(json2.encode(FleetReviewCheck{
		architecture:  receipt.architecture
		review_sha256: args[2]
		lock_sha256:   receipt.lock_sha256
		hosts:         statuses
	}))
	return code
}
