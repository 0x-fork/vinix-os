// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import accountcore
import crypto.sha256
import encoding.base64
import os
import tools.fleet.fleetcore
import tools.sourcecommand

const comparison_source = accountcore.SshDirectorySource{'ldap.example.test:636', 'a'.repeat(64), 'dc=example,dc=test'}
const comparison_authority = 'SHA256:17l6/d0eYT4dFTS7ILvmeQB1U2/CoGfBn24IwpCKDiU'
const other_comparison_authority = 'SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'

fn comparison_host(name string, port int, key_byte u8) fleetcore.Host {
	mut wire := '\x00\x00\x00\x0bssh-ed25519\x00\x00\x00\x20'.bytes()
	wire << []u8{len: 32, init: key_byte}
	return fleetcore.Host{
		name:      name
		address:   '127.0.0.1'
		port:      port
		user:      'admin'
		key:       base64.encode(wire)
		lock_path: '/unused'
	}
}

fn comparison_review(account string, uid u32, result string, directory_principal string, revision string) accountcore.SshDirectoryReview {
	return accountcore.SshDirectoryReview{
		source:    comparison_source
		result:    result
		principal: directory_principal
		snapshot:  accountcore.SshEnrollmentSnapshot{account, uid, '${account}@example.test', comparison_authority, revision.repeat(64)}
	}
}

fn comparison_report(reviews []accountcore.SshDirectoryReview) string {
	return '${batch_review_header}${reviews.len}\n' + reviews.map(it.encode()).join('')
}

fn test_fleet_comparison_reports_only_changes_in_stable_order() ! {
	alpha := comparison_host('alpha', 2201, 0)
	zulu := comparison_host('zulu', 2202, 1)
	alice := comparison_review('alice', 1000, 'match', 'alice@example.test', 'b')
	bob := comparison_review('bob', 1001, 'absent', '-', 'b')
	carol := comparison_review('carol', 1002, 'drift', 'old@example.test', 'b')
	dan := comparison_review('dan', 1003, 'absent', '-', 'b')
	eve := comparison_review('eve', 1004, 'match', 'eve@example.test', 'b')
	previous := FleetReceipt{comparison_authority, comparison_source, [
		FleetEntry{zulu, ''},
		FleetEntry{alpha, comparison_report([eve, dan, alice, carol, bob])},
	]}
	current := FleetReceipt{comparison_authority, comparison_source, [FleetEntry{alpha, comparison_report([
		comparison_review('dan', 1003, 'absent', '-', 'c'),
		comparison_review('carol', 1002, 'drift', 'new@example.test', 'b'),
		eve,
		comparison_review('alice', 1000, 'absent', '-', 'b'),
	])}, FleetEntry{zulu, comparison_report([bob])}]}
	previous_text := previous.encode()
	current_text := current.encode()
	previous_digest := sha256.hexhash(previous_text)
	current_digest := sha256.hexhash(current_text)
	work := sourcecommand.temporary('vinix-fleet-comparison-test')!
	defer {
		os.rmdir_all(work) or {}
	}
	previous_directory := os.join_path(work, 'previous')
	current_directory := os.join_path(work, 'current')
	fleetcore.write_receipt(previous_directory, previous_text)!
	fleetcore.write_receipt(current_directory, current_text)!
	args := [previous_directory, previous_digest, current_directory, current_digest]
	changes := compare_fleet(args, .changes)!
	assert changes == [
		fleet_changes_header,
		'previous-sha256\t${previous_digest}',
		'current-sha256\t${current_digest}',
		fleet_changes_columns,
		'alpha\talice\tchanged\tmatch\tabsent\talice@example.test\t-\tfalse',
		'alpha\tbob\tremoved\tabsent\t\t-\t\tfalse',
		'alpha\tcarol\tchanged\tdrift\tdrift\told@example.test\tnew@example.test\tfalse',
		'alpha\tdan\tchanged\tabsent\tabsent\t-\t-\ttrue',
		'zulu\tbob\tadded\t\tabsent\t\t-\tfalse',
		'',
	].join('\n')
	assert compare_fleet(args, .change_counts)! == '{"format":1,"added":1,"removed":1,"changed":3,"enrollment_changed":1}\n'
	assert compare_fleet(args, .repeated_absences)!.count('\n') == 4
	assert compare_fleet(args, .repeated_counts)! == '{"format":1,"hosts":2,"repeated_absent":0,"repeated_drift":0}\n'
	unchanged := FleetReceipt{comparison_authority, comparison_source, [
		FleetEntry{alpha, comparison_report([dan, eve, alice, bob, carol])},
		FleetEntry{zulu, ''},
	]}
	before, after := comparable_fleet_entries(previous, unchanged)!
	unchanged_rows := fleet_change_rows(before, after)!
	assert fleet_changes_text(unchanged_rows, previous_digest, sha256.hexhash(unchanged.encode())).count('\n') == 4
	assert fleet_changes_json(unchanged_rows) == '{"format":1,"added":0,"removed":0,"changed":0,"enrollment_changed":0}\n'
	assert fleet_repeated_counts_json(before, after)! == '{"format":1,"hosts":2,"repeated_absent":2,"repeated_drift":1}\n'
}

fn test_fleet_repeated_absences_require_the_same_enrollment_on_the_same_host() ! {
	alpha := comparison_host('alpha', 2201, 0)
	zulu := comparison_host('zulu', 2202, 1)
	alice := comparison_review('alice', 1000, 'absent', '-', 'b')
	bob := comparison_review('bob', 1001, 'absent', '-', 'b')
	carol := comparison_review('carol', 1002, 'absent', '-', 'b')
	dan := comparison_review('dan', 1003, 'absent', '-', 'b')
	eve := comparison_review('eve', 1004, 'absent', '-', 'b')
	frank := comparison_review('frank', 1005, 'absent', '-', 'b')
	changed_frank := accountcore.SshDirectoryReview{
		...frank
		snapshot: accountcore.SshEnrollmentSnapshot{...frank.snapshot, principal: 'someone@example.test'}
	}
	previous := FleetReceipt{comparison_authority, comparison_source, [
		FleetEntry{zulu, comparison_report([alice])},
		FleetEntry{alpha, comparison_report([frank, eve, dan, carol, bob, alice])},
	]}
	current := FleetReceipt{comparison_authority, comparison_source, [
		FleetEntry{alpha, comparison_report([
			comparison_review('eve', 1004, 'match', 'eve@example.test', 'b'),
			comparison_review('dan', 1003, 'absent', '-', 'c'),
			comparison_review('carol', 1006, 'absent', '-', 'b'),
			bob,
			alice,
			changed_frank,
		])},
		FleetEntry{zulu, comparison_report([dan, alice])},
	]}
	work := sourcecommand.temporary('vinix-fleet-repeated-absences-test')!
	defer { os.rmdir_all(work) or {} }
	previous_directory := os.join_path(work, 'previous')
	current_directory := os.join_path(work, 'current')
	previous_text := previous.encode()
	current_text := current.encode()
	previous_digest := sha256.hexhash(previous_text)
	current_digest := sha256.hexhash(current_text)
	fleetcore.write_receipt(previous_directory, previous_text)!
	fleetcore.write_receipt(current_directory, current_text)!
	assert compare_fleet([previous_directory, previous_digest, current_directory, current_digest], .repeated_absences)! == [
		fleet_repeated_absences_header,
		'previous-sha256\t${previous_digest}',
		'current-sha256\t${current_digest}',
		'host\taccount',
		'alpha\talice',
		'alpha\tbob',
		'zulu\talice',
		'',
	].join('\n')
	assert compare_fleet([previous_directory, previous_digest, current_directory, current_digest],
		.repeated_counts)! == '{"format":1,"hosts":2,"repeated_absent":3,"repeated_drift":0}\n'
	inventory := os.join_path(work, 'inventory')
	os.write_file(inventory, [zulu, alpha].map(it.row()).join('\n') + '\n')!
	selection := ['--select-fleet-repeated-review', inventory, previous_directory, previous_digest,
		current_directory, current_digest]
	run([...selection, 'zulu', 'alice'])!
	for args in [['alpha', 'carol'], ['alpha', 'dan'], ['alpha', 'frank'], ['zulu', 'dan']] {
		run([...selection, ...args]) or {
			assert err.msg() == 'selection requires the same absent enrollment in both reviews'
			continue
		}
		assert false, 'selected an account whose enrollment changed or was reviewed on a different host'
	}
	reversed := ['--select-fleet-repeated-review', inventory, current_directory, current_digest,
		previous_directory, previous_digest, 'alpha', 'eve']
	for args, reason in {
		[...selection, 'alpha', 'eve'].join('\t'): 'expected one reviewed SSH directory absence report'
		reversed.join('\t'): 'selection requires the same absent enrollment in both reviews'
	} {
		run(args.split('\t')) or {
			assert err.msg() == reason
			continue
		}
		assert false, 'selected a result a review matched'
	}
}

fn test_fleet_repeated_drift_requires_identical_principals_and_enrollment_on_each_host() ! {
	alpha := comparison_host('alpha', 2201, 0)
	omega := comparison_host('omega', 2202, 1)
	zulu := comparison_host('zulu', 2203, 2)
	alice := comparison_review('alice', 1000, 'drift', 'Alice@Directory.Test', 'b')
	bob := comparison_review('bob', 1001, 'drift', 'Bob@Directory.Test', 'b')
	carol := comparison_review('carol', 1002, 'drift', 'Carol@Directory.Test', 'b')
	dan := comparison_review('dan', 1003, 'drift', 'Dan@Directory.Test', 'b')
	eve := comparison_review('eve', 1004, 'drift', 'Eve@Directory.Test', 'b')
	frank := comparison_review('frank', 1005, 'drift', 'Frank@Directory.Test', 'b')
	grace := comparison_review('grace', 1006, 'drift', 'Grace@Directory.Test', 'b')
	harry := comparison_review('harry', 1007, 'drift', 'Harry@Directory.Test', 'b')
	local_alice := accountcore.SshDirectoryReview{...alice, snapshot: accountcore.SshEnrollmentSnapshot{
		...alice.snapshot
		principal: 'Alice@Local.Test'
	}}
	previous := FleetReceipt{comparison_authority, comparison_source, [
		FleetEntry{zulu, comparison_report([alice])},
		FleetEntry{omega, ''},
		FleetEntry{alpha, comparison_report([harry, grace, frank, eve, dan, carol, bob, local_alice])},
	]}
	current := FleetReceipt{comparison_authority, comparison_source, [
		FleetEntry{omega, ''},
		FleetEntry{alpha, comparison_report([
			comparison_review('grace', 1006, 'match', 'grace@example.test', 'b'),
			comparison_review('frank', 1005, 'absent', '-', 'b'),
			comparison_review('eve', 1004, 'drift', eve.principal, 'c'),
			comparison_review('dan', 1008, 'drift', dan.principal, 'b'),
			accountcore.SshDirectoryReview{...carol, snapshot: accountcore.SshEnrollmentSnapshot{
				...carol.snapshot
				principal: 'Other@Local.Test'
			}},
			comparison_review('bob', 1001, 'drift', 'bob@Directory.Test', 'b'),
			local_alice,
		])},
		FleetEntry{zulu, comparison_report([harry, alice])},
	]}
	work := sourcecommand.temporary('vinix-fleet-repeated-drift-test')!
	defer { os.rmdir_all(work) or {} }
	previous_directory := os.join_path(work, 'previous')
	current_directory := os.join_path(work, 'current')
	previous_text := previous.encode()
	current_text := current.encode()
	previous_digest := sha256.hexhash(previous_text)
	current_digest := sha256.hexhash(current_text)
	fleetcore.write_receipt(previous_directory, previous_text)!
	fleetcore.write_receipt(current_directory, current_text)!
	inventory := os.join_path(work, 'inventory')
	os.write_file(inventory, [zulu, alpha, omega].map(it.row()).join('\n') + '\n')!
	for arguments in [
		[previous_directory, previous_digest, current_directory, current_digest],
		[current_directory, current_digest, previous_directory, previous_digest],
	] {
		assert compare_fleet(arguments, .repeated_drift)! == [
			fleet_repeated_drift_header,
			'previous-sha256\t${arguments[1]}',
			'current-sha256\t${arguments[3]}',
			'host\taccount\tlocal-principal\tdirectory-principal',
			'alpha\talice\tAlice@Local.Test\tAlice@Directory.Test',
			'zulu\talice\talice@example.test\tAlice@Directory.Test',
			'',
		].join('\n')
		assert compare_fleet(arguments, .repeated_counts)! == '{"format":1,"hosts":3,"repeated_absent":0,"repeated_drift":2}\n'
		run(['--select-fleet-repeated-drift', inventory, ...arguments, 'alpha', 'alice'])!
		run(['--select-fleet-repeated-drift', inventory, ...arguments, 'zulu', 'alice'])!
	}
	selection := ['--select-fleet-repeated-drift', inventory, previous_directory, previous_digest,
		current_directory, current_digest]
	reversed := ['--select-fleet-repeated-drift', inventory, current_directory, current_digest,
		previous_directory, previous_digest]
	changed_review := 'selection requires the same enrollment and directory principal in both drift reviews'
	not_drift := 'expected one reviewed SSH directory drift report'
	for invocation, reason in {
		[...selection, 'alpha', 'bob'].join('\t'):   changed_review
		[...selection, 'alpha', 'carol'].join('\t'): changed_review
		[...selection, 'alpha', 'dan'].join('\t'):   changed_review
		[...selection, 'alpha', 'eve'].join('\t'):   changed_review
		[...selection, 'alpha', 'frank'].join('\t'): not_drift
		[...selection, 'alpha', 'grace'].join('\t'): not_drift
		[...selection, 'zulu', 'harry'].join('\t'):  changed_review
		[...reversed, 'alpha', 'frank'].join('\t'):  changed_review
		[...reversed, 'alpha', 'grace'].join('\t'):  changed_review
		[...reversed, 'alpha', 'harry'].join('\t'):  changed_review
	} {
		run(invocation.split('\t')) or {
			assert err.msg() == reason
			continue
		}
		assert false, 'selected drift without matching reviews for the same enrollment'
	}
}

fn test_fleet_comparison_rejects_scope_changes() ! {
	host := comparison_host('alpha', 2201, 0)
	source := comparison_source
	entries := [FleetEntry{host, ''}]
	previous := FleetReceipt{comparison_authority, source, entries}
	for invalid, expected in {
		FleetReceipt{comparison_authority, source, [FleetEntry{comparison_host('beta', 2201, 0), ''}]}.encode():                          'different host aliases'
		FleetReceipt{comparison_authority, source, [FleetEntry{comparison_host('alpha', 2201, 1), ''}]}.encode():                         'pinned fleet inventory rows'
		FleetReceipt{other_comparison_authority, source, entries}.encode():                                                               'different SSH user authorities'
		FleetReceipt{comparison_authority, accountcore.SshDirectorySource{source.server, 'd'.repeat(64), source.base}, entries}.encode(): 'different LDAP sources'
	} {
		current := parse_fleet_receipt(invalid)!
		comparable_fleet_entries(previous, current) or {
			assert err.msg().contains(expected)
			continue
		}
		assert false, 'compared a receipt with scope changes'
	}
}

fn test_fleet_comparison_requires_approved_receipt_digests() ! {
	work := sourcecommand.temporary('vinix-fleet-comparison-test')!
	defer {
		os.rmdir_all(work) or {}
	}
	directory := os.join_path(work, 'receipt')
	host := comparison_host('alpha', 2201, 0)
	receipt := FleetReceipt{comparison_authority, comparison_source, [FleetEntry{host, ''}]}
	content := receipt.encode()
	digest := sha256.hexhash(content)
	fleetcore.write_receipt(directory, content)!
	assert load_approved_fleet_receipt(directory, digest)!.encode() == content
	empty_drift := compare_fleet([directory, digest, directory, digest], .repeated_drift)!
	assert empty_drift == '${fleet_repeated_drift_header}\nprevious-sha256\t${digest}\ncurrent-sha256\t${digest}\n${fleet_drift_columns}\n'
	for command in ['--compare-fleet', '--export-fleet-changes', '--export-fleet-repeated-status',
		'--list-fleet-repeated-absences', '--list-fleet-repeated-drift'] {
		for bad_args, reason in {
			[directory, 'a'.repeat(64), directory, digest].join('\t'): 'previous receipt: the fleet directory receipt differs'
			[directory, digest, directory, 'a'.repeat(64)].join('\t'): 'current receipt: the fleet directory receipt differs'
			[directory, digest, directory, ''].join('\t'):             'current receipt: supply an approved receipt SHA-256'
		} {
			run([command, ...bad_args.split('\t')]) or {
				assert err.msg().contains(reason)
				continue
			}
			assert false, 'compared a receipt without approval'
		}
	}
}

fn test_fleet_status_counts_only_the_exact_reviewed_host_scope() ! {
	work := sourcecommand.temporary('vinix-fleet-status-test')!
	defer { os.rmdir_all(work) or {} }
	alpha := comparison_host('alpha', 2201, 0)
	beta := comparison_host('beta', 2202, 1)
	gamma := comparison_host('gamma', 2203, 2)
	report := comparison_report([
		comparison_review('alice', 1000, 'match', 'alice@example.test', 'b'),
		comparison_review('bob', 1001, 'drift', 'other@example.test', 'b'),
		comparison_review('carol', 1002, 'absent', '-', 'b'),
		comparison_review('dan', 1003, 'absent', '-', 'b'),
	])
	receipt := FleetReceipt{comparison_authority, comparison_source, [
		FleetEntry{beta, ''},
		FleetEntry{alpha, report},
	]}
	rendered := receipt.encode()
	digest := sha256.hexhash(rendered)
	directory := os.join_path(work, 'review')
	fleetcore.write_receipt(directory, rendered)!
	inventory := os.join_path(work, 'inventory')
	os.write_file(inventory, [gamma, alpha, beta].map(it.row()).join('\n') + '\n')!
	expected := '{"format":1,"hosts":2,"empty_hosts":1,"match":1,"drift":1,"absent":2}'
	assert fleet_status(inventory, directory, digest, ['alpha', 'beta'])! == expected
	assert fleet_status(inventory, directory, digest, ['beta', 'alpha'])! == expected
	assert list_fleet_reviews(inventory, directory, digest, ['alpha', 'beta'], .absent)! ==
		fleet_absences_header + 'alpha\tcarol\nalpha\tdan\n'
	assert list_fleet_reviews(inventory, directory, digest, ['beta', 'alpha'], .drift)! ==
		fleet_drift_header + 'alpha\tbob\tbob@example.test\tother@example.test\n'
	for outside in [[]string{}, ['alpha'], ['alpha', 'beta', 'gamma'], ['alpha', 'gamma'], ['alpha', 'alpha']] {
		if _ := fleet_status(inventory, directory, digest, outside) {
			assert false, 'accepted incomplete or different receipt scope ${outside}'
		}
		for list in [FleetReviewList.absent, .drift] {
			if _ := list_fleet_reviews(inventory, directory, digest, outside, list) {
				assert false, 'listed ${list} for incomplete or different receipt scope ${outside}'
			}
		}
	}
	if _ := fleet_status(inventory, directory, 'a'.repeat(64), ['alpha', 'beta']) {
		assert false, 'accepted a receipt without its approved SHA-256'
	}
	for list in [FleetReviewList.absent, .drift] {
		if _ := list_fleet_reviews(inventory, directory, 'a'.repeat(64), ['alpha', 'beta'], list) {
			assert false, 'listed ${list} without the approved receipt SHA-256'
		}
	}
}

fn test_fleet_status_verifies_all_inventory_pins_even_for_empty_reports() ! {
	work := sourcecommand.temporary('vinix-fleet-status-test')!
	defer { os.rmdir_all(work) or {} }
	alpha := comparison_host('alpha', 2201, 0)
	beta := comparison_host('beta', 2202, 1)
	receipt := FleetReceipt{comparison_authority, comparison_source, [
		FleetEntry{alpha, ''},
		FleetEntry{beta, ''},
	]}
	rendered := receipt.encode()
	digest := sha256.hexhash(rendered)
	directory := os.join_path(work, 'review')
	fleetcore.write_receipt(directory, rendered)!
	inventory := os.join_path(work, 'inventory')
	os.write_file(inventory, [alpha, beta].map(it.row()).join('\n') + '\n')!
	assert fleet_status(inventory, directory, digest, ['beta', 'alpha'])! ==
		'{"format":1,"hosts":2,"empty_hosts":2,"match":0,"drift":0,"absent":0}'
	assert list_fleet_reviews(inventory, directory, digest, ['beta', 'alpha'], .absent)! == fleet_absences_header
	assert list_fleet_reviews(inventory, directory, digest, ['beta', 'alpha'], .drift)! == fleet_drift_header

	for changed in [
		fleetcore.Host{...beta, key: comparison_host('beta', 2202, 2).key},
		fleetcore.Host{...beta, address: 'elsewhere.example.test'},
		fleetcore.Host{...beta, port: 2212},
		fleetcore.Host{...beta, user: 'different-admin'},
		fleetcore.Host{...beta, lock_path: '/different-lock'},
	] {
		os.write_file(inventory, [alpha, changed].map(it.row()).join('\n') + '\n')!
		for list in [FleetReviewList.absent, .drift] {
			if _ := list_fleet_reviews(inventory, directory, digest, ['alpha', 'beta'], list) {
				assert false, 'listed ${list} despite an inventory row that differs from the receipt'
			}
		}
		fleet_status(inventory, directory, digest, ['alpha', 'beta']) or {
			assert err.msg() == 'the inventory rows differ from the pinned fleet directory receipt'
			continue
		}
		assert false, 'accepted an inventory row that differs from the reviewed row'
	}
}

fn test_fleet_lists_sort_across_hosts_and_omit_other_review_results() ! {
	work := sourcecommand.temporary('vinix-fleet-absences-test')!
	defer { os.rmdir_all(work) or {} }
	alpha := comparison_host('alpha', 2201, 0)
	zulu := comparison_host('zulu', 2202, 1)
	alice := comparison_review('alice', 1000, 'absent', '-', 'b')
	bob := comparison_review('bob', 1001, 'match', 'bob@example.test', 'b')
	carol := comparison_review('carol', 1002, 'drift', 'changed@example.test', 'b')
	dan := comparison_review('dan', 1003, 'absent', '-', 'b')
	eve := comparison_review('eve', 1004, 'drift', 'Eve.Cert@example.test', 'b')
	receipt := FleetReceipt{comparison_authority, comparison_source, [
		FleetEntry{zulu, comparison_report([eve, alice])},
		FleetEntry{alpha, comparison_report([eve, dan, bob, carol, alice])},
	]}
	rendered := receipt.encode()
	directory := os.join_path(work, 'review')
	fleetcore.write_receipt(directory, rendered)!
	inventory := os.join_path(work, 'inventory')
	os.write_file(inventory, [zulu, alpha].map(it.row()).join('\n') + '\n')!
	expected := 'vinix-ssh-reconciliation-fleet-absences\t1\nhost\taccount\nalpha\talice\nalpha\tdan\nzulu\talice\n'
	digest := sha256.hexhash(rendered)
	for scope in [['zulu', 'alpha'], ['alpha', 'zulu']] {
		assert list_fleet_reviews(inventory, directory, digest, scope, .absent)! == expected
		assert list_fleet_reviews(inventory, directory, digest, scope, .drift)! == fleet_drift_header +
			'alpha\tcarol\tcarol@example.test\tchanged@example.test\n' +
			'alpha\teve\teve@example.test\tEve.Cert@example.test\n' +
			'zulu\teve\teve@example.test\tEve.Cert@example.test\n'
	}
	os.chmod(directory, 0o755)!
	if _ := list_fleet_reviews(inventory, directory, digest, ['alpha', 'zulu'], .drift) {
		assert false, 'listed drift from a group-readable private receipt'
	}
}
