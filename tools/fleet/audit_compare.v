// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import tools.packages.pkgcore
import tools.packages.pkgprotocol
import x.json2

struct PackageAuditState {
	status string
	installed_version string
	differences []string
}

struct PackageAuditChange {
	id string
	expected_version string
	change string
	previous PackageAuditState
	current PackageAuditState
}

struct HostAuditComparison {
	host string
	previous_generation u64
	current_generation u64
	previous_matches bool
	current_matches bool
	changes []PackageAuditChange
}

struct AuditComparison {
	format int = 1
	architecture string
	review_sha256 string
	lock_sha256 string
	previous_audit_sha256 string
	current_audit_sha256 string
	current_matches bool
	hosts []HostAuditComparison
}

enum AuditChange {
	introduced
	resolved
	changed
}

struct AuditChangeCounts {
	format int = 1
mut:
	introduced int
	resolved int
	changed int
}

fn audit_change_kind(previous pkgprotocol.DeploymentAuditRow, current pkgprotocol.DeploymentAuditRow) ?AuditChange {
	if previous == current { return none }
	if current.status == 'match' { return .resolved }
	if previous.status == 'match' { return .introduced }
	return .changed
}

fn package_audit_state(row pkgprotocol.DeploymentAuditRow) PackageAuditState {
	return PackageAuditState{status: row.status.clone(), installed_version: row.installed_version.clone(),
		differences: row.differences.map(it.clone())}
}

fn audit_changes(host string, previous pkgprotocol.DeploymentAudit, current pkgprotocol.DeploymentAudit) HostAuditComparison {
	mut changes := []PackageAuditChange{}
	// Both reports have passed exact lock coverage and the row decoder
	// requires sorted, unique package IDs.
	for index, old in previous.rows {
		new := current.rows[index]
		change := audit_change_kind(old, new) or { continue }
		changes << PackageAuditChange{id: old.id.clone(), expected_version: old.expected_version.clone(),
			change: change.str(), previous: package_audit_state(old), current: package_audit_state(new)}
	}
	return HostAuditComparison{host: host, previous_generation: previous.generation,
		current_generation: current.generation, previous_matches: previous.matches,
		current_matches: current.matches, changes: changes}
}

fn load_audit_pair(previous_directory string, previous_pin string, current_directory string,
	current_pin string) !(SavedAudit, SavedAudit) {
	if !pkgcore.digest_valid(previous_pin) || !pkgcore.digest_valid(current_pin) {
		return error('supply both complete audit SHA-256 values')
	}
	previous := load_audit(previous_directory, previous_pin) or { return error('previous audit: ${err.msg()}') }
	current := load_audit(current_directory, current_pin) or { return error('current audit: ${err.msg()}') }
	return previous, current
}

fn compare_audit(args []string) !int {
	previous, current := load_audit_pair(args[0], args[1], args[2], args[3])!
	if previous.architecture != current.architecture || previous.lock_sha256 != current.lock_sha256 {
		return error('fleet audits use different architectures or deployment locks')
	}
	if previous.review_sha256 != current.review_sha256 {
		return error('fleet audits use different approved fleet receipts')
	}
	mut before := previous.entries.clone()
	mut after := current.entries.clone()
	before.sort(a.host.name < b.host.name)
	after.sort(a.host.name < b.host.name)
	if before.map(it.host.name) != after.map(it.host.name) {
		return error('fleet audits cover different host aliases')
	}
	versions := locked_versions(args[4], previous.lock_sha256, previous.architecture, [])!
	mut hosts := []HostAuditComparison{cap: before.len}
	mut matches := true
	for index, entry in before {
		other := after[index]
		if entry.host != other.host {
			return error('${entry.host.name} differs between the pinned fleet inventory rows')
		}
		mut old := checked_saved_report(previous, entry, versions) or { return error('previous audit: ${err.msg()}') }
		defer { old.close() }
		mut new := checked_saved_report(current, other, versions) or { return error('current audit: ${err.msg()}') }
		defer { new.close() }
		hosts << audit_changes(entry.host.name, old, new)
		matches = matches && new.matches
	}
	println(json2.encode(AuditComparison{architecture: previous.architecture,
		review_sha256: previous.review_sha256, lock_sha256: previous.lock_sha256,
		previous_audit_sha256: previous.sha256, current_audit_sha256: current.sha256,
		current_matches: matches, hosts: hosts}))
	return if matches { 0 } else { 3 }
}

fn export_audit_changes(args []string) !int {
	previous, current := load_audit_pair(args[0], args[1], args[2], args[3])!
	receipt := load_approved_receipt(args[4], args[5])!
	before := reviewed_audit_entries(previous, receipt, args[5]) or { return error('previous audit: ${err.msg()}') }
	after := reviewed_audit_entries(current, receipt, args[5]) or { return error('current audit: ${err.msg()}') }
	versions := checked_review_versions(args[6], receipt)!
	mut counts := AuditChangeCounts{}
	mut matches := true
	for index, entry in before {
		mut old := checked_saved_report(previous, entry, versions) or { return error('previous audit: ${err.msg()}') }
		defer { old.close() }
		mut new := checked_saved_report(current, after[index], versions) or { return error('current audit: ${err.msg()}') }
		defer { new.close() }
		for row, old_row in old.rows {
			kind := audit_change_kind(old_row, new.rows[row]) or { continue }
			match kind {
				.introduced { counts.introduced++ }
				.resolved { counts.resolved++ }
				.changed { counts.changed++ }
			}
		}
		matches = matches && new.matches
	}
	println(json2.encode(counts))
	return if matches { 0 } else { 3 }
}
