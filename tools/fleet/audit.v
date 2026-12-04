// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import crypto.sha256
import os
import tools.fleet.fleetcore
import tools.packages.pkgcore
import tools.packages.pkgprotocol
import tools.sourcecommand
import x.json2

const audit_header = 'VINIX-FLEET-AUDIT-1'
const audit_export_fields = ['architecture', 'metadata_sha256', 'public_key', 'repository', 'requested', 'sequence', 'version']!

struct SavedAudit {
	architecture string
	review_sha256 string
	lock_sha256 string
	sha256 string
	entries []Entry
}

fn locked_versions(path string, expected string, architecture string, reviewed_roots []string) !map[string]string {
	text := pkgcore.read_metadata(path)!
	if sha256.hexhash(text) != expected { return error('the local deployment lock differs from the approved SHA-256') }
	mut deployment := pkgprotocol.decode_deployment_document(text)!
	defer { deployment.close() }
	if deployment.format != 2 || deployment.architecture != architecture || deployment.locked.len == 0 {
		return error('expected a nonempty format-2 deployment lock for ${architecture}')
	}
	mut roots := deployment.packages.clone()
	roots.sort()
	validate_names(roots)!
	if reviewed_roots.len != 0 && roots != reviewed_roots {
		return error('the local deployment lock roots differ from the approved receipt')
	}
	mut versions := map[string]string{}
	for pin in deployment.locked {
		if !pkgcore.identifier(pin.id) || pin.id in versions || pin.architecture !in [architecture, 'all']
			|| !pkgcore.identifier(pin.repository) || !pkgcore.digest_valid(pin.public_key)
			|| !pkgcore.digest_valid(pin.metadata_sha256) || pin.minimum_sequence == 0 {
			return error('invalid or duplicate locked package: ${pin.id}')
		}
		pkgcore.version_parts(pin.version)!
		versions[pin.id] = pin.version.clone()
	}
	if roots.any(it !in versions) { return error('deployment lock omits a requested root') }
	return versions
}

fn covers_lock(report pkgprotocol.DeploymentAudit, versions map[string]string) bool {
	return report.rows.len == versions.len && report.rows.all(it.id in versions
		&& it.expected_version == versions[it.id])
}

fn request_complete_audit(ssh string, pins string, receipt Receipt, host fleetcore.Host,
	versions map[string]string) !pkgprotocol.DeploymentAudit {
	mut report := request_audit(ssh, pins, receipt, host)!
	if !covers_lock(report, versions) {
		report.close()
		return error('${host.name} audit differs from the complete locked package set')
	}
	return report
}

struct ApplyResultAudit {
	format int = 1
	status string
	host   ?string
	audit  ?pkgprotocol.DeploymentAudit
}

struct ApplyResultAuditCounts {
	format        int = 1
	status        string
	matching_rows int
	missing_rows  int
	changed_rows  int
}

fn audit_apply_result(inventory string, result_file string, directory string, approved string,
	lock_path string, counts_only bool) !int {
	receipt := load_approved_receipt(directory, approved)!
	checkpoint := load_apply_checkpoint(result_file, approved, receipt)!
	versions := checked_review_versions(lock_path, receipt)!
	for entry in checkpoint.hosts {
		if entry.status != 'unconfirmed' { continue }
		hosts := reviewed_hosts(inventory, receipt, [entry.host])!
		ssh := os.find_abs_path_of_executable('ssh')!
		work := sourcecommand.temporary('vinix-fleet')!
		defer { os.rmdir_all(work) or {} }
		pins := fleetcore.ssh_pins(work, hosts)!
		mut report := request_complete_audit(ssh, pins, receipt, hosts[0], versions)!
		defer { report.close() }
		status := if report.matches { 'match' } else { 'drift' }
		if counts_only {
			mut matching := 0
			mut missing := 0
			mut changed := 0
			for row in report.rows {
				match row.status {
					'match' { matching++ }
					'missing' { missing++ }
					'changed' { changed++ }
					else { return error('unexpected state in the complete locked package audit') }
				}
			}
			println(json2.encode(ApplyResultAuditCounts{
				status:        status
				matching_rows: matching
				missing_rows:  missing
				changed_rows:  changed
			}))
		} else {
			println(json2.encode(ApplyResultAudit{status: status, host: entry.host, audit: report}))
		}
		return if report.matches { 0 } else { 3 }
	}
	fleetcore.read_inventory(inventory)!
	println(json2.encode(ApplyResultAudit{status: 'no_unconfirmed'}))
	return 0
}

struct AuditHostStatus {
	host   string
	status string
}

struct FleetAuditStatus {
	format        int = 1
	architecture  string
	review_sha256 string
	lock_sha256   string
	hosts         []AuditHostStatus
}

struct FleetAuditCounts {
	format            int = 1
	status            string
	matching_hosts    int
	drifting_hosts    int
	unavailable_hosts int
}

fn audit_all(args []string, counts_only bool) !int {
	receipt, hosts := approved_hosts(args[0], args[1], args[2], [])!
	versions := locked_versions(args[3], receipt.lock_sha256, receipt.architecture, receipt.names)!
	ssh := os.find_abs_path_of_executable('ssh')!
	work := sourcecommand.temporary('vinix-fleet')!
	defer { os.rmdir_all(work) or {} }
	pins := fleetcore.ssh_pins(work, hosts)!
	mut statuses := []AuditHostStatus{cap: hosts.len}
	mut drifting := 0
	mut unavailable := 0
	for host in hosts {
		mut report := request_complete_audit(ssh, pins, receipt, host, versions) or {
			if !counts_only { eprintln('vinix-fleet: ${err}') }
			statuses << AuditHostStatus{host.name, 'unavailable'}
			unavailable++
			continue
		}
		statuses << AuditHostStatus{host.name, if report.matches { 'match' } else { 'drift' }}
		if !report.matches { drifting++ }
		report.close()
	}
	status := if unavailable > 0 { 'unavailable' } else if drifting > 0 { 'drift' } else { 'match' }
	code := match status {
		'unavailable' { 1 }
		'drift' { 3 }
		else { 0 }
	}
	if counts_only {
		if unavailable > 0 { eprintln('vinix-fleet: one or more reviewed host audits were unavailable') }
		println(json2.encode(FleetAuditCounts{
			status:            status
			matching_hosts:    hosts.len - drifting - unavailable
			drifting_hosts:    drifting
			unavailable_hosts: unavailable
		}))
		return code
	}
	println(json2.encode(FleetAuditStatus{
		architecture: receipt.architecture
		review_sha256: args[2]
		lock_sha256: receipt.lock_sha256
		hosts: statuses
	}))
	return code
}

fn save_audit(args []string) !int {
	receipt, hosts := approved_hosts(args[0], args[1], args[2], args[5..])!
	versions := locked_versions(args[3], receipt.lock_sha256, receipt.architecture, receipt.names)!
	if os.exists(args[4]) || os.is_link(args[4]) { return error('choose a new audit directory') }
	ssh := os.find_abs_path_of_executable('ssh')!
	work := sourcecommand.temporary('vinix-fleet')!
	defer { os.rmdir_all(work) or {} }
	pins := fleetcore.ssh_pins(work, hosts)!
	mut entries := []Entry{cap: hosts.len}
	mut matches := true
	for host in hosts {
		mut report := request_complete_audit(ssh, pins, receipt, host, versions)!
		defer { report.close() }
		encoded := json2.encode(report)
		if encoded.len > ssh_report_limit { return error('${host.name} audit exceeds the fleet report limit') }
		matches = matches && report.matches
		entries << Entry{host: host, report: encoded}
	}
	text := receipt_lines(audit_header, [receipt.architecture, args[2], receipt.lock_sha256], entries)!
	fleetcore.write_audit(args[4], text)!
	println('Captured ${entries.len} host audits. Audit SHA-256 ${sha256.hexhash(text)}')
	return if matches { 0 } else { 3 }
}

fn load_audit(directory string, expected string) !SavedAudit {
	if expected != '' && !pkgcore.digest_valid(expected) { return error('supply a complete audit SHA-256') }
	fleetcore.private_directory(directory)!
	text := pkgcore.read_metadata(os.join_path(directory, fleetcore.audit_file))!
	digest := sha256.hexhash(text)
	if expected != '' && digest != expected { return error('the audit differs from the approved SHA-256') }
	lines := split_receipt(text, audit_header)!
	fields := lines[1].split_nth('\t', 4)
	if fields.len != 3 || fields[0] !in ['aarch64', 'x86_64']! || !pkgcore.digest_valid(fields[1])
		|| !pkgcore.digest_valid(fields[2]) {
		return error('invalid fleet audit header fields')
	}
	return SavedAudit{architecture: fields[0], review_sha256: fields[1], lock_sha256: fields[2],
		sha256: digest, entries: parse_entries(lines[2..])!}
}

fn checked_saved_report(audit SavedAudit, entry Entry, versions map[string]string) !pkgprotocol.DeploymentAudit {
	mut report := pkgprotocol.decode_deployment_audit(entry.report)!
	if report.architecture != audit.architecture || report.deployment_sha256 != audit.lock_sha256
		|| !covers_lock(report, versions) {
		report.close()
		return error('${entry.host.name} audit differs from the complete locked package set')
	}
	return report
}

fn inspect_audit(directory string, path string, expected string) !int {
	audit := load_audit(directory, expected)!
	versions := locked_versions(path, audit.lock_sha256, audit.architecture, [])!
	mut states := []string{cap: audit.entries.len}
	mut matches := true
	for entry in audit.entries {
		mut report := checked_saved_report(audit, entry, versions)!
		defer { report.close() }
		states << if report.matches { 'match' } else { 'drift' }
		matches = matches && report.matches
	}
	println('Audit SHA-256 ${audit.sha256}')
	println('Approved fleet receipt SHA-256 ${audit.review_sha256}')
	println('Deployment lock SHA-256 ${audit.lock_sha256}')
	for i, entry in audit.entries {
		host := entry.host
		println('\n${host.name} ${host.user}@${host.address}:${host.port} ${host.lock_path}')
		println('Pinned host key ssh-ed25519 ${host.key}')
		println('${host.name} ${states[i]} ${entry.report}')
	}
	return if matches { 0 } else { 3 }
}

struct VerifiedAudit {
	format        int = 1
	architecture  string
	audit_sha256  string
	review_sha256 string
	lock_sha256   string
	hosts         []AuditHostStatus
}

struct AuditFieldCount {
	field string
	count int
}

struct AuditCoverageCounts {
	format         int = 1
	matching_hosts int
	drifting_hosts int
	matching_rows  int
	drifting_rows  int
	drift_fields   []AuditFieldCount
}

fn reviewed_audit_entries(audit SavedAudit, receipt Receipt, review_pin string) ![]Entry {
	if audit.review_sha256 != review_pin {
		return error('the audit records a different approved fleet receipt')
	}
	if audit.architecture != receipt.architecture || audit.lock_sha256 != receipt.lock_sha256 {
		return error('the audit differs from the review architecture or deployment lock')
	}
	mut captured := audit.entries.clone()
	mut reviewed := receipt.entries.clone()
	captured.sort(a.host.name < b.host.name)
	reviewed.sort(a.host.name < b.host.name)
	if captured.map(it.host.name) != reviewed.map(it.host.name) {
		return error('the audit does not cover the complete reviewed host set')
	}
	for index, entry in captured {
		if entry.host != reviewed[index].host {
			return error('${entry.host.name} differs from the pinned reviewed host')
		}
	}
	return captured
}

fn checked_review_versions(lock_path string, receipt Receipt) !map[string]string {
	versions := locked_versions(lock_path, receipt.lock_sha256, receipt.architecture, receipt.names)!
	for approved in receipt.entries {
		mut proposal := checked_locked_review(approved, versions)!
		proposal.close()
	}
	return versions
}

fn verify_audit(audit_directory string, audit_pin string, review_directory string, review_pin string,
	lock_path string, count_only bool) !int {
	if !pkgcore.digest_valid(audit_pin) { return error('supply a complete audit SHA-256') }
	audit := load_audit(audit_directory, audit_pin)!
	receipt := load_approved_receipt(review_directory, review_pin)!
	captured := reviewed_audit_entries(audit, receipt, review_pin)!
	versions := checked_review_versions(lock_path, receipt)!
	mut hosts := []AuditHostStatus{cap: captured.len}
	mut drifting_hosts := 0
	mut matching_rows := 0
	mut drifting_rows := 0
	mut differences := map[string]int{}
	for entry in captured {
		mut report := checked_saved_report(audit, entry, versions)!
		if !report.matches { drifting_hosts++ }
		if count_only {
			for row in report.rows {
				if row.status == 'match' {
					matching_rows++
				} else {
					drifting_rows++
				}
				for field in row.differences { differences[field]++ }
			}
		} else {
			hosts << AuditHostStatus{entry.host.name, if report.matches { 'match' } else { 'drift' }}
		}
		report.close()
	}
	if count_only {
		mut field_counts := []AuditFieldCount{cap: audit_export_fields.len}
		for field in audit_export_fields {
			field_counts << AuditFieldCount{field, differences[field]}
		}
		println(json2.encode(AuditCoverageCounts{
			matching_hosts: captured.len - drifting_hosts
			drifting_hosts: drifting_hosts
			matching_rows:  matching_rows
			drifting_rows:  drifting_rows
			drift_fields:   field_counts
		}))
	} else {
		println(json2.encode(VerifiedAudit{
			architecture:  audit.architecture
			audit_sha256:  audit.sha256
			review_sha256: audit.review_sha256
			lock_sha256:   audit.lock_sha256
			hosts:         hosts
		}))
	}
	return if drifting_hosts == 0 { 0 } else { 3 }
}
