// SPDX-License-Identifier: GPL-2.0-or-later
module main

import accountcore
import x.json2

const fleet_changes_header = 'vinix-ssh-reconciliation-fleet-changes\t1'
const fleet_changes_columns = 'host\taccount\tchange\tprevious-result\tcurrent-result\tprevious-directory-principal\tcurrent-directory-principal\tenrollment-changed'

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

fn fleet_change_rows(previous FleetReceipt, current FleetReceipt) ![]FleetChange {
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
	mut changes := []FleetChange{}
	for index, entry in before {
		other := after[index]
		if entry.host != other.host {
			return error('${entry.host.name} differs between the pinned fleet inventory rows')
		}
		append_host_changes(mut changes, entry, other)!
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

fn compare_fleet(args []string, counts_only bool) !string {
	previous := load_approved_fleet_receipt(args[0], args[1]) or {
		return error('previous receipt: ${err.msg()}')
	}
	current := load_approved_fleet_receipt(args[2], args[3]) or {
		return error('current receipt: ${err.msg()}')
	}
	changes := fleet_change_rows(previous, current)!
	return if counts_only {
		fleet_changes_json(changes)
	} else {
		fleet_changes_text(changes, args[1], args[3])
	}
}
