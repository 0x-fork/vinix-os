// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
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

enum ReviewCheckMode {
	detailed
	counts
	rollout
}

struct ReviewCheckCounts {
	format int = 1
	hosts  int
mut:
	ready              int
	changed            int
	insufficient_space int
	unavailable        int
}

fn summarize_review_checks(statuses []ReviewHostCheck) ReviewCheckCounts {
	mut counts := ReviewCheckCounts{ hosts: statuses.len }
	for check in statuses {
		space := check.space or {
			counts.unavailable++
			continue
		}
		if check.status == 'changed' {
			counts.changed++
		} else if space.sufficient {
			counts.ready++
		}
		if !space.sufficient { counts.insufficient_space++ }
	}
	return counts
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

fn live_review_operation(args []string, mode ReviewCheckMode, result_path string) !int {
	receipt, hosts := approved_hosts(args[0], args[1], args[2], [])!
	if mode == .rollout { require_apply_terminal('apply-all')! }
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
	mut progress := if mode == .rollout {
		start_apply_run(result_path, args[2], hosts, 'checking')!
	} else {
		FleetApplyRun{}
	}
	defer { progress.close() }
	mut statuses := []ReviewHostCheck{cap: hosts.len}
	for index, host in hosts {
		status, space := check_review_host(ssh, pins, receipt, host, approved[index], versions) or {
			if mode != .counts { eprintln('vinix-fleet: ${err}') }
			statuses << ReviewHostCheck{ host: host.name, status: 'unavailable' }
			continue
		}
		statuses << ReviewHostCheck{ host: host.name, status: status, space: space }
	}
	counts := summarize_review_checks(statuses)
	code := if counts.unavailable != 0 { 1 } else if counts.ready != counts.hosts { 3 } else { 0 }
	if mode == .counts {
		println(json2.encode(counts))
		return code
	}

	if mode == .rollout {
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
			progress.result.preflight = 'blocked'
			return progress.finish(code)
		}
		// Reuse the verified receipt and pinned hosts for the interactive phase.
		// The remote application still checks each original fingerprint.
		progress.result.preflight = 'passed'
		return apply_all(ssh, pins, receipt, hosts, mut progress)
	}
	println(json2.encode(FleetReviewCheck{
		architecture:  receipt.architecture
		review_sha256: args[2]
		lock_sha256:   receipt.lock_sha256
		hosts:         statuses
	}))
	return code
}
