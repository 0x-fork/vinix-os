// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import accountcore
import x.json2

const fleet_changes_header = 'vinix-ssh-reconciliation-fleet-changes\t1'
const fleet_changes_columns = 'host\taccount\tchange\tprevious-result\tcurrent-result\tprevious-directory-principal\tcurrent-directory-principal\tenrollment-changed'
const fleet_repeated_absences_header = 'vinix-ssh-reconciliation-fleet-repeated-absences\t1'
const fleet_repeated_drift_header = 'vinix-ssh-reconciliation-fleet-repeated-drift\t1'

enum FleetComparison {
	changes
	change_counts
	repeated_absences
	repeated_drift
	repeated_counts
}

enum FleetChangeKind {
	added
	removed
	changed
}

struct FleetChange {
	host               string
	account            string
	kind               FleetChangeKind
	previous_result    string
	current_result     string
	previous_principal string
	current_principal  string
	enrollment_changed bool
}

struct FleetChangeCounts {
	format int = 1
mut:
	added              int
	removed            int
	changed            int
	enrollment_changed int
}

struct FleetRepeatedCounts {
	format int = 1
	hosts  int
mut:
	repeated_absent int
	repeated_drift  int
}

fn fleet_reviews_by_account(report string) !map[string]accountcore.SshDirectoryReview {
	mut reviews := map[string]accountcore.SshDirectoryReview{}
	if report != '' {
		for review in parse_review_batch(report)! {
			reviews[review.snapshot.account] = review
		}
	}
	return reviews
}

fn append_host_changes(mut changes []FleetChange, previous FleetEntry, current FleetEntry) ! {
	before := fleet_reviews_by_account(previous.report)!
	after := fleet_reviews_by_account(current.report)!
	mut accounts := before.keys()
	accounts << after.keys().filter(it !in before)
	accounts.sort()
	for name in accounts {
		previous_review := before[name]
		current_review := after[name]
		present_before := previous_review.result != ''
		present_after := current_review.result != ''
		enrollment_changed := present_before && present_after
			&& previous_review.snapshot != current_review.snapshot
		if previous_review.result == current_review.result && previous_review.principal == current_review.principal
			&& !enrollment_changed {
			continue
		}
		change := if !present_before {
			FleetChangeKind.added
		} else if !present_after {
			FleetChangeKind.removed
		} else {
			FleetChangeKind.changed
		}
		changes << FleetChange{
			host:               current.host.name
			account:            name
			kind:               change
			previous_result:    previous_review.result
			current_result:     current_review.result
			previous_principal: previous_review.principal
			current_principal:  current_review.principal
			enrollment_changed: enrollment_changed
		}
	}
}

fn comparable_fleet_entries(previous FleetReceipt, current FleetReceipt) !([]FleetEntry, []FleetEntry) {
	if previous.authority != current.authority {
		return error('fleet directory receipts use different SSH user authorities')
	}
	if previous.source != current.source {
		return error('fleet directory receipts use different LDAP sources')
	}
	mut before := previous.entries.clone()
	mut after := current.entries.clone()
	before.sort(a.host.name < b.host.name)
	after.sort(a.host.name < b.host.name)
	if before.map(it.host.name) != after.map(it.host.name) {
		return error('fleet directory receipts cover different host aliases')
	}
	for index, entry in before {
		if entry.host != after[index].host {
			return error('${entry.host.name} differs between the pinned fleet inventory rows')
		}
	}
	return before, after
}

fn fleet_change_rows(before []FleetEntry, after []FleetEntry) ![]FleetChange {
	mut changes := []FleetChange{}
	for index, entry in before {
		append_host_changes(mut changes, entry, after[index])!
	}
	return changes
}

fn fleet_changes_text(changes []FleetChange, previous_digest string, current_digest string) string {
	mut lines := [
		fleet_changes_header,
		'previous-sha256\t${previous_digest}',
		'current-sha256\t${current_digest}',
		fleet_changes_columns,
	]
	for change in changes {
		lines << [
			change.host,
			change.account,
			change.kind.str(),
			change.previous_result,
			change.current_result,
			change.previous_principal,
			change.current_principal,
			change.enrollment_changed.str(),
		].join('\t')
	}
	return lines.join('\n') + '\n'
}

fn fleet_changes_json(changes []FleetChange) string {
	mut counts := FleetChangeCounts{}
	for change in changes {
		match change.kind {
			.added { counts.added++ }
			.removed { counts.removed++ }
			.changed { counts.changed++ }
		}
		if change.enrollment_changed { counts.enrollment_changed++ }
	}
	return json2.encode(counts) + '\n'
}

fn unchanged_review(previous accountcore.SshDirectoryReview, current accountcore.SshDirectoryReview,
	result string) bool {
	return current.result == result && previous == current
}

fn repeated_host_reviews(previous FleetEntry, current FleetEntry) ![]accountcore.SshDirectoryReview {
	mut reviews := []accountcore.SshDirectoryReview{}
	if previous.report == '' || current.report == '' { return reviews }
	before := fleet_reviews_by_account(previous.report)!
	for review in parse_review_batch(current.report)! {
		if review.result !in ['absent', 'drift'] { continue }
		old := before[review.snapshot.account] or { continue }
		if unchanged_review(old, review, review.result) { reviews << review }
	}
	return reviews
}

fn fleet_repeated_reviews(before []FleetEntry, after []FleetEntry, previous_digest string,
	current_digest string, list FleetReviewList) !string {
	header := if list == .drift { fleet_repeated_drift_header } else { fleet_repeated_absences_header }
	columns := if list == .drift { fleet_drift_columns } else { fleet_absences_columns }
	result := list.str()
	mut rows := []string{}
	for index, entry in after {
		for review in repeated_host_reviews(before[index], entry)! {
			if review.result == result {
				rows << fleet_review_row(entry.host.name, review, list)
			}
		}
	}
	rows.sort()
	return '${header}\nprevious-sha256\t${previous_digest}\ncurrent-sha256\t${current_digest}\n${columns}\n' + rows.join('')
}

fn fleet_repeated_counts_json(before []FleetEntry, after []FleetEntry) !string {
	mut counts := FleetRepeatedCounts{hosts: after.len}
	for index, entry in after {
		for review in repeated_host_reviews(before[index], entry)! {
			match review.result {
				'absent' { counts.repeated_absent++ }
				'drift' { counts.repeated_drift++ }
				else {}
			}
		}
	}
	return json2.encode(counts) + '\n'
}

fn load_comparable_fleet_entries(args []string) !([]FleetEntry, []FleetEntry) {
	previous := load_approved_fleet_receipt(args[0], args[1]) or {
		return error('previous receipt: ${err.msg()}')
	}
	current := load_approved_fleet_receipt(args[2], args[3]) or {
		return error('current receipt: ${err.msg()}')
	}
	return comparable_fleet_entries(previous, current)
}

fn compare_fleet(args []string, report FleetComparison) !string {
	before, after := load_comparable_fleet_entries(args)!
	return match report {
		.changes { fleet_changes_text(fleet_change_rows(before, after)!, args[1], args[3]) }
		.change_counts { fleet_changes_json(fleet_change_rows(before, after)!) }
		.repeated_absences { fleet_repeated_reviews(before, after, args[1], args[3], .absent)! }
		.repeated_drift { fleet_repeated_reviews(before, after, args[1], args[3], .drift)! }
		.repeated_counts { fleet_repeated_counts_json(before, after)! }
	}
}

fn select_fleet_repeated_review(args []string, list FleetReviewList) ! {
	inventory, alias, account := args[0], args[5], args[6]
	if !accountcore.valid_name(account) {
		return error('supply one Vinix account name')
	}
	before, after := load_comparable_fleet_entries(args[1..5])!
	selection := select_fleet_review_result(inventory, after, alias, account, list)!
	previous_entry := before.filter(it.host.name == alias)[0]
	previous := fleet_reviews_by_account(previous_entry.report)!
	if !unchanged_review(previous[account], selection.review, list.str()) {
		return error(if list == .absent {
			'selection requires the same absent enrollment in both reviews'
		} else {
			'selection requires the same enrollment and directory principal in both drift reviews'
		})
	}
	eprintln('Previous approved receipt SHA-256 ${args[2]}\nCurrent approved receipt SHA-256 ${args[4]}')
	selection.print_report()
}
