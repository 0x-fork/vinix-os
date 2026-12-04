// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import crypto.sha256
import encoding.base64
import os
import time
import tools.packages.pkgprotocol
import tools.sourcecommand
import x.json2

#include <unistd.h>
#include <signal.h>
#include <sys/stat.h>

fn C.isatty(int) int
$if macos || ios {
	fn C.mkfifo(&char, u16) i32
} $else {
	fn C.mkfifo(&char, u32) i32
}

const fixture_pin = '"architecture":"aarch64","repository":"organization","public_key":"' + 'c'.repeat(64) + '","minimum_sequence":1,"metadata_sha256":"' + 'd'.repeat(64) + '"'
const fixture_lock = '{"format":2,"architecture":"aarch64","packages":["editor"],"locked":[{"id":"editor","version":"1.2.3",' + fixture_pin + '},{"id":"runtime","version":"2.3.4",' + fixture_pin + '}]}\n'
const lock_location = '/home/alex/approved.json'

fn public_key(byte u8) string {
	mut wire := '\x00\x00\x00\x0bssh-ed25519\x00\x00\x00\x20'.bytes()
	wire << []u8{len: 32, init: byte}
	return base64.encode(wire)
}

fn review_reply(name string) pkgprotocol.Review {
	editor := pkgprotocol.ReviewPackage{
		id:           'editor'
		name:         'Editor workbench'
		version:      '1.2.3'
		architecture: 'aarch64'
		kind:         'native'
		repository:   'organization'
		public_key:   'c'.repeat(64)
		license:      'MIT'
		action:       'install'
		requested:    true
	}
	runtime := pkgprotocol.ReviewPackage{...editor, id: 'runtime', name: 'Runtime', version: '2.3.4', requested: false}
	return pkgprotocol.Review{
		format:       2
		architecture: 'aarch64'
		operation:    'deploy-add'
		fingerprint:  (if name == 'first' { 'a' } else { 'b' }).repeat(64)
		generation:   2
		names:        ['editor']
		requested:    ['editor']
		rows:         [editor, runtime]
		disk_needed:  4096
	}
}

fn audit_reply(digest string, drift bool, mode string) pkgprotocol.DeploymentAudit {
	mut rows := [pkgprotocol.DeploymentAuditRow{
		id:                'editor'
		status:            if drift { 'missing' } else { 'match' }
		expected_version:  '1.2.3'
		installed_version: if drift { '' } else { '1.2.3' }
	}]
	match mode {
		'changed-audit' {
			rows[0] = pkgprotocol.DeploymentAuditRow{
				id: 'editor', status: 'changed', expected_version: '1.2.3',
				installed_version: '1.2.2', differences: ['version']
			}
		}
		'unexpected-audit' {
			rows[0] = pkgprotocol.DeploymentAuditRow{
				id: 'extra', status: 'unexpected', installed_version: '1.2.3'
			}
		}
		else {}
	}
	if mode != 'missing-dependency' {
		version := if mode == 'wrong-dependency' { '3.4.5' } else { '2.3.4' }
		rows << pkgprotocol.DeploymentAuditRow{id: 'runtime', status: 'match',
			expected_version: version, installed_version: version}
	}
	return pkgprotocol.DeploymentAudit{
		format:            1
		generation:        3
		architecture:      'aarch64'
		deployment_sha256: digest
		matches:           !drift
		rows: rows
	}
}

fn check(value bool, message string) ! {
	if !value { return error(message) }
}

struct SavedApplyHost {
	host   string
	status string
}

struct SavedApplyResult {
	format        int
	review_sha256 string
	preflight     string
	exit_status   ?int
	hosts         []SavedApplyHost
}

fn read_saved_apply(path string) ![]SavedApplyResult {
	info := os.lstat(path)!
	check(info.get_filetype() == .regular && info.mode & 0o777 == 0o600
		&& info.uid == os.geteuid(), 'fleet result is not a private ordinary file')!
	body := os.read_file(path)!
	check(body.ends_with('\n'), 'fleet result ended with an incomplete record')!
	mut records := []SavedApplyResult{}
	for line in body.split_into_lines() {
		if line == '' { continue }
		record := json2.decode[SavedApplyResult](line)!
		check(record.format == 1 && record.hosts.map(it.host) == ['first', 'second']
			&& record.hosts.all(it.status in ['confirmed', 'unconfirmed', 'skipped'])
			&& json2.encode(record) == line, 'fleet result schema, fields or ordered aliases differ')!
		records << record
	}
	check(records.len > 0, 'fleet result has no checkpoints')!
	return records
}

fn fake_ssh(args []string) !int {
	separator := args.index('--')
	check(separator > 0 && args.len >= separator + 5, 'missing SSH destination or remote command')!
	options := args[..separator]
	destination, program, command := args[separator + 1], args[separator + 2], args[separator + 3..]
	check(destination in ['127.0.0.1', '127.0.0.2']! && program == '/usr/bin/vinix-package',
		'nonfixture destination or unsupported package entry point')!
	name := if destination == '127.0.0.1' { 'first' } else { 'second' }
	port := if name == 'first' { '2201' } else { '2202' }
	check(options[..8] == ['-F', '/dev/null', '-S', 'none', '-p', port, '-l', 'alex'],
		'missing direct SSH connection parameters')!
	for setting in ['BatchMode=yes', 'StrictHostKeyChecking=yes', 'HostKeyAlgorithms=ssh-ed25519',
		'HostKeyAlias=vinix-fleet-${name}', 'GlobalKnownHostsFile=none', 'UpdateHostKeys=no',
		'ClearAllForwardings=yes', 'ForwardAgent=no', 'ForwardX11=no'] {
		check(setting in options, 'missing SSH option ${setting}')!
	}
	pins := options.filter(it.starts_with('UserKnownHostsFile="'))
	check(pins.len == 1 && pins[0].ends_with('"'), 'missing temporary pin file')!
	known_hosts := os.read_file(pins[0].all_after('="').trim_right('"'))!
	wire := public_key(if name == 'first' { `a` } else { `b` })
	check(known_hosts.contains('vinix-fleet-${name} ssh-ed25519 ${wire}\n'), 'missing reviewed host key')!
	mut log := os.open_append(os.getenv('VINIX_FLEET_FIXTURE_LOG'))!
	defer { log.close() }
	log.writeln(json2.encode(args))!
	digest := sha256.hexhash(fixture_lock)
	mode := os.getenv('VINIX_FLEET_FIXTURE_MODE')
	if path := os.getenv_opt('VINIX_FLEET_RESULT_PATH') {
		record := read_saved_apply(path)!.last()
		check(record.exit_status == none, 'fleet result finalized before SSH')!
		if command[0] == '--json' {
			check(record.preflight == 'checking' && record.hosts.all(it.status == 'skipped'),
				'fleet result had an attempted alias during preflight')!
		} else {
			expected := if name == 'first' { ['unconfirmed', 'skipped'] } else { ['confirmed', 'unconfirmed'] }
			check(record.preflight in ['not_requested', 'passed'] && record.hosts.map(it.status) == expected,
				'fleet result failed to checkpoint before invoking SSH')!
		}
	}
	if command[0] == '--json' {
		check(options.contains('-T') && options.contains('-n') && !options.contains('-t'), 'read unexpectedly uses a terminal')!
		if command == ['--json', 'deployment-add-review', lock_location, digest] {
			if mode == 'refuse-review' && name == 'second' { return 255 }
			if mode == 'preflight-mixed' && name == 'first' { return 255 }
			mut review := review_reply(name)
			if mode == 'wrong-review' {
				review = pkgprotocol.Review{ ...review, operation: 'deploy' }
			}
			if mode.starts_with('preflight-') {
				review = pkgprotocol.Review{...review, disk_needed: 2048, disk_available: 8192}
				if name == 'second' {
					review = match mode {
						'preflight-fingerprint', 'preflight-mixed' {
							pkgprotocol.Review{...review, fingerprint: 'c'.repeat(64)}
						}
						'preflight-terms' {
							changed := pkgprotocol.ReviewPackage{...review.rows[0], name: 'Changed display name'}
							pkgprotocol.Review{...review, rows: [changed, review.rows[1]]}
						}
						'preflight-insufficient' { pkgprotocol.Review{...review, disk_available: 1024} }
						'preflight-changed-insufficient' {
							pkgprotocol.Review{...review, fingerprint: 'c'.repeat(64), disk_available: 1024}
						}
						'preflight-incomplete' { pkgprotocol.Review{...review, rows: review.rows[..1]} }
						else { review }
					}
				}
			}
			println(json2.encode(review))
			return 0
		}
		if command == ['--json', 'deployment-add-audit', lock_location, digest] {
			if mode == 'failed-audit' && name == 'first' { return 255 }
			if mode == 'failed-save' && name == 'second' { return 255 }
			drift := name == 'second' && mode != 'all-match'
			println(json2.encode(audit_reply(if mode == 'wrong-audit' {
				'e'.repeat(64)
			} else {
				digest
			}, drift, if name == 'second' { mode } else { '' })))
			return if drift { 3 } else { 0 }
		}
	}
	if command == ['admin', 'deployment-add-apply', review_reply(name).fingerprint, lock_location,
		digest] {
		check(options.contains('-t') && !options.contains('-n') && C.isatty(0) == 1 && C.isatty(1) == 1,
			'administrator action did not inherit its terminal')!
		if mode == 'interrupt-result' && name == 'second' {
			check(C.kill(C.getppid(), C.SIGTERM) == 0, 'could not interrupt the local fixture parent')!
			return 255
		}
		return if mode == 'failed-apply' || mode == 'failed-${name}'
			|| mode == 'preflight-failed-${name}' { 255 } else { 0 }
	}
	return error('unexpected package command')
}

fn capture(fleet string, args []string, env map[string]string) !sourcecommand.Output {
	return sourcecommand.capture([fleet, ...args], env, 15, 64 * 1024, unsafe { nil })
}

fn capture_terminal(fleet string, args []string, env map[string]string, work string) !sourcecommand.Output {
	mut child := sourcecommand.spawn_pty([fleet, ...args], env, work)!
	defer { child.close() or {} }
	mut output := ''
	mut buffer := []u8{len: 512}
	deadline := time.sys_mono_now() + 15 * time.second
	for time.sys_mono_now() < deadline {
		count := child.read(mut buffer, 100)!
		if count == 0 {
			check(child.settle(1)!, 'terminal fixture did not exit')!
			return sourcecommand.Output{ status: child.poll()!.return_code, stdout: output }
		}
		if count > 0 { output += buffer[..count].bytestr() }
		check(output.len <= 64 * 1024, 'excess terminal output')!
	}
	return error('terminal fixture timed out')
}

fn calls(log string) !int {
	if !os.exists(log) { return 0 }
	return os.read_lines(log)!.len
}

struct ComparedPackageState {
	status string
	installed_version string
	differences []string
}

struct ComparedPackage {
	id string
	change string
	previous ComparedPackageState
	current ComparedPackageState
}

struct ComparedHost {
	host string
	previous_generation u64
	current_generation u64
	changes []ComparedPackage
}

struct ComparedAudit {
	format int
	current_matches bool
	hosts []ComparedHost
}

fn qualify_audit_comparison(fleet string, work string, approved string, log string, env map[string]string) ! {
	previous := work + '/saved-audit'
	current := work + '/later-audit'
	deployment := work + '/lock.json'
	os.mkdir(current, mode: 0o700)!
	before := os.read_file(previous + '/audit.tsv')!
	old_pin := sha256.hexhash(before)
	lock_pin := sha256.hexhash(fixture_lock)
	lines := before.trim_right('\n').split('\n')
	fields := lines.last().split('\t')
	host_row := fields[..6].join('\t')
	// Capture ordering is independent of host selection order in the comparison.
	after := [lines[0], lines[1], host_row + '\t' + base64.encode_str(json2.encode(audit_reply(lock_pin,
		false, ''))), lines[2]].join('\n') + '\n'
	new_pin := sha256.hexhash(after)
	path := current + '/audit.tsv'
	os.write_file(path, after)!
	baseline_calls := calls(log)!
	resolved := capture(fleet, ['compare-audit', previous, old_pin, current, new_pin, deployment], env)!
	check(resolved.status == 0 && resolved.stderr == '', 'resolved audit comparison: ${resolved.stderr}')!
	comparison := json2.decode[ComparedAudit](resolved.stdout)!
	check(comparison.format == 1 && comparison.current_matches
		&& comparison.hosts.map(it.host) == ['first', 'second']
		&& comparison.hosts.all(it.previous_generation == 3 && it.current_generation == 3)
		&& comparison.hosts[0].changes.len == 0 && comparison.hosts[1].changes.len == 1,
		'comparison lost host identity, order, generation or coverage')!
	row := comparison.hosts[1].changes[0]
	check(row.id == 'editor' && row.change == 'resolved' && row.previous.status == 'missing'
		&& row.current.installed_version == '1.2.3', 'missing package was not resolved')!
	check(resolved == capture(fleet, ['compare-audit', previous, old_pin, current, new_pin, deployment], env)!,
		'comparison output was nondeterministic')!
	introduced := capture(fleet, ['compare-audit', current, new_pin, previous, old_pin, deployment], env)!
	other := json2.decode[ComparedAudit](introduced.stdout)!
	check(introduced.status == 3 && !other.current_matches && other.hosts[1].changes.len == 1
		&& other.hosts[1].changes[0].change == 'introduced', 'reverse comparison did not introduce drift')!
	same := capture(fleet, ['compare-audit', previous, old_pin, previous, old_pin, deployment], env)!
	check(same.status == 3 && json2.decode[ComparedAudit](same.stdout)!.hosts.all(it.changes.len == 0),
		'unchanged drift was reported as a change')!
	report := audit_reply(lock_pin, true, '')
	mut drifted_rows := report.rows.clone()
	drifted_rows[0] = pkgprotocol.DeploymentAuditRow{...report.rows[0], status: 'changed',
		installed_version: '1.1.0', differences: ['version']}
	version_row := host_row + '\t' + base64.encode_str(json2.encode(pkgprotocol.DeploymentAudit{...report, rows: drifted_rows}))
	version_only := [lines[0], lines[1], lines[2], version_row].join('\n') + '\n'
	drifted_rows[0] = pkgprotocol.DeploymentAuditRow{...drifted_rows[0], differences: ['metadata_sha256', 'version']}
	metadata_row := host_row + '\t' + base64.encode_str(json2.encode(pkgprotocol.DeploymentAudit{...report, rows: drifted_rows}))
	varied := [lines[0], lines[1], lines[2], metadata_row].join('\n') + '\n'
	local := work + '/version-audit'
	os.mkdir(local, mode: 0o700)!
	os.write_file(local + '/audit.tsv', version_only)!
	os.write_file(path, varied)!
	changed := capture(fleet, ['compare-audit', local, sha256.hexhash(version_only), current,
		sha256.hexhash(varied), deployment], env)!
	changed_hosts := json2.decode[ComparedAudit](changed.stdout)!.hosts
	check(changed.status == 3 && changed_hosts[1].changes.len == 1
		&& changed_hosts[1].changes[0].change == 'changed'
		&& changed_hosts[1].changes[0].current.differences == ['metadata_sha256', 'version'],
		'comparison ignored metadata-only changes in remaining drift')!
	for pin in ['', new_pin] {
		refused := capture(fleet, ['compare-audit', previous, old_pin, current, pin, deployment], env)!
		check(refused.status == 1 && refused.stdout == '', 'comparison accepted a missing or stale audit pin')!
	}
	omission := host_row + '\t' + base64.encode_str(json2.encode(audit_reply(lock_pin, false, 'missing-dependency')))
	for invalid, message in {
		after.replace(approved, 'f'.repeat(64)): 'different approved fleet receipts'
		after.replace(lock_pin, 'f'.repeat(64)): 'different architectures or deployment locks'
		after.replace(public_key(`b`), public_key(`c`)): 'pinned fleet inventory rows'
		lines[..3].join('\n') + '\n': 'different host aliases'
		[lines[0], lines[1], lines[2], omission].join('\n') + '\n': 'complete locked package set'
	} {
		os.write_file(path, invalid)!
		refused := capture(fleet, ['compare-audit', previous, old_pin, current, sha256.hexhash(invalid), deployment], env)!
		check(refused.status == 1 && refused.stdout == '' && refused.stderr.contains(message),
			'audit comparison did not refuse ${message}: ${refused.stderr}')!
	}
	os.write_file(path, after)!
	os.write_file(deployment, fixture_lock + ' ')!
	wrong_lock := capture(fleet, ['compare-audit', previous, old_pin, current, new_pin, deployment], env)!
	os.write_file(deployment, fixture_lock)!
	check(wrong_lock.status == 1 && wrong_lock.stdout == '' && wrong_lock.stderr.contains('local deployment lock differs')
		&& calls(log)! == baseline_calls, 'offline comparison accepted changed lock bytes or reached SSH')!
}

struct ComparedProposalState {
	action string
	version string
	installed_version string
	permissions []string
	installed_permissions_known bool
	installed_permissions []string
}

struct ComparedProposalRow {
	id string
	change string
	previous ?ComparedProposalState
	current ?ComparedProposalState
}

struct ComparedProposalHost {
	host string
	previous_generation u64
	current_generation u64
	previous_fingerprint string
	current_fingerprint string
	changes []ComparedProposalRow
}

struct ComparedProposals {
	format int
	architecture string
	lock_sha256 string
	previous_review_sha256 string
	current_review_sha256 string
	hosts []ComparedProposalHost
}

fn comparison_proposal(name string, current bool) pkgprotocol.Review {
	base := review_reply(name)
	permissions := if current { ['files', 'network'] } else { ['network', 'files'] }
	mut editor := pkgprotocol.ReviewPackage{...base.rows[0], permissions: permissions}
	mut runtime := pkgprotocol.ReviewPackage{...editor, id: 'runtime', name: 'Runtime', version: '2.3.4',
		requested: false, action: 'update', installed_version: '2.0.0', permissions: ['network'],
		installed_permissions_known: true, installed_permissions: ['files']}
	mut rows := []pkgprotocol.ReviewPackage{}
	if name == 'first' {
		preserved := pkgprotocol.ReviewPackage{...editor, id: if current { 'extra' } else { 'carry' },
			name: 'Preserved dependency', requested: false, action: 'keep', installed_version: editor.version}
		rows << preserved
		if current {
			editor = pkgprotocol.ReviewPackage{...editor, action: 'update', installed_version: '1.1.0'}
			runtime = pkgprotocol.ReviewPackage{...runtime, installed_permissions: ['audio']}
		}
	}
	rows << editor
	rows << runtime
	rows.sort(a.id < b.id)
	return pkgprotocol.Review{...base, rows: rows, generation: if current { u64(3) } else { base.generation },
		fingerprint: if current { 'd'.repeat(64) } else { base.fingerprint }}
}

fn receipt_review_row(line string, review pkgprotocol.Review) string {
	fields := line.split('\t')
	return fields[..6].join('\t') + '\t' + base64.encode_str(json2.encode(review))
}

fn expect_review_change_export(fleet string, args []string, status int, expected string,
	env map[string]string) !string {
	result := capture(fleet, ['export-review-changes', ...args], env)!
	check(result.status == status && result.stdout == expected + '\n' && result.stderr == '',
		'wrong shareable proposal report: ${result.stdout}${result.stderr}')!
	return result.stdout
}

fn qualify_review_comparison(fleet string, work string, log string, env map[string]string) ! {
	previous, current, deployment := work + '/previous-proposal', work + '/current-proposal', work + '/lock.json'
	os.mkdir(previous, mode: 0o700)!
	os.mkdir(current, mode: 0o700)!
	lines := os.read_lines(work + '/receipt/review.tsv')!
	final_first := comparison_proposal('first', true)
	first := receipt_review_row(lines[2], final_first)
	second := receipt_review_row(lines[3], comparison_proposal('second', true))
	before := [lines[0], lines[1], receipt_review_row(lines[2], comparison_proposal('first', false)),
		receipt_review_row(lines[3], comparison_proposal('second', false))].join('\n') + '\n'
	after := [lines[0], lines[1], second, first].join('\n') + '\n'
	os.write_file(previous + '/review.tsv', before)!
	path := current + '/review.tsv'
	os.write_file(path, after)!
	old_pin, new_pin := sha256.hexhash(before), sha256.hexhash(after)
	args := ['compare-reviews', previous, old_pin, current, new_pin, deployment]
	baseline_calls := calls(log)!
	mut offline := env.clone()
	offline['PATH'] = work + '/offline'
	os.mkdir(offline['PATH'])!
	result := capture(fleet, args, offline)!
	check(result.status == 3 && result.stderr == '', 'proposal comparison failed: ${result.stderr}')!
	comparison := json2.decode[ComparedProposals](result.stdout)!
	check(comparison.format == 1 && comparison.architecture == 'aarch64'
		&& comparison.lock_sha256 == sha256.hexhash(fixture_lock)
		&& comparison.previous_review_sha256 == old_pin && comparison.current_review_sha256 == new_pin
		&& comparison.hosts.map(it.host) == ['first', 'second']
		&& comparison.hosts.all(it.previous_generation == 2 && it.current_generation == 3
			&& it.previous_fingerprint != it.current_fingerprint), 'proposal comparison lost capture identity')!
	changes := comparison.hosts[0].changes
	check(changes.map(it.id) == ['carry', 'editor', 'extra', 'runtime']
		&& changes.map(it.change) == ['omitted', 'changed', 'added', 'changed']
		&& comparison.hosts[1].changes.len == 0, 'proposal comparison reported wrong row changes')!
	check(changes[0].current == none && changes[3].previous != none && changes[2].previous == none,
		'proposal comparison lost an absent package state')!
	old_editor := changes[1].previous or { return error('old editor review state is missing') }
	new_editor := changes[1].current or { return error('new editor review state is missing') }
	old_runtime := changes[3].previous or { return error('old runtime review state is missing') }
	new_runtime := changes[3].current or { return error('new runtime review state is missing') }
	check(old_editor.action == 'install' && new_editor.action == 'update' && new_editor.version == '1.2.3'
		&& new_editor.installed_version == '1.1.0' && new_editor.permissions == ['files', 'network']
		&& old_runtime.permissions == new_runtime.permissions && old_runtime.installed_permissions_known
		&& new_runtime.installed_permissions_known && old_runtime.installed_permissions == ['files']
		&& new_runtime.installed_permissions == ['audio'], 'proposal comparison lost actions, versions or permissions')!
	check(result == capture(fleet, args, offline)!, 'proposal comparison output was nondeterministic')!
	same := capture(fleet, ['compare-reviews', previous, old_pin, previous, old_pin, deployment], offline)!
	check(same.status == 0 && json2.decode[ComparedProposals](same.stdout)!.hosts.all(it.changes.len == 0),
		'identical proposal had row differences')!
	os.write_file(work + '/proposal-comparison.json', result.stdout)!
	os.write_file(work + '/proposal-comparison-identical.json', same.stdout)!
	exported := expect_review_change_export(fleet, args[1..], 3,
		'{"format":1,"hosts":2,"added":1,"omitted":1,"changed":2}', offline)!
	os.write_file(work + '/proposal-change-counts.json', exported)!
	unchanged := expect_review_change_export(fleet, [previous, old_pin, previous, old_pin, deployment],
		0, '{"format":1,"hosts":2,"added":0,"omitted":0,"changed":0}', offline)!
	os.write_file(work + '/proposal-change-counts-identical.json', unchanged)!
	for command in ['compare-reviews', 'export-review-changes'] {
		for pin in ['', old_pin] {
			refused := capture(fleet, [command, previous, old_pin, current, pin, deployment], offline)!
			check(refused.status == 1 && refused.stdout == '', '${command} accepted a missing or stale pin')!
		}
	}
	missing := receipt_review_row(lines[2], pkgprotocol.Review{...final_first, rows: final_first.rows.filter(it.id != 'runtime')})
	mut wrong_rows := final_first.rows.clone()
	wrong_rows[wrong_rows.len - 1] = pkgprotocol.ReviewPackage{...wrong_rows.last(), version: '9.9.9'}
	wrong_version := receipt_review_row(lines[2], pkgprotocol.Review{...final_first, rows: wrong_rows})
	for invalid, message in {
		after.replace(sha256.hexhash(fixture_lock), 'e'.repeat(64)): 'different architectures, deployment locks or requested roots'
		after.replace(public_key(`b`), public_key(`c`)): 'pinned fleet inventory rows'
		[lines[0], lines[1], first].join('\n') + '\n': 'different host aliases'
		[lines[0], lines[1], second, missing].join('\n') + '\n': 'complete locked package set'
		[lines[0], lines[1], second, wrong_version].join('\n') + '\n': 'complete locked package set'
	} {
		os.write_file(path, invalid)!
		for command in ['compare-reviews', 'export-review-changes'] {
			refused := capture(fleet, [command, previous, old_pin, current, sha256.hexhash(invalid), deployment], offline)!
			check(refused.status == 1 && refused.stdout == '' && refused.stderr.contains(message),
				'${command} did not refuse ${message}: ${refused.stderr}')!
		}
	}
	os.write_file(path, after)!
	os.write_file(deployment, fixture_lock + ' ')!
	for command in ['compare-reviews', 'export-review-changes'] {
		wrong_lock := capture(fleet, [command, ...args[1..]], offline)!
		check(wrong_lock.status == 1 && wrong_lock.stdout == ''
			&& wrong_lock.stderr.contains('local deployment lock differs'),
			'${command} accepted different lock bytes')!
	}
	os.write_file(deployment, fixture_lock)!
	check(calls(log)! == baseline_calls, 'offline proposal comparison reached SSH')!
}

fn qualify_saved_audit(fleet string, work string, approved string, log string, mut env map[string]string) ! {
	config := work + '/inventory.tsv'
	deployment := work + '/lock.json'
	output := work + '/saved-audit'
	args := ['audit-save', config, work + '/receipt', approved, deployment, output, 'first', 'second']
	initial_calls := calls(log)!
	os.write_file(deployment, fixture_lock + ' ')!
	bad_lock := capture(fleet, args, env)!
	check(bad_lock.status == 1 && bad_lock.stderr.contains('local deployment lock differs')
		&& calls(log)! == initial_calls && !os.exists(output), 'a modified local lock reached SSH')!
	os.write_file(deployment, fixture_lock)!
	for index, mode in ['failed-save', 'missing-dependency', 'wrong-dependency'] {
		env['VINIX_FLEET_FIXTURE_MODE'] = mode
		result := capture(fleet, args, env)!
		check(result.status == 1 && result.stdout == '' && !os.exists(output)
			&& calls(log)! == initial_calls + (index + 1) * 2, 'an incomplete audit was saved: ${mode}')!
		if mode != 'failed-save' {
			check(result.stderr.contains('complete locked package set'), 'an incorrect dependency reached the saved audit')!
		}
	}
	env['VINIX_FLEET_FIXTURE_MODE'] = ''
	saved := capture(fleet, args, env)!
	path := output + '/audit.tsv'
	text := os.read_file(path)!
	digest := sha256.hexhash(text)
	after_save := calls(log)!
	check(saved.status == 3 && saved.stdout.contains('Audit SHA-256 ${digest}')
		&& os.stat(output)!.mode & 0o777 == 0o700 && after_save == initial_calls + 8, 'drift was not saved with its digest')!
	check(capture(fleet, args, env)!.status == 1 && os.read_file(path)! == text,
		'saved audit was overwritten')!
	inspect := ['inspect-audit', output, deployment, digest]
	seen := capture(fleet, inspect, env)!
	check(seen.status == 3 && seen.stdout.contains('Audit SHA-256 ${digest}')
		&& seen.stdout.contains('Approved fleet receipt SHA-256 ${approved}')
		&& seen.stdout.contains('first match') && seen.stdout.contains('second drift')
		&& seen.stdout.contains('"id":"runtime"') && calls(log)! == after_save,
		'offline inspection lost the saved audit: ${seen.stdout}${seen.stderr}')!
	mut rows := text.trim_right('\n').split('\n')
	fields := rows.last().split('\t')
	rows[rows.len - 1] = fields[..6].join('\t') + '\t' + base64.encode_str(json2.encode(audit_reply(
		sha256.hexhash(fixture_lock), true, 'missing-dependency')))
	os.write_file(path, rows.join('\n') + '\n')!
	check(capture(fleet, inspect, env)!.stderr.contains('audit differs from the approved SHA-256'),
		'the saved SHA-256 did not detect an edited audit')!
	partial := capture(fleet, inspect[..inspect.len - 1], env)!
	check(partial.status == 1 && partial.stdout == '' && partial.stderr.contains('complete locked package set')
		&& calls(log)! == after_save, 'offline inspection accepted missing locked dependencies')!
	os.write_file(path, text)!
}

fn qualify_audit_save_all(fleet string, work string, inventory string, log string, mut env map[string]string) ! {
	config := work + '/inventory.tsv'
	deployment := work + '/lock.json'
	receipt := work + '/all-audit-review'
	output := work + '/saved-audit-all'
	check(capture(fleet, ['review', config, deployment, receipt, 'second', 'first'], env)!.status == 0,
		'could not review both coverage targets in reverse order')!
	approved := sha256.hexhash(os.read_file(receipt + '/review.tsv')!)
	args := ['audit-save-all', config, receipt, approved, deployment, output]
	initial := calls(log)!
	check(capture(fleet, [...args, 'first'], env)!.status == 1, 'full coverage accepted an alias override')!
	check(capture(fleet, ['audit-save', ...args[1..]], env)!.status == 1,
		'explicit coverage accepted an empty alias list')!
	lines := inventory.split_into_lines()
	for changed in [inventory.replace(public_key(`b`), public_key(`c`)), lines[0] + '\n'] {
		os.write_file(config, changed)!
		refused := capture(fleet, args, env)!
		check(refused.status == 1 && refused.stdout == '' && refused.stderr.contains('second')
			&& calls(log)! == initial && !os.exists(output), 'a changed or missing later host reached SSH')!
	}
	os.write_file(config, lines[1] + '\n' + lines[0] + '\n' +
		'unreviewed\t127.0.0.3\t2203\talex\t${public_key(`c`)}\t${lock_location}\n')!
	for index, mode in ['failed-save', '', 'all-match'] {
		env['VINIX_FLEET_FIXTURE_MODE'] = mode
		directory := if index == 2 { output + '-matched' } else { output }
		start := calls(log)!
		result := capture(fleet, [...args[..5], directory], env)!
		attempted := os.read_lines(log)![start..]
		check(attempted.len == 2 && attempted[0].contains('HostKeyAlias=vinix-fleet-first')
			&& attempted[1].contains('HostKeyAlias=vinix-fleet-second'), 'full coverage used a different host set or order')!
		if index == 0 {
			check(result.status == 1 && result.stdout == '' && result.stderr.contains('second returned status')
				&& !os.exists(directory), 'a later SSH failure published partial coverage')!
			continue
		}
		status := if index == 1 { 3 } else { 0 }
		text := os.read_file(directory + '/audit.tsv')!
		digest := sha256.hexhash(text)
		check(result.status == status && result.stdout.contains('Captured 2 host audits. Audit SHA-256 ${digest}')
			&& os.stat(directory)!.mode & 0o777 == 0o700, 'full coverage lost the audit status, digest or private mode')!
		seen := capture(fleet, ['inspect-audit', directory, deployment, digest], env)!
		check(seen.status == status && seen.stdout.contains('Approved fleet receipt SHA-256 ${approved}')
			&& seen.stdout.contains('first match') && seen.stdout.contains(if index == 1 { 'second drift' } else { 'second match' })
			&& seen.stdout.count('"id":"runtime"') == 2 && calls(log)! == start + 2,
			'full coverage did not retain all host and dependency rows')!
	}
	os.write_file(config, inventory)!
	env['VINIX_FLEET_FIXTURE_MODE'] = ''
}

fn expected_audit_export(matching_hosts int, drifting_hosts int, matching_rows int, drifting_rows int,
	differences map[string]int) string {
	mut fields := []string{}
	for field in ['architecture', 'metadata_sha256', 'public_key', 'repository', 'requested', 'sequence', 'version'] {
		fields << '{"field":"${field}","count":${differences[field]}}'
	}
	return '{"format":1,"matching_hosts":${matching_hosts},"drifting_hosts":${drifting_hosts},"matching_rows":${matching_rows},"drifting_rows":${drifting_rows},"drift_fields":[${fields.join(',')}]}\n'
}

fn expect_audit_change_export(fleet string, previous []string, current []string, review []string,
	status int, counts [3]int, offline map[string]string) !string {
	result := capture(fleet, ['export-audit-changes', ...previous, ...current, ...review], offline)!
	expected := '{"format":1,"introduced":${counts[0]},"resolved":${counts[1]},"changed":${counts[2]}}\n'
	check(result.status == status && result.stdout == expected && result.stderr == '',
		'wrong count-only audit comparison: ${result.status} ${result.stdout}${result.stderr}')!
	return result.stdout
}

fn qualify_audit_verification(fleet string, work string, log string, env map[string]string) ! {
	receipt := work + '/all-audit-review'
	proposal := os.read_file(receipt + '/review.tsv')!
	approved := sha256.hexhash(proposal)
	deployment := work + '/lock.json'
	lock_pin := sha256.hexhash(fixture_lock)
	mut offline := env.clone()
	offline['PATH'] = work + '/no-ssh'
	os.mkdir(offline['PATH'], mode: 0o700)!
	initial := calls(log)!
	help := capture(fleet, ['--help'], offline)!
	check(help.status == 0 && help.stdout.contains('verify-audit AUDIT_DIR AUDIT_SHA256 REVIEW_DIR REVIEW_SHA256 LOCK')
		&& help.stdout.contains('export-audit AUDIT_DIR AUDIT_SHA256 REVIEW_DIR REVIEW_SHA256 LOCK')
		&& help.stdout.contains('export-audit-changes PREVIOUS_DIR PREVIOUS_SHA256 CURRENT_DIR CURRENT_SHA256 REVIEW_DIR REVIEW_SHA256 LOCK'),
		'offline full audit verification or its export was missing from help')!
	for suffix, second in {'': 'drift', '-matched': 'match'} {
		dir := work + '/saved-audit-all' + suffix
		pin := sha256.hexhash(os.read_file(dir + '/audit.tsv')!)
		args := ['verify-audit', dir, pin, receipt, approved, deployment]
		result := capture(fleet, args, offline)!
		status := if second == 'match' { 0 } else { 3 }
		expected := '{"format":1,"architecture":"aarch64","audit_sha256":"${pin}","review_sha256":"${approved}","lock_sha256":"${lock_pin}","hosts":[{"host":"first","status":"match"},{"host":"second","status":"${second}"}]}\n'
		check(result.status == status && result.stdout == expected && result.stderr == '',
			'wrong verified audit output: ${result.status} ${result.stdout}${result.stderr}')!
		os.write_file(work + '/verified-audit${suffix}.json', result.stdout)!
		exported := capture(fleet, ['export-audit', ...args[1..]], offline)!
		drift := if second == 'match' { 0 } else { 1 }
		check(exported.status == status && exported.stdout == expected_audit_export(2 - drift, drift,
			4 - drift, drift, {}) && exported.stderr == '', 'wrong count-only audit export: ${exported.stdout}${exported.stderr}')!
		os.write_file(work + '/exported-audit${suffix}.json', exported.stdout)!
	}
	modified := work + '/modified-audit'
	os.mkdir(modified, mode: 0o700)!
	audit_path := modified + '/audit.tsv'
	saved := os.read_file(work + '/saved-audit-all/audit.tsv')!
	lines := saved.split_into_lines()
	fields := lines.last().split('\t')
	report := audit_reply(lock_pin, false, '')
	changed := pkgprotocol.DeploymentAudit{
		...report
		matches: false
		rows: [
			pkgprotocol.DeploymentAuditRow{
				...report.rows[0]
				status: 'changed'
				installed_version: '9.8.7'
				differences: ['metadata_sha256', 'sequence', 'version']
			},
			pkgprotocol.DeploymentAuditRow{
				...report.rows[1]
				status: 'changed'
				differences: ['metadata_sha256', 'public_key']
			},
		]
	}
	changed_row := fields[..6].join('\t') + '\t' + base64.encode_str(json2.encode(changed))
	changed_audit := [lines[0], lines[1], lines[2], changed_row].join('\n') + '\n'
	os.write_file(audit_path, changed_audit)!
	exported := capture(fleet, ['export-audit', modified, sha256.hexhash(changed_audit), receipt, approved, deployment], offline)!
	check(exported.status == 3 && exported.stderr == ''
		&& exported.stdout == expected_audit_export(1, 1, 2, 2, {'metadata_sha256': 2, 'public_key': 1, 'sequence': 1, 'version': 1}),
		'export did not count overlaps without exposing report data: ${exported.stdout}${exported.stderr}')!
	os.write_file(work + '/exported-audit-changed.json', exported.stdout)!
	old := [work + '/saved-audit-all', sha256.hexhash(saved)]
	matched := work + '/saved-audit-all-matched'
	clean := [matched, sha256.hexhash(os.read_file(matched + '/audit.tsv')!)]
	drifted := [modified, sha256.hexhash(changed_audit)]
	approved_scope := [receipt, approved, deployment]
	os.write_file(work + '/audit-change-counts-resolved.json',
		expect_audit_change_export(fleet, old, clean, approved_scope, 0, [0, 1, 0]!, offline)!)!
	os.write_file(work + '/audit-change-counts-introduced.json',
		expect_audit_change_export(fleet, clean, old, approved_scope, 3, [1, 0, 0]!, offline)!)!
	os.write_file(work + '/audit-change-counts-changed.json',
		expect_audit_change_export(fleet, old, drifted, approved_scope, 3, [1, 0, 1]!, offline)!)!
	os.write_file(work + '/audit-change-counts-identical.json',
		expect_audit_change_export(fleet, old, old, approved_scope, 3, [0, 0, 0]!, offline)!)!
	omission := fields[..6].join('\t') + '\t' + base64.encode_str(json2.encode(audit_reply(lock_pin, true, 'missing-dependency')))
	for invalid, message in {
		lines[..3].join('\n') + '\n': 'complete reviewed host set'
		saved.replace('second\t127.0.0.2', 'other\t127.0.0.2'): 'complete reviewed host set'
		saved.replace(public_key(`b`), public_key(`c`)): 'pinned reviewed host'
		saved.replace('${lock_location}\t', '/home/alex/other.json\t'): 'pinned reviewed host'
		saved.replace(approved, 'f'.repeat(64)): 'different approved fleet receipt'
		saved.replace(lock_pin, 'f'.repeat(64)): 'review architecture or deployment lock'
		saved.replace('\naarch64\t', '\nx86_64\t'): 'review architecture or deployment lock'
		[lines[0], lines[1], lines[2], omission].join('\n') + '\n': 'complete locked package set'
	} {
		os.write_file(audit_path, invalid)!
		for command in ['verify-audit', 'export-audit'] {
			refused := capture(fleet, [command, modified, sha256.hexhash(invalid), receipt, approved, deployment], offline)!
			check(refused.status == 1 && refused.stdout == '' && refused.stderr.contains(message),
				'${command} did not refuse ${message}: ${refused.stderr}')!
		}
		bad := [modified, sha256.hexhash(invalid)]
		for pair in [[...old, ...bad], [...bad, ...old], [...bad, ...bad]] {
			refused := capture(fleet, ['export-audit-changes', ...pair, ...approved_scope], offline)!
			check(refused.status == 1 && refused.stdout == '' && refused.stderr.contains(message),
				'count-only comparison did not refuse ${message}: ${refused.stderr}')!
		}
	}
	os.write_file(audit_path, saved)!
	pin := sha256.hexhash(saved)
	for audit_pin, review_pin in {'': approved, 'f'.repeat(64): approved, pin: 'f'.repeat(64)} {
		for command in ['verify-audit', 'export-audit'] {
			refused := capture(fleet, [command, modified, audit_pin, receipt, review_pin, deployment], offline)!
			check(refused.status == 1 && refused.stdout == '' && refused.stderr.contains('SHA-256'),
				'${command} accepted a missing or stale pin')!
		}
		refused := capture(fleet, ['export-audit-changes', ...old, modified, audit_pin, receipt, review_pin, deployment], offline)!
		check(refused.status == 1 && refused.stdout == '' && refused.stderr.contains('SHA-256'),
			'count-only comparison accepted a missing or stale pin')!
	}
	for command in ['verify-audit', 'export-audit'] {
		no_review_pin := capture(fleet, [command, modified, pin, receipt, '', deployment], offline)!
		check(no_review_pin.status == 1 && no_review_pin.stdout == '' && no_review_pin.stderr.contains('receipt SHA-256'),
			'${command} accepted a missing review pin')!
	}
	missing_review := capture(fleet, ['export-audit-changes', ...old, ...clean, receipt, '', deployment], offline)!
	check(missing_review.status == 1 && missing_review.stdout == '' && missing_review.stderr.contains('receipt SHA-256'),
		'count-only comparison accepted a missing review pin')!
	os.write_file(deployment, fixture_lock + ' ')!
	for command in ['verify-audit', 'export-audit'] {
		wrong_lock := capture(fleet, [command, modified, pin, receipt, approved, deployment], offline)!
		check(wrong_lock.status == 1 && wrong_lock.stdout == '' && wrong_lock.stderr.contains('local deployment lock differs'),
			'${command} accepted different deployment lock bytes')!
	}
	wrong_lock := capture(fleet, ['export-audit-changes', ...old, ...clean, ...approved_scope], offline)!
	check(wrong_lock.status == 1 && wrong_lock.stdout == '' && wrong_lock.stderr.contains('local deployment lock differs'),
		'count-only comparison accepted different deployment lock bytes')!
	os.write_file(deployment, fixture_lock)!
	mut proposal_lines := proposal.split_into_lines()
	review := review_reply('second')
	proposal_lines[2] = receipt_review_row(proposal_lines[2], pkgprotocol.Review{...review, rows: review.rows[..1]})
	incomplete := proposal_lines.join('\n') + '\n'
	new_approval := sha256.hexhash(incomplete)
	os.write_file(receipt + '/review.tsv', incomplete)!
	bound_to_incomplete := saved.replace(approved, new_approval)
	os.write_file(audit_path, bound_to_incomplete)!
	for command in ['verify-audit', 'export-audit'] {
		bad_review := capture(fleet, [command, modified, sha256.hexhash(bound_to_incomplete), receipt,
			new_approval, deployment], offline)!
		check(bad_review.status == 1 && bad_review.stdout == '' && bad_review.stderr.contains('review differs from the complete locked package set'),
			'${command} accepted an incomplete proposal')!
	}
	bound := [modified, sha256.hexhash(bound_to_incomplete)]
	bad_review := capture(fleet, ['export-audit-changes', ...bound, ...bound, receipt, new_approval, deployment], offline)!
	check(bad_review.status == 1 && bad_review.stdout == '' && bad_review.stderr.contains('review differs from the complete locked package set'),
		'count-only comparison accepted an incomplete proposal')!
	os.write_file(receipt + '/review.tsv', proposal)!
	check(calls(log)! == initial, 'offline audit verification or export reached SSH')!
}

fn qualify_audit_all(fleet string, work string, inventory string, log string, mut env map[string]string) ! {
	config := work + '/inventory.tsv'
	receipt := work + '/all-audit-review'
	approved := sha256.hexhash(os.read_file(receipt + '/review.tsv')!)
	deployment := work + '/lock.json'
	args := [config, receipt, approved, deployment]
	verbs := ['audit-all', 'export-audit-all']
	initial := calls(log)!
	help := capture(fleet, ['--help'], env)!
	lines := inventory.split_into_lines()
	for verb in verbs {
		check(help.status == 0 && help.stdout.contains('vinix-fleet ${verb} INVENTORY RECEIPT_DIR SHA256 LOCK'),
			'${verb} was missing from help')!
		override := capture(fleet, [verb, ...args, 'first'], env)!
		check(override.status == 1 && override.stdout == '', '${verb} accepted an alias override')!
		wrong_pin := capture(fleet, [verb, config, receipt, '0'.repeat(64), deployment], env)!
		check(wrong_pin.status == 1 && wrong_pin.stdout == '' && wrong_pin.stderr.contains('approved SHA-256'),
			'${verb} ignored the approved review digest')!
		os.write_file(deployment, fixture_lock + ' ')!
		wrong_lock := capture(fleet, [verb, ...args], env)!
		os.write_file(deployment, fixture_lock)!
		check(wrong_lock.status == 1 && wrong_lock.stdout == '' && wrong_lock.stderr.contains('local deployment lock differs'),
			'${verb} accepted a different deployment lock')!
		for changed in [inventory.replace(public_key(`b`), public_key(`c`)), lines[0] + '\n'] {
			os.write_file(config, changed)!
			refused := capture(fleet, [verb, ...args], env)!
			check(refused.status == 1 && refused.stdout == '' && refused.stderr.contains('second'),
				'${verb} accepted a changed or missing reviewed inventory row')!
		}
		os.write_file(config, inventory)!
	}
	check(calls(log)! == initial, 'invalid full audit reached SSH')!
	os.write_file(config, lines[1] + '\n' + lines[0] + '\n' +
		'unreviewed\t127.0.0.3\t2203\talex\t${public_key(`c`)}\t${lock_location}\n')!
	for mode, expected in {
		'all-match': ['match', 'match']
		'': ['match', 'drift']
		'failed-audit': ['unavailable', 'drift']
		'failed-save': ['match', 'unavailable']
		'missing-dependency': ['match', 'unavailable']
		'wrong-dependency': ['match', 'unavailable']
		'wrong-audit': ['unavailable', 'unavailable']
	} {
		env['VINIX_FLEET_FIXTURE_MODE'] = mode
		matching := expected.filter(it == 'match').len
		drifting := expected.filter(it == 'drift').len
		unavailable := expected.filter(it == 'unavailable').len
		status := if unavailable > 0 { 1 } else if drifting > 0 { 3 } else { 0 }
		summary := if unavailable > 0 { 'unavailable' } else if drifting > 0 { 'drift' } else { 'match' }
		for verb in verbs {
			start := calls(log)!
			result := capture(fleet, [verb, ...args], env)!
			attempted := os.read_lines(log)![start..]
			check(attempted.len == 2 && attempted[0].contains('HostKeyAlias=vinix-fleet-first')
				&& attempted[1].contains('HostKeyAlias=vinix-fleet-second'), '${verb} used a different host set or order')!
			if verb == 'export-audit-all' {
				report := '{"format":1,"status":"${summary}","matching_hosts":${matching},"drifting_hosts":${drifting},"unavailable_hosts":${unavailable}}\n'
				diagnostic := if unavailable > 0 { 'vinix-fleet: one or more reviewed host audits were unavailable\n' } else { '' }
				check(result.status == status && result.stdout == report && result.stderr == diagnostic,
					'wrong count-only audit report for ${mode}: ${result.status} ${result.stdout}${result.stderr}')!
			} else {
				report := '{"format":1,"architecture":"aarch64","review_sha256":"${approved}","lock_sha256":"${sha256.hexhash(fixture_lock)}","hosts":[{"host":"first","status":"${expected[0]}"},{"host":"second","status":"${expected[1]}"}]}\n'
				check(result.status == status && result.stdout == report && (result.stderr != '') == (status == 1),
					'wrong detailed audit report for ${mode}: ${result.status} ${result.stdout}${result.stderr}')!
			}
		}
	}
	os.write_file(config, inventory)!
	env['VINIX_FLEET_FIXTURE_MODE'] = ''
}

struct CheckedReviewSpace {
	needed_bytes    u64
	available_bytes u64
	reserve_bytes   u64
	sufficient      bool
}

struct CheckedReviewHost {
	host   string
	status string
	space  ?CheckedReviewSpace
}

struct CheckedReview {
	format        int
	architecture  string
	review_sha256 string
	lock_sha256   string
	hosts         []CheckedReviewHost
}

fn qualify_check_review(fleet string, work string, inventory string, log string, mut env map[string]string) ! {
	config := work + '/inventory.tsv'
	receipt := work + '/all-audit-review'
	path := receipt + '/review.tsv'
	proposal := os.read_file(path)!
	approved := sha256.hexhash(proposal)
	deployment := work + '/lock.json'
	args := [config, receipt, approved, deployment]
	verbs := ['check-review', 'export-review-check']
	initial := calls(log)!
	help := capture(fleet, ['--help'], env)!
	for verb in verbs {
		check(help.status == 0 && help.stdout.contains('vinix-fleet ${verb} INVENTORY RECEIPT_DIR SHA256 LOCK'),
			'${verb} was missing from help')!
		extra := capture(fleet, [verb, ...args, 'first'], env)!
		check(extra.status == 1 && extra.stdout == '', '${verb} accepted an alias override')!
		wrong_digest := capture(fleet, [verb, config, receipt, '0'.repeat(64), deployment], env)!
		check(wrong_digest.status == 1 && wrong_digest.stdout == '' && wrong_digest.stderr.contains('approved SHA-256'),
			'${verb} ignored the approved receipt digest')!
	}
	os.write_file(deployment, fixture_lock + ' ')!
	for verb in verbs {
		wrong_lock := capture(fleet, [verb, ...args], env)!
		check(wrong_lock.status == 1 && wrong_lock.stdout == '' && wrong_lock.stderr.contains('local deployment lock differs'),
			'${verb} ignored the approved lock digest')!
	}
	os.write_file(deployment, fixture_lock)!
	lines := inventory.split_into_lines()
	for changed in [inventory.replace(public_key(`b`), public_key(`c`)), lines[0] + '\n'] {
		os.write_file(config, changed)!
		for verb in verbs {
			refused := capture(fleet, [verb, ...args], env)!
			check(refused.status == 1 && refused.stdout == '' && refused.stderr.contains('second'),
				'${verb} accepted a changed or missing reviewed pin')!
		}
	}
	os.write_file(config, lines[1] + '\n' + lines[0] + '\n' +
		'unreviewed\t127.0.0.3\t2203\talex\t${public_key(`c`)}\t${lock_location}\n')!
	mut rows := proposal.trim_right('\n').split('\n')
	last := rows.last().split('\t')
	incomplete := review_reply(last[0])
	rows[rows.len - 1] = last[..6].join('\t') + '\t' + base64.encode_str(json2.encode(
		pkgprotocol.Review{...incomplete, rows: incomplete.rows[..1]}))
	edited := rows.join('\n') + '\n'
	os.write_file(path, edited)!
	for verb in verbs {
		bad_rows := capture(fleet, [verb, config, receipt, sha256.hexhash(edited), deployment], env)!
		check(bad_rows.status == 1 && bad_rows.stdout == '' && bad_rows.stderr.contains('complete locked package set')
			&& calls(log)! == initial, 'invalid local inputs or incomplete approved proposal reached SSH through ${verb}')!
	}
	os.write_file(path, proposal)!
	for mode, expected in {
		'preflight-fit':          ['match', 'match']
		'preflight-fingerprint': ['match', 'changed']
		'preflight-terms':       ['match', 'changed']
		'preflight-insufficient': ['match', 'match']
		'preflight-changed-insufficient': ['match', 'changed']
		'preflight-incomplete':   ['match', 'unavailable']
		'preflight-mixed':        ['unavailable', 'changed']
	} {
		env['VINIX_FLEET_FIXTURE_MODE'] = mode
		start := calls(log)!
		result := capture(fleet, ['check-review', ...args], env)!
		attempted := os.read_lines(log)![start..]
		check(attempted.len == 2 && attempted[0].contains('HostKeyAlias=vinix-fleet-first')
			&& attempted[1].contains('HostKeyAlias=vinix-fleet-second')
			&& attempted.all(it.contains('"deployment-add-review"')), 'live check used an unexpected SSH command or host order')!
		insufficient := mode in ['preflight-insufficient', 'preflight-changed-insufficient']!
		code := if 'unavailable' in expected { 1 } else if 'changed' in expected || insufficient { 3 } else { 0 }
		check(result.status == code && (result.stderr != '') == (code == 1),
			'live check returned the wrong result for ${mode}: ${result.status} ${result.stdout}${result.stderr}')!
		report := json2.decode[CheckedReview](result.stdout)!
		check(report.format == 1 && report.architecture == 'aarch64' && report.review_sha256 == approved
			&& report.lock_sha256 == sha256.hexhash(fixture_lock) && report.hosts.map(it.host) == ['first', 'second']
			&& report.hosts.map(it.status) == expected, 'invalid live check report for ${mode}: ${result.stdout}')!
		for index, host in report.hosts {
			if host.status == 'unavailable' {
				check(host.space == none, 'an unavailable host reported a disk-space sample')!
				continue
			}
			space := host.space or { return error('live check omitted a fresh space sample') }
			host_short := index == 1 && insufficient
			expected_available := if host_short { u64(1024) } else { u64(8192) }
			check(space.needed_bytes == 2048 && space.available_bytes == expected_available
				&& space.reserve_bytes == 0 && space.sufficient == !host_short,
				'incorrect fresh space result for ${mode}: ${result.stdout}')!
		}
		exported := capture(fleet, ['export-review-check', ...args], env)!
		ready := int(expected[0] == 'match') + int(expected[1] == 'match' && !insufficient)
		changed := expected.filter(it == 'changed').len
		unavailable := expected.filter(it == 'unavailable').len
		counts := '{"format":1,"hosts":2,"ready":${ready},"changed":${changed},"insufficient_space":${int(insufficient)},"unavailable":${unavailable}}\n'
		check(exported.status == code && exported.stdout == counts && exported.stderr == '',
			'incorrect count-only live result for ${mode}: ${exported.status} ${exported.stdout}${exported.stderr}')!
		export_attempted := os.read_lines(log)![start + attempted.len..]
		check(export_attempted.len == attempted.len, 'count-only live check changed the number of SSH requests')!
		for index, line in export_attempted {
			expected_request := json2.decode[[]string](attempted[index])!.filter(!it.starts_with('UserKnownHostsFile='))
			export_request := json2.decode[[]string](line)!.filter(!it.starts_with('UserKnownHostsFile='))
			check(export_request == expected_request, 'count-only live check changed the SSH requests or their order')!
		}
	}
	os.write_file(config, inventory)!
	env['VINIX_FLEET_FIXTURE_MODE'] = ''
}

fn qualify_apply_all(fleet string, work string, inventory string, log string, mut env map[string]string) ! {
	config := work + '/inventory.tsv'
	receipt := work + '/rollout'
	read := ['review', config, work + '/lock.json', receipt, 'second', 'first']
	check(capture(fleet, read, env)!.status == 0, 'could not review both rollout targets')!
	approved := sha256.hexhash(os.read_file(receipt + '/review.tsv')!)
	args := ['apply-all', config, receipt, approved]
	initial := calls(log)!
	check(capture(fleet, args, env)!.stderr.contains('requires an interactive terminal'),
		'rollout allowed execution without a terminal')!
	check(capture_terminal(fleet, ['apply-all', config, receipt, '0'.repeat(64)], env, work)!.stdout.contains('differs from the approved SHA-256'),
		'rollout accepted an incorrect review digest')!
	check(capture_terminal(fleet, [...args, 'first'], env, work)!.stdout.contains('Usage'),
		'rollout allowed a host override')!
	for changed in [inventory.replace(public_key(`b`), public_key(`c`)),
		inventory.split_into_lines()[0] + '\n'] {
		os.write_file(config, changed)!
		check(capture_terminal(fleet, args, env, work)!.status == 1,
			'rollout accepted a changed or absent later host')!
	}
	check(calls(log)! == initial, 'invalid rollout reached SSH')!
	lines := inventory.split_into_lines()
	os.write_file(config, lines[1] + '\n' + lines[0] + '\n' +
		'unreviewed\t127.0.0.3\t2203\talex\t${public_key(`c`)}\t${lock_location}\n')!
	for index, mode in ['failed-first', 'failed-second', 'success'] {
		env['VINIX_FLEET_FIXTURE_MODE'] = mode
		start := calls(log)!
		result := capture_terminal(fleet, args, env, work)!
		os.write_file(work + '/rollout-${mode}.log', 'exit ${result.status}\n${result.stdout}')!
		report := result.stdout.replace('\r', '').all_after('Fleet apply summary\n').trim_space()
		expected := ['first unconfirmed\nsecond skipped', 'first confirmed\nsecond unconfirmed',
			'first confirmed\nsecond confirmed'][index]
		status := if mode == 'success' { 0 } else { 1 }
		check(result.status == status && report == expected
			&& result.stdout.contains('Applying approved fleet receipt SHA-256 ${approved}'),
			'rollout lost a host outcome: ${result.stdout}')!
		attempted := os.read_lines(log)![start..]
		check(attempted.len == if index == 0 { 1 } else { 2 }, 'rollout retried, skipped or added a target')!
		for i, call in attempted {
			alias := ['first', 'second'][i]
			check(call.contains('HostKeyAlias=vinix-fleet-${alias}'), 'rollout applied outside alias order')!
		}
	}
	os.write_file(config, inventory)!
	env['VINIX_FLEET_FIXTURE_MODE'] = ''
}

fn qualify_review_all(fleet string, work string, inventory string, log string, mut env map[string]string) ! {
	config := work + '/inventory-review-all.tsv'
	deployment := work + '/lock.json'
	receipt := work + '/receipt-review-all'
	lines := inventory.split_into_lines()
	os.write_file(config, lines.reverse().join('\n') + '\n')!
	command := ['review-all', config, deployment, receipt]
	before := calls(log)!
	env['VINIX_FLEET_FIXTURE_MODE'] = 'refuse-review'
	refusal := capture(fleet, command, env)!
	check(refusal.status != 0 && refusal.stderr.contains('second returned status 255')
		&& calls(log)! == before + 2 && !os.exists(receipt),
		'a later host refusal published a full review or skipped the earlier alias')!
	refused_calls := os.read_lines(log)![before..]
	check(refused_calls[0].contains('HostKeyAlias=vinix-fleet-first')
		&& refused_calls[1].contains('HostKeyAlias=vinix-fleet-second'),
		'full inventory review ignored alias order')!
	env['VINIX_FLEET_FIXTURE_MODE'] = ''
	result := capture(fleet, command, env)!
	check(result.status == 0 && calls(log)! == before + 4
		&& os.read_file(receipt + '/review.tsv')! == os.read_file(work + '/receipt/review.tsv')!
		&& os.stat(receipt)!.mode & 0o777 == 0o700,
		'full inventory and explicit ordered review receipts differ: ${result.stderr}')!
	check(capture(fleet, command, env)!.status != 0
		&& capture(fleet, [...command, 'first'], env)!.status != 0 && calls(log)! == before + 4,
		'full inventory review accepted an existing directory or an explicit alias')!
	mut oversized := inventory
	for i in 3 .. 10 {
		oversized += 'host-${i}\t127.0.0.${i}\t2201\talex\t${public_key(u8(i))}\t${lock_location}\n'
	}
	os.write_file(config, oversized)!
	new_receipt := work + '/receipt-review-all-limit'
	over_limit := capture(fleet, ['review-all', config, deployment, new_receipt], env)!
	check(over_limit.status != 0 && over_limit.stderr.contains('at most 8 hosts')
		&& calls(log)! == before + 4 && !os.exists(new_receipt),
		'oversized full review reached SSH or published a partial receipt')!
	selective := capture(fleet, ['review', config, deployment, new_receipt, 'second'], env)!
	check(selective.status == 0 && selective.stdout.starts_with('Captured 1 host reviews.')
		&& calls(log)! == before + 5 && os.read_lines(log)!.last().contains('HostKeyAlias=vinix-fleet-second'),
		'selective review from a larger inventory lost its explicit target: ${selective.stderr}')!
}

struct CheckedRolloutCase {
	exit_status int
	preflight   string
	summary     string
	connections int
}

fn qualify_checked_rollout(fleet string, work string, inventory string, log string, mut env map[string]string) ! {
	config := work + '/inventory.tsv'
	receipt := work + '/rollout'
	approved := sha256.hexhash(os.read_file(receipt + '/review.tsv')!)
	deployment := work + '/lock.json'
	args := ['apply-all', config, receipt, approved, '--preflight', deployment]
	start := calls(log)!
	check(capture(fleet, args, env)!.stderr.contains('requires an interactive terminal'),
		'checked rollout accepted a noninteractive call')!
	check(capture_terminal(fleet, args[..5], env, work)!.stdout.contains('Usage'),
		'checked rollout accepted a missing lock operand')!
	check(capture_terminal(fleet, [...args, 'first'], env, work)!.stdout.contains('Usage'),
		'checked rollout accepted an alias override')!
	wrong_digest := ['apply-all', config, receipt, '0'.repeat(64), '--preflight', deployment]
	check(capture_terminal(fleet, wrong_digest, env, work)!.stdout.contains('approved SHA-256'),
		'checked rollout accepted the wrong receipt approval')!
	os.write_file(deployment, fixture_lock + ' ')!
	check(capture_terminal(fleet, args, env, work)!.stdout.contains('local deployment lock differs'),
		'checked rollout accepted the wrong local lock')!
	os.write_file(deployment, fixture_lock)!
	os.write_file(config, inventory.replace(public_key(`b`), public_key(`c`)))!
	check(capture_terminal(fleet, args, env, work)!.stdout.contains('second differs'),
		'checked rollout accepted a changed later host pin')!
	check(calls(log)! == start, 'a locally invalid checked rollout reached SSH')!
	os.write_file(config, inventory.split_into_lines().reverse().join('\n') + '\n')!

	for mode, expected in {
		'preflight-fingerprint':   CheckedRolloutCase{3, 'second changed', 'first skipped\nsecond skipped', 2}
		'preflight-insufficient':  CheckedRolloutCase{3, 'second match, space insufficient', 'first skipped\nsecond skipped', 2}
		'preflight-incomplete':    CheckedRolloutCase{1, 'second unavailable', 'first skipped\nsecond skipped', 2}
		'preflight-mixed':         CheckedRolloutCase{1, 'first unavailable\nsecond changed', 'first skipped\nsecond skipped', 2}
		'preflight-fit':           CheckedRolloutCase{0, 'second match, space sufficient', 'first confirmed\nsecond confirmed', 4}
		'preflight-failed-first':  CheckedRolloutCase{1, 'second match, space sufficient', 'first unconfirmed\nsecond skipped', 3}
		'preflight-failed-second': CheckedRolloutCase{1, 'second match, space sufficient', 'first confirmed\nsecond unconfirmed', 4}
	} {
		env['VINIX_FLEET_FIXTURE_MODE'] = mode
		previous_calls := calls(log)!
		result := capture_terminal(fleet, args, env, work)!
		output := result.stdout.replace('\r', '')
		report := output.all_after('Fleet apply summary\n').trim_space()
		applied := expected.connections > 2
		check(result.status == expected.exit_status && output.contains(expected.preflight) && report == expected.summary
			&& output.contains('Applying approved fleet receipt') == applied
			&& output.contains('fleet preflight withheld the rollout') == !applied,
			'checked rollout returned the wrong host outcomes for ${mode}: ${output}')!
		attempted := os.read_lines(log)![previous_calls..]
		check(attempted.len == expected.connections, 'checked rollout tried unexpected host actions for ${mode}')!
		for index, call in attempted {
			alias := ['first', 'second'][index % 2]
			operation := if index < 2 { 'deployment-add-review' } else { 'deployment-add-apply' }
			check(call.contains('HostKeyAlias=vinix-fleet-${alias}') && call.contains('"${operation}"'),
				'checked rollout used an unexpected host or phase order for ${mode}')!
		}
		os.write_file(work + '/checked-rollout-${mode}.log', 'exit ${result.status}\n${output}')!
	}
	os.write_file(config, inventory)!
	env['VINIX_FLEET_FIXTURE_MODE'] = ''
}

struct SavedApplyCase {
	mode       string
	checked    bool
	preflight  string
	exit_status ?int
	connections int
	statuses   []string
}

fn qualify_saved_apply(fleet string, work string, log string, mut env map[string]string) ! {
	config := work + '/inventory.tsv'
	receipt := work + '/rollout'
	approved := sha256.hexhash(os.read_file(receipt + '/review.tsv')!)
	args := ['apply-all', config, receipt, approved]
	start := calls(log)!
	existing := work + '/existing-rollout.jsonl'
	link := work + '/symlink-rollout.jsonl'
	nonexistent := work + '/missing-parent/rollout.jsonl'
	os.write_file(existing, 'older rollout\n')!
	os.symlink(existing, link)!
	for path in [existing, link, nonexistent, work] {
		result := capture_terminal(fleet, [...args, '--save-result', path], env, work)!
		check(result.status == 1 && result.stdout.contains('fleet result'), 'unsafe fleet result path was accepted')!
	}
	missing := work + '/rejected-rollout.jsonl'
	flags := ['--save-result', missing]
	check(capture(fleet, [...args, ...flags], env)!.stderr.contains('requires an interactive terminal'),
		'saved result bypassed the terminal requirement')!
	check(capture_terminal(fleet, ['apply-all', config, receipt, '0'.repeat(64), ...flags], env, work)!.stdout.contains('approved SHA-256'),
		'saved result bypassed receipt approval')!
	for invalid in [[...args, '--save-result'], [...args, ...flags, ...flags],
		[...args, ...flags, '--preflight']] {
		check(capture_terminal(fleet, invalid, env, work)!.stdout.contains('Usage'),
			'saved result accepted invalid flags')!
	}
	check(calls(log)! == start && !os.exists(missing) && os.read_file(existing)! == 'older rollout\n'
		&& os.is_link(link), 'a rejected saved rollout reached SSH or changed its destination')!

	for test in [
		SavedApplyCase{'failed-first', false, 'not_requested', 1, 1, ['unconfirmed', 'skipped']},
		SavedApplyCase{'failed-second', false, 'not_requested', 1, 2, ['confirmed', 'unconfirmed']},
		SavedApplyCase{'preflight-fingerprint', true, 'blocked', 3, 2, ['skipped', 'skipped']},
		SavedApplyCase{'preflight-incomplete', true, 'blocked', 1, 2, ['skipped', 'skipped']},
		SavedApplyCase{'preflight-fit', true, 'passed', 0, 4, ['confirmed', 'confirmed']},
		SavedApplyCase{'interrupt-result', false, 'not_requested', none, 2, ['confirmed', 'unconfirmed']},
	] {
		path := work + '/saved-rollout-${test.mode}.jsonl'
		mut command := [...args, '--save-result', path]
		if test.checked { command << ['--preflight', work + '/lock.json'] }
		env['VINIX_FLEET_FIXTURE_MODE'] = test.mode
		env['VINIX_FLEET_RESULT_PATH'] = path
		before := calls(log)!
		output := capture_terminal(fleet, command, env, work)!
		if code := test.exit_status {
			check(output.status == code, 'saved rollout changed the exit code for ${test.mode}: ${output.stdout}')!
		} else {
			check(output.status != 0 && !output.stdout.contains('Fleet apply summary'),
				'interrupted rollout produced a terminal summary')!
		}
		check(calls(log)! == before + test.connections, 'saved rollout made unexpected SSH calls for ${test.mode}')!
		records := read_saved_apply(path)!
		first, final := records.first(), records.last()
		check(records.all(it.review_sha256 == approved) && first.exit_status == none
			&& first.preflight == (if test.checked { 'checking' } else { 'not_requested' })
			&& first.hosts.all(it.status == 'skipped') && final.preflight == test.preflight
			&& final.exit_status == test.exit_status && final.hosts.map(it.status) == test.statuses,
			'saved rollout lost its initial or final outcome for ${test.mode}: ${output.stdout}')!
		check(records[..records.len - 1].all(it.exit_status == none), 'saved rollout finalized an intermediate state')!
		expect_inspected_result(fleet, path, receipt, approved, env)!
		outcome := if code := test.exit_status {
			if code == 0 { 'complete' } else { 'failed' }
		} else {
			'unfinished'
		}
		counts := [test.statuses.filter(it == 'confirmed').len,
			test.statuses.filter(it == 'unconfirmed').len, test.statuses.filter(it == 'skipped').len]!
		report := expect_exported_result(fleet, [path, receipt, approved], outcome, counts, env)!
		os.write_file(work + '/saved-rollout-${test.mode}.counts.json', report)!
		os.write_file(work + '/saved-rollout-${test.mode}.log', 'exit ${output.status}\n${output.stdout}')!
	}
	qualify_apply_result_refusals(fleet, work, receipt, approved, env)!
	qualify_apply_result_comparison(fleet, work, receipt, approved, env)!
	env.delete('VINIX_FLEET_RESULT_PATH')
	env['VINIX_FLEET_FIXTURE_MODE'] = ''
}

fn expect_inspected_result(fleet string, path string, receipt string, approved string,
	env map[string]string) !string {
	latest := os.read_file(path)!.all_before_last('\n').all_after_last('\n') + '\n'
	reply := capture(fleet, ['inspect-result', path, receipt, approved], env)!
	check(reply.status == 0 && reply.stderr == '' && reply.stdout == latest,
		'inspected checkpoint did not match ${path}: ${reply.stderr}')!
	return reply.stdout
}

fn expect_exported_result(fleet string, args []string, outcome string, counts [3]int,
	env map[string]string) !string {
	hosts := counts[0] + counts[1] + counts[2]
	expected := '{"format":1,"outcome":"${outcome}","hosts":${hosts},"confirmed":${counts[0]},' +
		'"unconfirmed":${counts[1]},"skipped":${counts[2]}}\n'
	reply := capture(fleet, ['export-result', ...args], env)!
	check(reply.status == 0 && reply.stderr == '' && reply.stdout == expected,
		'exported rollout counts differed for ${args[0]}: ${reply.stdout}${reply.stderr}')!
	return reply.stdout
}

struct ComparedAttempt {
	outcome     string
	preflight   string
	exit_status ?int
}

struct ComparedRolloutHost {
	host     string
	previous string
	current  string
}

fn expect_compared_result(fleet string, args []string, previous ComparedAttempt,
	current ComparedAttempt, changes []ComparedRolloutHost, env map[string]string) !string {
	expected := '{"format":1,"review_sha256":"${args[3]}","previous":${json2.encode(previous)},' +
		'"current":${json2.encode(current)},"changes":${json2.encode(changes)}}\n'
	reply := capture(fleet, ['compare-results', ...args], env)!
	check(reply.status == 0 && reply.stderr == '' && reply.stdout == expected,
		'compared rollout checkpoints differed: ${reply.stdout}${reply.stderr}')!
	return reply.stdout
}

fn expect_result_change_export(fleet string, args []string, previous string, current string,
	counts [7]int, env map[string]string) !string {
	fields := ['unchanged', 'skipped_to_unconfirmed', 'skipped_to_confirmed', 'unconfirmed_to_skipped',
		'unconfirmed_to_confirmed', 'confirmed_to_skipped', 'confirmed_to_unconfirmed']!
	mut hosts := 0
	mut transitions := ''
	for index, field in fields {
		hosts += counts[index]
		transitions += ',"${field}":${counts[index]}'
	}
	expected := '{"format":1,"previous_outcome":"${previous}","current_outcome":"${current}","hosts":${hosts}${transitions}}\n'
	reply := capture(fleet, ['export-result-changes', ...args], env)!
	check(reply.status == 0 && reply.stderr == '' && reply.stdout == expected,
		'exported rollout transitions differed: ${reply.stdout}${reply.stderr}')!
	return reply.stdout
}

fn expect_compare_result_refusal(fleet string, args []string, reason string, env map[string]string) ! {
	for command in ['compare-results', 'export-result-changes'] {
		reply := capture(fleet, [command, ...args], env)!
		check(reply.status == 1 && reply.stdout == '' && reply.stderr.contains(reason),
			'${command} did not refuse ${reason} before printing a report: ${reply.stdout}${reply.stderr}')!
	}
}

fn qualify_apply_result_comparison(fleet string, work string, receipt string, approved string,
	env map[string]string) ! {
	log := work + '/calls.log'
	before := calls(log)!
	mut offline := env.clone()
	offline['PATH'] = work + '/no-result-ssh'
	os.mkdir(offline['PATH'], mode: 0o700)!
	help := capture(fleet, ['--help'], offline)!
	for command in ['compare-results', 'export-result-changes'] {
		check(help.stdout.contains('${command} PREVIOUS_RESULT_FILE CURRENT_RESULT_FILE REVIEW_DIR REVIEW_SHA256'),
			'${command} is absent from help')!
	}
	failed := work + '/saved-rollout-failed-first.jsonl'
	interrupted := work + '/saved-rollout-interrupt-result.jsonl'
	failed_second := work + '/saved-rollout-failed-second.jsonl'
	complete := work + '/saved-rollout-preflight-fit.jsonl'
	failed_state := ComparedAttempt{'failed', 'not_requested', 1}
	complete_state := ComparedAttempt{'complete', 'passed', 0}
	result := expect_compared_result(fleet, [failed, complete, receipt, approved], failed_state,
		complete_state, [ComparedRolloutHost{'first', 'unconfirmed', 'confirmed'},
		ComparedRolloutHost{'second', 'skipped', 'confirmed'}], offline)!
	os.write_file(work + '/compared-result-failed-to-complete.json', result)!
	exported := expect_result_change_export(fleet, [failed, complete, receipt, approved], 'failed',
		'complete', [0, 0, 1, 0, 1, 0, 0]!, offline)!
	os.write_file(work + '/exported-result-failed-to-complete.json', exported)!
	reverse := expect_result_change_export(fleet, [complete, failed, receipt, approved], 'complete',
		'failed', [0, 0, 0, 0, 0, 1, 1]!, offline)!
	os.write_file(work + '/exported-result-complete-to-failed.json', reverse)!
	result_interrupted := expect_compared_result(fleet, [failed_second, interrupted, receipt, approved],
		failed_state, ComparedAttempt{'unfinished', 'not_requested', none}, [], offline)!
	os.write_file(work + '/compared-result-failed-to-unfinished.json', result_interrupted)!
	exported_interrupted := expect_result_change_export(fleet, [failed_second, interrupted, receipt, approved],
		'failed', 'unfinished', [2, 0, 0, 0, 0, 0, 0]!, offline)!
	os.write_file(work + '/exported-result-failed-to-unfinished.json', exported_interrupted)!
	blocked := work + '/saved-rollout-preflight-incomplete.jsonl'
	other_blocked := work + '/saved-rollout-preflight-fingerprint.jsonl'
	result_blocked := expect_compared_result(fleet, [blocked, other_blocked, receipt, approved],
		ComparedAttempt{'failed', 'blocked', 1}, ComparedAttempt{'failed', 'blocked', 3}, [], offline)!
	os.write_file(work + '/compared-result-blocked.json', result_blocked)!
	expect_result_change_export(fleet, [blocked, other_blocked, receipt, approved], 'failed', 'failed',
		[2, 0, 0, 0, 0, 0, 0]!, offline)!
	expect_result_change_export(fleet, [blocked, failed, receipt, approved], 'failed', 'failed',
		[1, 1, 0, 0, 0, 0, 0]!, offline)!
	expect_result_change_export(fleet, [failed, blocked, receipt, approved], 'failed', 'failed',
		[1, 0, 0, 1, 0, 0, 0]!, offline)!
	expect_compared_result(fleet, [complete, complete, receipt, approved], complete_state,
		complete_state, [], offline)!
	expect_result_change_export(fleet, [complete, complete, receipt, approved], 'complete', 'complete',
		[2, 0, 0, 0, 0, 0, 0]!, offline)!
	text := os.read_file(complete)!
	fixture := work + '/comparison-checkpoint.jsonl'
	os.write_file(fixture, text + '{"format":')!
	os.chmod(fixture, 0o600)!
	check(expect_compared_result(fleet, [failed, fixture, receipt, approved], failed_state,
		complete_state, [ComparedRolloutHost{'first', 'unconfirmed', 'confirmed'},
		ComparedRolloutHost{'second', 'skipped', 'confirmed'}], offline)! == result,
		'a torn final write changed the comparison')!
	check(expect_result_change_export(fleet, [failed, fixture, receipt, approved], 'failed', 'complete',
		[0, 0, 1, 0, 1, 0, 0]!, offline)! == exported,
		'a torn final write changed the count export')!
	os.write_file(fixture, text + '{"format":\n')!
	expect_compare_result_refusal(fleet, [fixture, complete, receipt, approved], 'previous result', offline)!
	expect_compare_result_refusal(fleet, [failed, fixture, receipt, approved], 'current result', offline)!
	os.write_file(fixture, text.replace('"second"', '"foreign"'))!
	expect_compare_result_refusal(fleet, [failed, fixture, receipt, approved], 'approved review or format', offline)!
	os.write_file(fixture, text)!
	os.chmod(fixture, 0o644)!
	expect_compare_result_refusal(fleet, [failed, fixture, receipt, approved], 'private, bounded fleet result', offline)!
	expect_compare_result_refusal(fleet, [failed, complete, receipt, '0'.repeat(64)], 'approved SHA-256', offline)!
	expect_compare_result_refusal(fleet, [failed, complete, receipt], 'Usage', offline)!
	check(calls(log)! == before && os.read_file(complete)! == text,
		'offline rollout comparison reached SSH or changed an input')!
	println('FLEET RESULT COMPARISON PASS native outcomes, ordering, torn record and offline refusals')
	println('FLEET RESULT CHANGES PASS native direction, exact count-only output and offline refusals')
}

fn expect_result_refusal(fleet string, args []string, env map[string]string) ! {
	for command in ['inspect-result', 'export-result'] {
		reply := capture(fleet, [command, ...args], env)!
		check(reply.status == 1 && reply.stdout == '' && reply.stderr != '',
			'${command} accepted invalid rollout input or printed a report for ${args[0]}')!
	}
}

fn qualify_apply_result_refusals(fleet string, work string, receipt string, approved string,
	env map[string]string) ! {
	log := work + '/calls.log'
	before := calls(log)!
	success := work + '/saved-rollout-preflight-fit.jsonl'
	text := os.read_file(success)!
	lines := text.trim_right('\n').split('\n')
	initial, applying := lines[0], lines[1]
	path := work + '/inspect-rollout.jsonl'
	os.write_file(path, initial + '\n' + applying + '\n{"format":')!
	os.chmod(path, 0o600)!
	check(expect_inspected_result(fleet, path, receipt, approved, env)! == applying + '\n',
		'inspection did not ignore the torn final line')!
	expect_exported_result(fleet, [path, receipt, approved], 'unfinished', [0, 1, 1]!, env)!
	os.write_file(path, initial + '\n')!
	expect_exported_result(fleet, [path, receipt, approved], 'unfinished', [0, 0, 2]!, env)!
	expect_result_refusal(fleet, [path, receipt], env)!
	expect_result_refusal(fleet, [path, receipt, approved, '--format'], env)!
	for invalid in [
		'{"format":',
		initial.replace('"format":1,', '') + '\n',
		initial.replace('"format":1', '"format":2') + '\n',
		initial.replace('"format":1', '"format":1,"format":1') + '\n',
		initial.replace('"format":1', '"format":1,"extra":true') + '\n',
		initial.replace(approved, '0'.repeat(64)) + '\n',
		initial.replace('"first"', '"other"') + '\n',
		initial.replace('"first"', '"temporary"').replace('"second"', '"first"').replace('"temporary"', '"second"') + '\n',
		initial.replace('"checking"', '"passed"') + '\n',
		initial + '\n' + applying.replace('"unconfirmed"', '"confirmed"') + '\n',
		initial + '\n' + applying.replace('"passed"', '"not_requested"') + '\n',
		initial + '\n' + applying.replace('"passed"', '"passed","exit_status":0') + '\n',
		initial + '\n' + applying + '\n' + initial + '\n',
		initial + '\n' + lines.last() + '\n',
		initial + '\n' + lines[2..].join('\n') + '\n',
		text + initial + '\n',
		text + '{"format":\n',
		text + '\n',
		text + 'a'.repeat(32 * 1024),
	] {
		os.write_file(path, invalid)!
		expect_result_refusal(fleet, [path, receipt, approved], env)!
	}
	os.write_file(path, text)!
	os.chmod(path, 0o640)!
	link := work + '/inspect-rollout-link'
	fifo := work + '/inspect-rollout-fifo'
	os.symlink(success, link)!
	check(C.mkfifo(fifo.str, 0o600) == 0, 'could not create rollout FIFO fixture')!
	defer { os.rm(fifo) or {} }
	for invalid in [path, link, fifo, work, work + '/missing-rollout'] {
		expect_result_refusal(fleet, [invalid, receipt, approved], env)!
	}
	for invalid in ['bad-digest', '0'.repeat(64)] {
		expect_result_refusal(fleet, [success, receipt, invalid], env)!
	}
	// A one-host run emits its sole confirmation together with the terminal exit.
	single_receipt := work + '/inspect-single-review'
	os.mkdir(single_receipt, mode: 0o700)!
	rows := os.read_file(receipt + '/review.tsv')!.split('\n')
	first_host := rows[2..].filter(it.starts_with('first\t'))
	check(first_host.len == 1, 'fixture receipt has no first alias')!
	one := [...rows[..2], first_host[0]].join('\n') + '\n'
	os.write_file(single_receipt + '/review.tsv', one)!
	single_pin := sha256.hexhash(one)
	single := work + '/inspect-single.jsonl'
	body := [initial, applying, lines.last()].join('\n').replace(approved, single_pin)
		.replace(',{"host":"second","status":"skipped"}', '')
		.replace(',{"host":"second","status":"confirmed"}', '') + '\n'
	os.write_file(single, body)!
	os.chmod(single, 0o600)!
	expect_inspected_result(fleet, single, single_receipt, single_pin, env)!
	expect_exported_result(fleet, [single, single_receipt, single_pin], 'complete', [1, 0, 0]!, env)!
	os.write_file(single, body.replace('"exit_status":0,', ''))!
	expect_result_refusal(fleet, [single, single_receipt, single_pin], env)!
	check(calls(log)! == before, 'offline rollout reports reached SSH')!
}

fn qualify_audit_result(fleet string, work string, log string, env map[string]string,
	operation string) ! {
	config := work + '/inventory.tsv'
	receipt := work + '/rollout'
	approved := sha256.hexhash(os.read_file(receipt + '/review.tsv')!)
	lock_file := work + '/lock.json'
	digest := sha256.hexhash(fixture_lock)
	before := calls(log)!
	help := capture(fleet, ['--help'], env)!
	check(help.stdout.contains('vinix-fleet ${operation} INVENTORY RESULT_FILE REVIEW_DIR REVIEW_SHA256 LOCK'),
		'checkpoint audit was missing from help')!
	mut offline := env.clone()
	offline['PATH'] = work + '/${operation}-no-ssh'
	os.mkdir(offline['PATH'], mode: 0o700)!
	for mode in ['preflight-fit', 'preflight-fingerprint', 'preflight-incomplete'] {
		result := capture(fleet, [operation, config, work + '/saved-rollout-${mode}.jsonl',
			receipt, approved, lock_file], offline)!
		check(result.status == 0 && result.stdout == '{"format":1,"status":"no_unconfirmed"}\n'
			&& result.stderr == '', 'no-op checkpoint audit required SSH or returned a host: ${result.stderr}')!
	}
	check(calls(log)! == before, 'no-op checkpoint audit reached SSH')!
	for mode, host in {'failed-first': 'first', 'failed-second': 'second', 'interrupt-result': 'second'} {
		path := work + '/saved-rollout-${mode}.jsonl'
		original := os.read_file(path)!
		result := capture(fleet, [operation, config, path, receipt, approved, lock_file], env)!
		drift := host == 'second'
		report := audit_reply(digest, drift, '')
		state := if drift { 'drift' } else { 'match' }
		expected := if operation == 'export-result-audit' {
			matching := if drift { 1 } else { 2 }
			missing := if drift { 1 } else { 0 }
			'{"format":1,"status":"${state}","matching_rows":${matching},"missing_rows":${missing},"changed_rows":0}\n'
		} else {
			'{"format":1,"status":"${state}","host":"${host}","audit":${json2.encode(report)}}\n'
		}
		check(result.status == (if drift { 3 } else { 0 }) && result.stderr == ''
			&& result.stdout == expected && os.read_file(path)! == original,
			'checkpoint audit produced the wrong evidence or changed the checkpoint: ${result.stdout}${result.stderr}')!
		call := json2.decode[[]string](os.read_lines(log)!.last())!
		check('HostKeyAlias=vinix-fleet-${host}' in call && call[call.len - 4..] ==
			['--json', 'deployment-add-audit', lock_location, digest],
			'checkpoint audit selected the wrong host or invoked a different package operation')!
		os.write_file(work + '/${operation}-${mode}.json', result.stdout)!
	}
	check(calls(log)! == before + 3, 'checkpoint recovery audited more than the unconfirmed aliases')!
	path := work + '/saved-rollout-failed-second.jsonl'
	changed := work + '/${operation}-changed-inventory.tsv'
	os.write_file(changed, os.read_file(config)!.replace(public_key(`b`), public_key(`c`)))!
	invalid := work + '/${operation}-invalid.jsonl'
	os.write_file(invalid, os.read_file(path)! + '{}\n')!
	os.chmod(invalid, 0o600)!
	public := work + '/${operation}-public.jsonl'
	os.write_file(public, os.read_file(path)!)!
	os.chmod(public, 0o640)!
	invalid_lock := work + '/${operation}-changed-lock.json'
	os.write_file(invalid_lock, fixture_lock + ' ')!
	for args in [
		[changed, path, receipt, approved, lock_file],
		[config, path, receipt, approved, invalid_lock],
		[config, path, receipt, '0'.repeat(64), lock_file],
		[config, invalid, receipt, approved, lock_file],
		[config, public, receipt, approved, lock_file],
	] {
		result := capture(fleet, [operation, ...args], env)!
		check(result.status == 1 && result.stdout == '' && result.stderr != '',
			'invalid checkpoint audit returned evidence or succeeded')!
	}
	check(calls(log)! == before + 3, 'invalid checkpoint audit reached SSH')!
	for mode in ['failed-save', 'wrong-audit', 'missing-dependency', 'wrong-dependency', 'unexpected-audit'] {
		mut bad := env.clone()
		bad['VINIX_FLEET_FIXTURE_MODE'] = mode
		result := capture(fleet, [operation, config, path, receipt, approved, lock_file], bad)!
		check(result.status == 1 && result.stdout == '' && result.stderr != '',
			'unavailable or incomplete audit returned recovery evidence for ${mode}')!
	}
	check(calls(log)! == before + 8, 'an incomplete checkpoint audit retried or changed the SSH target')!
	if operation == 'export-result-audit' {
		mut with_changes := env.clone()
		with_changes['VINIX_FLEET_FIXTURE_MODE'] = 'changed-audit'
		result := capture(fleet, [operation, config, path, receipt, approved, lock_file], with_changes)!
		check(result.status == 3 && result.stderr == '' && result.stdout ==
			'{"format":1,"status":"drift","matching_rows":1,"missing_rows":0,"changed_rows":1}\n',
			'changed package export carried unexpected data or wrong counts: ${result.stdout}${result.stderr}')!
		check(calls(log)! == before + 9, 'changed row export audited more than the unconfirmed host')!
		os.write_file(work + '/${operation}-changed.json', result.stdout)!
	}
	println('FLEET RESULT AUDIT PASS ${operation} pinned unconfirmed host only, complete lock coverage, no-op and refusal controls')
}

fn qualify_review_remaining(fleet string, work string, log string, env map[string]string) ! {
	config := work + '/inventory.tsv'
	receipt := work + '/rollout'
	review_text := os.read_file(receipt + '/review.tsv')!
	approved := sha256.hexhash(review_text)
	lock_file := work + '/lock.json'
	lock_pin := sha256.hexhash(fixture_lock)
	root := work + '/remaining-review'
	os.mkdir(root, mode: 0o700)!
	no_ssh := root + '/no-ssh'
	os.mkdir(no_ssh, mode: 0o700)!
	mut offline := env.clone()
	offline['PATH'] = no_ssh
	completed := work + '/saved-rollout-preflight-fit.jsonl'
	unused := root + '/unused'
	start := calls(log)!
	result := capture(fleet, ['review-remaining', config, completed, receipt, approved, lock_file,
		unused], offline)!
	check(result.status == 0 && result.stderr == '' && result.stdout == 'No hosts remain in the saved rollout.\n'
		&& calls(log)! == start && !os.exists(unused), 'completed rollout required SSH or saved a receipt')!
	check(capture(fleet, ['--help'], offline)!.stdout.contains('review-remaining INVENTORY RESULT_FILE REVIEW_DIR REVIEW_SHA256 LOCK NEW_RECEIPT_DIR'),
		'remaining review is absent from help')!

	remaining_inventory := root + '/remaining-inventory.tsv'
	inventory := os.read_file(config)!
	os.write_file(remaining_inventory, inventory.split_into_lines().filter(it.starts_with('second\t')).join('\n') + '\n')!
	interrupted := root + '/interrupted.jsonl'
	os.write_file(interrupted, os.read_file(work + '/saved-rollout-interrupt-result.jsonl')! + '{"format":')!
	os.chmod(interrupted, 0o600)!
	for index, checkpoint in [work + '/saved-rollout-failed-first.jsonl',
		work + '/saved-rollout-failed-second.jsonl', interrupted, work + '/saved-rollout-preflight-incomplete.jsonl'] {
		output := root + '/receipt-${index}'
		before := calls(log)!
		original := os.read_file(checkpoint)!
		all_remaining := index in [0, 3]
		expected := if all_remaining { ['first', 'second'] } else { ['second'] }
		result_of_review := capture(fleet, ['review-remaining', if all_remaining { config } else { remaining_inventory },
			checkpoint, receipt, approved, lock_file, output], env)!
		saved := os.read_file(output + '/review.tsv')!
		inspected := capture(fleet, ['inspect', output], offline)!
		check(result_of_review.status == 0 && result_of_review.stderr == ''
			&& result_of_review.stdout == 'Captured ${expected.len} host reviews. Receipt SHA-256 ${sha256.hexhash(saved)}\n'
			&& inspected.status == 0 && inspected.stdout.contains('Deployment lock SHA-256 ${lock_pin}')
			&& saved.split_into_lines()[2..].map(it.all_before('\t')) == expected
			&& os.lstat(output)!.mode & 0o777 == 0o700 && os.read_file(checkpoint)! == original,
			'remaining review selected the wrong hosts or changed the checkpoint')!
		rows := os.read_lines(log)![before..]
		check(rows.len == expected.len, 'remaining review made unexpected SSH calls')!
		for position, row in rows {
			call := json2.decode[[]string](row)!
			check('HostKeyAlias=vinix-fleet-${expected[position]}' in call && call[call.len - 4..] ==
				['--json', 'deployment-add-review', lock_location, lock_pin],
				'remaining review did not use a pinned read-only command in alias order')!
		}
	}
	check(os.read_file(receipt + '/review.tsv')! == review_text && os.read_file(lock_file)! == fixture_lock,
		'remaining review changed the original approval or lock')!

	checkpoint := work + '/saved-rollout-failed-second.jsonl'
	invalid := root + '/invalid.jsonl'
	os.write_file(invalid, os.read_file(checkpoint)! + '{}\n')!
	os.chmod(invalid, 0o600)!
	changed := root + '/changed-inventory.tsv'
	os.write_file(changed, inventory.replace(public_key(`b`), public_key(`c`)))!
	wrong_lock := root + '/changed-lock.json'
	os.write_file(wrong_lock, fixture_lock + ' ')!
	before_refusals := calls(log)!
	for arguments in [
		[changed, checkpoint, receipt, approved, lock_file, unused],
		[config, checkpoint, receipt, approved, wrong_lock, unused],
		[config, checkpoint, receipt, '0'.repeat(64), lock_file, unused],
		[config, invalid, receipt, approved, lock_file, unused],
		[config, checkpoint, receipt, approved, lock_file, no_ssh],
	] {
		refused := capture(fleet, ['review-remaining', ...arguments], env)!
		check(refused.status == 1 && refused.stdout == '' && refused.stderr != '',
			'remaining review accepted invalid local inputs')!
	}
	check(calls(log)! == before_refusals && !os.exists(unused), 'a local refusal reached SSH or published a review')!
	for mode in ['refuse-review', 'preflight-incomplete'] {
		mut bad := env.clone()
		bad['VINIX_FLEET_FIXTURE_MODE'] = mode
		failed := capture(fleet, ['review-remaining', config, work + '/saved-rollout-failed-first.jsonl',
			receipt, approved, lock_file, unused], bad)!
		check(failed.status == 1 && failed.stdout == '' && failed.stderr.contains('second')
			&& !os.exists(unused), 'a failed or incomplete host published a partial review')!
	}
	check(calls(log)! == before_refusals + 4, 'remaining review retried a failed host')!
	println('FLEET REMAINING REVIEW PASS checkpoint selection, pin and lock refusals, and atomic publication')
}

fn expect_recovery_verification(fleet string, args []string, expected []SavedApplyHost,
	env map[string]string) !string {
	reply := capture(fleet, ['verify-recovery-review', ...args], env)!
	text := '{"format":1,"original_review_sha256":"${args[2]}","recovery_review_sha256":"${args[4]}",' +
		'"hosts":${json2.encode(expected)}}\n'
	check(reply.status == 0 && reply.stderr == '' && reply.stdout == text,
		'wrong recovery review verification: ${reply.stdout}${reply.stderr}')!
	return reply.stdout
}

fn expect_recovery_refusal(fleet string, args []string, reason string, env map[string]string) ! {
	reply := capture(fleet, ['verify-recovery-review', ...args], env)!
	check(reply.status == 1 && reply.stdout == '' && reply.stderr.contains(reason),
		'recovery verification did not refuse ${reason}: ${reply.stdout}${reply.stderr}')!
	export := capture(fleet, ['export-recovery-review', ...args], env)!
	check(export.status == 1 && export.stdout == ''
		&& export.stderr == 'vinix-fleet: recovery review verification failed\n',
		'recovery count export did not privately refuse ${reason}')!
}

fn expect_recovery_export(fleet string, args []string, expected string, env map[string]string) !string {
	reply := capture(fleet, ['export-recovery-review', ...args], env)!
	check(reply.status == 0 && reply.stderr == '' && reply.stdout == expected + '\n',
		'wrong recovery count export: ${reply.stdout}${reply.stderr}')!
	return reply.stdout
}

fn qualify_recovery_verification(fleet string, work string, log string, env map[string]string) ! {
	root := work + '/remaining-review'
	mut offline := env.clone()
	offline['PATH'] = root + '/no-ssh'
	before := calls(log)!
	help := capture(fleet, ['--help'], offline)!.stdout
	check(help.contains('verify-recovery-review RESULT_FILE REVIEW_DIR REVIEW_SHA256 RECOVERY_DIR RECOVERY_SHA256 LOCK'),
		'recovery review verification is absent from help')!
	export_usage := 'export-recovery-review RESULT_FILE REVIEW_DIR REVIEW_SHA256 RECOVERY_DIR RECOVERY_SHA256 LOCK'
	check(help.contains(export_usage), 'recovery count export is absent from help')!
	original, lock_file := work + '/rollout', work + '/lock.json'
	original_text := os.read_file(original + '/review.tsv')!
	approved := sha256.hexhash(original_text)
	recovery := root + '/receipt-1'
	recovery_text := os.read_file(recovery + '/review.tsv')!
	recovery_pin := sha256.hexhash(recovery_text)
	checkpoint := work + '/saved-rollout-failed-second.jsonl'
	history := os.read_file(checkpoint)!
	second := [SavedApplyHost{'second', 'unconfirmed'}]
	args := [checkpoint, original, approved, recovery, recovery_pin, lock_file]
	report := expect_recovery_verification(fleet, args, second, offline)!
	os.write_file(root + '/verified-recovery.json', report)!
	partial_counts := '{"format":1,"rollout_outcome":"failed","confirmed":1,"remaining":1,"unconfirmed":1,"skipped":0,"packages_per_host":2}'
	exported := expect_recovery_export(fleet, args, partial_counts, offline)!
	os.write_file(root + '/exported-recovery.json', exported)!
	check(expect_recovery_verification(fleet, [root + '/interrupted.jsonl', ...args[1..]], second,
		offline)! == report, 'incomplete trailing record changed the verified recovery scope')!
	expect_recovery_export(fleet, [root + '/interrupted.jsonl', ...args[1..]],
		partial_counts.replace('failed', 'unfinished'), offline)!
	for wrong_arity in [args[..5], [...args, 'private-extra-operand']] {
		invalid := capture(fleet, ['export-recovery-review', ...wrong_arity], offline)!
		check(invalid.status == 1 && invalid.stdout == '' && invalid.stderr.contains(export_usage)
			&& !invalid.stderr.contains('private-extra-operand'), 'recovery export accepted invalid operands')!
	}

	changed := root + '/modified-recovery'
	os.mkdir(changed, mode: 0o700)!
	changed_file := changed + '/review.tsv'
	lines := original_text.split_into_lines()
	mut host_rows := lines[2..].clone()
	host_rows.sort()
	new := comparison_proposal('second', true)
	new_row := receipt_review_row(host_rows[1], new)
	prefix := lines[..2].join('\n') + '\n'
	reordered := prefix + new_row + '\n' + host_rows[0] + '\n'
	os.write_file(changed_file, reordered)!
	all_remaining := work + '/saved-rollout-failed-first.jsonl'
	expect_recovery_verification(fleet, [all_remaining, original, approved, changed,
		sha256.hexhash(reordered), lock_file], [SavedApplyHost{'first', 'unconfirmed'}, SavedApplyHost{'second', 'skipped'}], offline)!
	expect_recovery_export(fleet, [all_remaining, original, approved, changed,
		sha256.hexhash(reordered), lock_file],
		'{"format":1,"rollout_outcome":"failed","confirmed":0,"remaining":2,"unconfirmed":1,"skipped":1,"packages_per_host":2}', offline)!
	checking := root + '/receipt-3'
	checking_pin := sha256.hexhash(os.read_file(checking + '/review.tsv')!)
	expect_recovery_export(fleet, [work + '/saved-rollout-preflight-incomplete.jsonl', original,
		approved, checking, checking_pin, lock_file],
		'{"format":1,"rollout_outcome":"failed","confirmed":0,"remaining":2,"unconfirmed":0,"skipped":2,"packages_per_host":2}', offline)!
	new_text := prefix + new_row + '\n'
	os.write_file(changed_file, new_text)!
	expect_recovery_verification(fleet, [checkpoint, original, approved, changed,
		sha256.hexhash(new_text), lock_file], second, offline)!
	expect_recovery_export(fleet, [checkpoint, original, approved, changed,
		sha256.hexhash(new_text), lock_file], partial_counts, offline)!

	expect_recovery_refusal(fleet, [...args[..4], '0'.repeat(64), lock_file], 'approved SHA-256', offline)!
	expect_recovery_refusal(fleet, [...args[..2], '0'.repeat(64), ...args[3..]], 'approved SHA-256', offline)!
	expect_recovery_refusal(fleet, [...args[..5], root + '/changed-lock.json'], 'lock differs', offline)!
	expect_recovery_refusal(fleet, [...args[..3], original, approved, lock_file], 'exactly the unfinished hosts', offline)!
	expect_recovery_refusal(fleet, [all_remaining, ...args[1..]], 'exactly the unfinished hosts', offline)!
	expect_recovery_refusal(fleet, [root + '/invalid.jsonl', ...args[1..]], 'invalid fleet result checkpoint', offline)!
	expect_recovery_refusal(fleet, [work + '/saved-rollout-preflight-fit.jsonl', ...args[1..]], 'no hosts remain', offline)!
	missing := receipt_review_row(host_rows[1], pkgprotocol.Review{...new, rows: new.rows.filter(it.id != 'runtime')})
	for candidate, reason in {
		(prefix + host_rows[0] + '\n'):                       'exactly the unfinished hosts'
		(new_text.replace(public_key(`b`), public_key(`c`))): 'pinned original host'
		(new_text.replace(lock_location, '/tmp/other-lock')): 'pinned original host'
		(new_text.replace(sha256.hexhash(fixture_lock), 'e'.repeat(64))): 'architecture, deployment lock or requested roots'
		(prefix + missing + '\n'):                        'complete locked package set'
	} {
		os.write_file(changed_file, candidate)!
		expect_recovery_refusal(fleet, [checkpoint, original, approved, changed,
			sha256.hexhash(candidate), lock_file], reason, offline)!
	}
	public := root + '/public-result.jsonl'
	os.write_file(public, history)!
	os.chmod(public, 0o644)!
	expect_recovery_refusal(fleet, [public, ...args[1..]], 'private, bounded fleet result', offline)!
	check(calls(log)! == before && os.read_file(checkpoint)! == history
		&& os.read_file(original + '/review.tsv')! == original_text
		&& os.read_file(recovery + '/review.tsv')! == recovery_text
		&& os.read_file(lock_file)! == fixture_lock, 'offline recovery verification reached SSH or changed its inputs')!
	println('FLEET RECOVERY REVIEW PASS exact unfinished scope, unchanged inputs, and offline refusal controls')
	println('FLEET RECOVERY REVIEW EXPORT PASS exact counts and generic refusals')
}

fn qualify(fleet string, work string) ! {
	os.mkdir(work, mode: 0o700)!
	bin := work + '/bin'
	os.mkdir(bin, mode: 0o700)!
	os.cp(os.executable(), bin + '/ssh')!
	os.chmod(bin + '/ssh', 0o700)!
	config := work + '/inventory.tsv'
	deployment := work + '/lock.json'
	receipt := work + '/receipt'
	log := work + '/calls.log'
	inventory := 'first\t127.0.0.1\t2201\talex\t${public_key(`a`)}\t${lock_location}\n' +
		'second\t127.0.0.2\t2202\talex\t${public_key(`b`)}\t${lock_location}\n'
	os.write_file(config, inventory)!
	os.write_file(deployment, fixture_lock)!
	mut env := os.environ()
	// Exercise quoting of a spaces-containing temporary directory with the real
	// client offline. Fleet commands thereafter can only resolve the fake ssh.
	ssh := os.find_abs_path_of_executable('ssh')!
	env['PATH'] = bin
	env['VINIX_FLEET_FIXTURE_LOG'] = log
	env['VINIX_FLEET_FIXTURE_MODE'] = ''
	env['TMPDIR'] = work + '/temporary space'
	os.mkdir(env['TMPDIR'], mode: 0o700)!
	read := ['review', config, deployment, receipt, 'first', 'second']
	for invalid in [
		inventory.replace('/home/alex/approved.json', '/tmp/evil;command'),
		inventory.replace(public_key(`b`), public_key(`a`)),
		inventory.replace('2201', '02201'),
	] {
		os.write_file(config, invalid)!
		check(capture(fleet, read, env)!.status != 0 && calls(log)! == 0, 'invalid inventory reached SSH')!
	}
	os.write_file(config, inventory)!
	check(capture(fleet, [...read, 'first'], env)!.status != 0 && calls(log)! == 0, 'duplicate target reached SSH')!
	env['VINIX_FLEET_FIXTURE_MODE'] = 'refuse-review'
	check(capture(fleet, read, env)!.status != 0 && !os.exists(receipt) && calls(log)! == 2, 'partial fleet review published')!
	env['VINIX_FLEET_FIXTURE_MODE'] = 'wrong-review'
	check(capture(fleet, read, env)!.status != 0 && !os.exists(receipt) && calls(log)! == 3, 'wrong review mode published')!
	env['VINIX_FLEET_FIXTURE_MODE'] = ''
	result := capture(fleet, read, env)!
	check(result.status == 0 && calls(log)! == 5, 'complete review failed: ${result.stderr}')!
	receipt_path := receipt + '/review.tsv'
	approved := os.read_file(receipt_path)!
	digest := sha256.hexhash(approved)
	inspect := capture(fleet, ['inspect', receipt], env)!
	check(inspect.status == 0 && inspect.stdout.contains('Receipt SHA-256 ${digest}')
		&& inspect.stdout.contains('Editor workbench') && inspect.stdout.contains('b'.repeat(64))
		&& calls(log)! == 5 && os.stat(receipt)!.mode & 0o777 == 0o700,
		'incomplete inspection or nonprivate receipt')!
	// OpenSSH's configuration printer does not connect to the fixture address.
	exact := json2.decode[[]string](os.read_lines(log)![3])!
	configuration := sourcecommand.capture([ssh, '-G', ...exact[..exact.index('--')], '127.0.0.1'],
		os.environ(), 10, 64 * 1024, unsafe { nil })!
	check(configuration.status == 0 && configuration.stdout.contains('hostkeyalias vinix-fleet-first')
		&& configuration.stdout.contains('temporary space') && configuration.stdout.contains('stricthostkeychecking true'),
		'OpenSSH refused the generated pin configuration: ${configuration.stderr}')!
	apply := ['apply', config, receipt, digest, 'first']
	check(capture(fleet, apply, env)!.status != 0 && calls(log)! == 5, 'apply without terminal reached SSH')!
	check(capture_terminal(fleet, ['apply', config, receipt, '1'.repeat(64), 'first'], env, work)!.status != 0
		&& calls(log)! == 5, 'apply with changed receipt approval reached SSH')!
	os.write_file(receipt_path, approved.replace(sha256.hexhash(fixture_lock), 'e'.repeat(64)))!
	check(capture_terminal(fleet, apply, env, work)!.status != 0 && calls(log)! == 5,
		'a modified receipt reached SSH under its previous approval')!
	os.write_file(receipt_path, approved)!
	check(capture_terminal(fleet, ['apply', config, receipt, digest, 'unreviewed'], env, work)!.status != 0
		&& calls(log)! == 5, 'an unreviewed target reached SSH')!
	os.write_file(config, inventory.replace(public_key(`a`), public_key(`c`)))!
	check(capture_terminal(fleet, apply, env, work)!.status != 0 && calls(log)! == 5, 'changed inventory reached SSH')!
	os.write_file(config, inventory)!
	ok := capture_terminal(fleet, apply, env, work)!
	check(ok.status == 0 && calls(log)! == 6 && ok.stdout.contains('first apply confirmed'), 'approved apply failed: ${ok.stdout}')!
	env['VINIX_FLEET_FIXTURE_MODE'] = 'failed-apply'
	lost := capture_terminal(fleet, ['apply', config, receipt, digest, 'second'], env, work)!
	check(lost.status != 0 && calls(log)! == 7 && lost.stdout.contains('Audit the host before retrying'),
		'ambiguous apply was retried or reported complete')!
	env['VINIX_FLEET_FIXTURE_MODE'] = ''
	audit := ['audit', config, receipt, digest, 'first', 'second']
	coverage := capture(fleet, audit, env)!
	check(coverage.status == 3 && calls(log)! == 9 && coverage.stdout.contains('first match')
		&& coverage.stdout.contains('second drift'), 'per-host audit did not distinguish drift')!
	env['VINIX_FLEET_FIXTURE_MODE'] = 'failed-audit'
	partial := capture(fleet, audit, env)!
	check(partial.status == 1 && calls(log)! == 11 && partial.stdout.contains('second drift'),
		'an unavailable host prevented the other coverage result')!
	env['VINIX_FLEET_FIXTURE_MODE'] = 'wrong-audit'
	check(capture(fleet, audit, env)!.status == 1 && calls(log)! == 13,
		'audit accepted a different lock digest')!
	qualify_saved_audit(fleet, work, digest, log, mut env)!
	qualify_audit_comparison(fleet, work, digest, log, env)!
	qualify_audit_save_all(fleet, work, inventory, log, mut env)!
	qualify_audit_verification(fleet, work, log, env)!
	qualify_audit_all(fleet, work, inventory, log, mut env)!
	qualify_check_review(fleet, work, inventory, log, mut env)!
	qualify_apply_all(fleet, work, inventory, log, mut env)!
	qualify_checked_rollout(fleet, work, inventory, log, mut env)!
	qualify_saved_apply(fleet, work, log, mut env)!
	for operation in ['audit-result', 'export-result-audit'] {
		qualify_audit_result(fleet, work, log, env, operation)!
	}
	qualify_review_remaining(fleet, work, log, env)!
	qualify_recovery_verification(fleet, work, log, env)!
	qualify_review_comparison(fleet, work, log, env)!
	qualify_review_all(fleet, work, inventory, log, mut env)!
	println('FLEET PASS review, inspect, terminal apply, route pinning, retry audit, saved coverage, full reviewed coverage, JSON audit, pinned offline audit verification, count-only exports and comparisons, ordered rollout, proposal comparison, full inventory review, checked rollout and saved rollout results')
}

fn retained_audit(directory string) ![]string {
	return [directory, sha256.hexhash(os.read_file(directory + '/audit.tsv')!)]
}

fn qualify_retained_audit_changes(fleet string, work string, captures string) ! {
	os.mkdir(work, mode: 0o700)!
	mut offline := os.environ()
	offline['PATH'] = work + '/no-ssh'
	os.mkdir(offline['PATH'], mode: 0o700)!
	for arch in ['aarch64', 'x86_64'] {
		dir := os.join_path(captures, arch)
		previous := retained_audit(dir + '/audit-before')!
		first := retained_audit(dir + '/audit-first')!
		full := retained_audit(dir + '/audit-after')!
		review := dir + '/receipt'
		lock_file := dir + '/lock.json'
		scope := [review, sha256.hexhash(os.read_file(review + '/review.tsv')!), lock_file]
		for label, output in {
			'before-first': expect_audit_change_export(fleet, previous, first, scope, 3, [0, 2, 0]!, offline)!
			'first-after': expect_audit_change_export(fleet, first, full, scope, 0, [0, 2, 0]!, offline)!
			'after-before': expect_audit_change_export(fleet, full, previous, scope, 3, [4, 0, 0]!, offline)!
		} {
			os.write_file(work + '/${arch}-${label}.json', output)!
		}
		partial := retained_audit(dir + '/subset')!
		retry := dir + '/retry-receipt'
		retry_pin := sha256.hexhash(os.read_file(retry + '/review.tsv')!)
		for label, args in {
			'partial-previous': [...partial, ...full, ...scope]
			'partial-current': [...full, ...partial, ...scope]
			'wrong-review': [...previous, ...full, retry, retry_pin, lock_file]
		} {
			result := capture(fleet, ['export-audit-changes', ...args], offline)!
			check(result.status == 1 && result.stdout == '' && result.stderr != '',
				'${arch} ${label} was not rejected before JSON: ${result.stdout}${result.stderr}')!
			os.write_file(work + '/${arch}-${label}.log', 'exit ${result.status}\n${result.stderr}')!
		}
		println('FLEET AUDIT CHANGES PASS ${arch} restored OpenSSH captures with no SSH executable')
	}
}

fn qualify_retained_review_changes(fleet string, work string, captures string) ! {
	os.mkdir(work, mode: 0o700)!
	mut offline := os.environ()
	offline['PATH'] = work + '/no-ssh'
	os.mkdir(offline['PATH'], mode: 0o700)!
	for arch in ['aarch64', 'x86_64'] {
		dir := os.join_path(captures, arch)
		previous, current, lock_file := dir + '/previous', dir + '/current', dir + '/lock.json'
		previous_pin := sha256.hexhash(os.read_file(previous + '/review.tsv')!)
		current_pin := sha256.hexhash(os.read_file(current + '/review.tsv')!)
		args := [previous, previous_pin, current, current_pin, lock_file]
		detail := capture(fleet, ['compare-reviews', ...args], offline)!
		check(detail.status == 3 && detail.stderr == ''
			&& detail.stdout == os.read_file(dir + '/comparison.json')!,
			'${arch} detailed comparison differs from the recorded result')!
		for label, report in {
			'changed': expect_review_change_export(fleet, args, 3,
				'{"format":1,"hosts":2,"added":0,"omitted":0,"changed":2}', offline)!
			'unchanged': expect_review_change_export(fleet, [current, current_pin, current, current_pin,
				lock_file], 0, '{"format":1,"hosts":2,"added":0,"omitted":0,"changed":0}', offline)!
		} {
			os.write_file(work + '/${arch}-${label}.json', report)!
		}
		println('FLEET REVIEW CHANGES PASS ${arch} retained OpenSSH proposals and unchanged detailed report with no SSH executable')
	}
}

struct ResultExpectation {
	outcome string
	counts  [3]int
}

fn qualify_retained_rollout_results(fleet string, work string, captures string) ! {
	os.mkdir(work, mode: 0o700)!
	mut offline := os.environ()
	offline['PATH'] = work + '/no-ssh'
	os.mkdir(offline['PATH'], mode: 0o700)!
	native := captures + '/native'
	receipt := native + '/rollout'
	pin := sha256.hexhash(os.read_file(receipt + '/review.tsv')!)
	for mode, expected in {
		'failed-first':          ResultExpectation{'failed', [0, 1, 1]!}
		'failed-second':         ResultExpectation{'failed', [1, 1, 0]!}
		'interrupt-result':      ResultExpectation{'unfinished', [1, 1, 0]!}
		'preflight-fingerprint': ResultExpectation{'failed', [0, 0, 2]!}
		'preflight-fit':         ResultExpectation{'complete', [2, 0, 0]!}
		'preflight-incomplete':  ResultExpectation{'failed', [0, 0, 2]!}
	} {
		path := native + '/saved-rollout-${mode}.jsonl'
		report := expect_inspected_result(fleet, path, receipt, pin, offline)!
		os.write_file(work + '/native-${mode}.json', report)!
		counts := expect_exported_result(fleet, [path, receipt, pin], expected.outcome, expected.counts,
			offline)!
		os.write_file(work + '/native-${mode}.counts.json', counts)!
	}
	println('FLEET RESULT PASS native six retained PTY inspections and count-only exports without SSH')
	for arch, dirname in {'aarch64': 'arm-qualified', 'x86_64': 'x86-qualified'} {
		dir := captures + '/' + dirname
		for mode, expected in {
			'blocked': ResultExpectation{'failed', [0, 0, 2]!}
			'denied':  ResultExpectation{'failed', [0, 1, 1]!}
			'partial': ResultExpectation{'failed', [1, 1, 0]!}
			'success': ResultExpectation{'complete', [2, 0, 0]!}
		} {
			review := dir + if mode == 'success' { '/retry-receipt' } else { '/receipt' }
			approved := sha256.hexhash(os.read_file(review + '/review.tsv')!)
			path := dir + '/rollout-${mode}.jsonl'
			report := expect_inspected_result(fleet, path, review, approved, offline)!
			os.write_file(work + '/${arch}-${mode}.json', report)!
			counts := expect_exported_result(fleet, [path, review, approved], expected.outcome,
				expected.counts, offline)!
			os.write_file(work + '/${arch}-${mode}.counts.json', counts)!
		}
		println('FLEET RESULT PASS ${arch} four retained packaged OpenSSH inspections and count-only exports without SSH')
		qualify_retained_result_comparisons(fleet, work, dir, arch, offline)!
	}
}

fn qualify_retained_result_comparisons(fleet string, work string, dir string, arch string,
	offline map[string]string) ! {
	receipt := dir + '/receipt'
	approved := sha256.hexhash(os.read_file(receipt + '/review.tsv')!)
	blocked := dir + '/rollout-blocked.jsonl'
	denied := dir + '/rollout-denied.jsonl'
	partial := dir + '/rollout-partial.jsonl'
	complete := dir + '/rollout-success.jsonl'
	retry := dir + '/retry-receipt'
	retry_pin := sha256.hexhash(os.read_file(retry + '/review.tsv')!)
	failed_state := ComparedAttempt{'failed', 'not_requested', 1}
	blocked_report := expect_compared_result(fleet, [blocked, denied, receipt, approved],
		ComparedAttempt{'failed', 'blocked', 1}, failed_state,
		[ComparedRolloutHost{'first', 'skipped', 'unconfirmed'}], offline)!
	os.write_file(work + '/${arch}-compared-blocked-to-denied.json', blocked_report)!
	blocked_counts := expect_result_change_export(fleet, [blocked, denied, receipt, approved], 'failed',
		'failed', [1, 1, 0, 0, 0, 0, 0]!, offline)!
	os.write_file(work + '/${arch}-exported-blocked-to-denied.json', blocked_counts)!
	partial_report := expect_compared_result(fleet, [denied, partial, receipt, approved], failed_state,
		failed_state, [ComparedRolloutHost{'first', 'unconfirmed', 'confirmed'},
		ComparedRolloutHost{'second', 'skipped', 'unconfirmed'}], offline)!
	os.write_file(work + '/${arch}-compared-denied-to-partial.json', partial_report)!
	partial_counts := expect_result_change_export(fleet, [denied, partial, receipt, approved], 'failed',
		'failed', [0, 1, 0, 0, 1, 0, 0]!, offline)!
	os.write_file(work + '/${arch}-exported-denied-to-partial.json', partial_counts)!
	reverse_counts := expect_result_change_export(fleet, [partial, denied, receipt, approved], 'failed',
		'failed', [0, 0, 0, 1, 0, 0, 1]!, offline)!
	os.write_file(work + '/${arch}-exported-partial-to-denied.json', reverse_counts)!
	complete_state := ComparedAttempt{'complete', 'passed', 0}
	complete_report := expect_compared_result(fleet, [complete, complete, retry, retry_pin],
		complete_state, complete_state, [], offline)!
	os.write_file(work + '/${arch}-compared-complete.json', complete_report)!
	complete_counts := expect_result_change_export(fleet, [complete, complete, retry, retry_pin],
		'complete', 'complete', [2, 0, 0, 0, 0, 0, 0]!, offline)!
	os.write_file(work + '/${arch}-exported-complete.json', complete_counts)!
	partial_text := os.read_file(partial)!
	interrupted := work + '/${arch}-interrupted.jsonl'
	os.write_file(interrupted, partial_text.trim_right('\n').all_before_last('\n') + '\n{"format":')!
	os.chmod(interrupted, 0o600)!
	interrupted_report := expect_compared_result(fleet, [partial, interrupted, receipt, approved],
		failed_state, ComparedAttempt{'unfinished', 'not_requested', none}, [], offline)!
	os.write_file(work + '/${arch}-compared-failed-to-unfinished.json', interrupted_report)!
	interrupted_counts := expect_result_change_export(fleet, [partial, interrupted, receipt, approved],
		'failed', 'unfinished', [2, 0, 0, 0, 0, 0, 0]!, offline)!
	os.write_file(work + '/${arch}-exported-failed-to-unfinished.json', interrupted_counts)!
	expect_compare_result_refusal(fleet, [partial, complete, receipt, approved], 'current result', offline)!
	expect_compare_result_refusal(fleet, [partial, complete, retry, retry_pin], 'previous result', offline)!
	expect_compare_result_refusal(fleet, [denied, partial, receipt, retry_pin], 'approved SHA-256', offline)!
	check(os.read_file(partial)! == partial_text && sha256.hexhash(os.read_file(receipt + '/review.tsv')!) == approved,
		'rollout comparison changed retained inputs')!
	println('FLEET RESULT COMPARISON PASS ${arch} retained packaged OpenSSH journals without SSH')
	println('FLEET RESULT CHANGES PASS ${arch} retained packaged OpenSSH journals without SSH')
}

fn qualify_retained_recovery_reviews(fleet string, work string, captures string) ! {
	os.mkdir(work, mode: 0o700)!
	mut offline := os.environ()
	offline['PATH'] = work + '/no-ssh'
	os.mkdir(offline['PATH'], mode: 0o700)!
	for arch, subdirectory in {'aarch64': 'arm', 'x86_64': 'x86'} {
		dir := captures + '/' + subdirectory
		original, recovery, lock_file := dir + '/receipt', dir + '/retry-receipt', dir + '/lock.json'
		approved := sha256.hexhash(os.read_file(original + '/review.tsv')!)
		recovery_pin := sha256.hexhash(os.read_file(recovery + '/review.tsv')!)
		args := [dir + '/rollout-partial.jsonl', original, approved, recovery, recovery_pin, lock_file]
		saved := expect_recovery_verification(fleet, args, [SavedApplyHost{'second', 'unconfirmed'}], offline)!
		os.write_file(work + '/${arch}-verified.json', saved)!
		counts := expect_recovery_export(fleet, args,
			'{"format":1,"rollout_outcome":"failed","confirmed":1,"remaining":1,"unconfirmed":1,"skipped":0,"packages_per_host":2}', offline)!
		os.write_file(work + '/${arch}-exported.json', counts)!
		expect_recovery_refusal(fleet, [...args[..3], original, approved, lock_file],
			'exactly the unfinished hosts', offline)!
		expect_recovery_refusal(fleet, [dir + '/rollout-denied.jsonl', ...args[1..]],
			'exactly the unfinished hosts', offline)!
		expect_recovery_refusal(fleet, [dir + '/rollout-success.jsonl', recovery, recovery_pin,
			recovery, recovery_pin, lock_file], 'no hosts remain', offline)!
		println('FLEET RECOVERY REVIEW PASS ${arch} retained packaged OpenSSH reviews and checkpoints without SSH')
		println('FLEET RECOVERY REVIEW EXPORT PASS ${arch} counts from retained packaged OpenSSH review without SSH')
	}
}

fn main() {
	if os.file_name(os.args[0]) == 'ssh' {
		exit(fake_ssh(os.args[1..]) or {
			eprintln(err)
			1
		})
	}
	if os.args.len == 5 && os.args[3] == '--retained-captures' {
		qualify_retained_audit_changes(os.real_path(os.args[1]), os.abs_path(os.args[2]),
			os.real_path(os.args[4])) or {
			eprintln(err)
			exit(1)
		}
		return
	}
	if os.args.len == 5 && os.args[3] == '--retained-review-captures' {
		qualify_retained_review_changes(os.real_path(os.args[1]), os.abs_path(os.args[2]),
			os.real_path(os.args[4])) or {
			eprintln(err)
			exit(1)
		}
		return
	}
	if os.args.len == 5 && os.args[3] == '--retained-rollout-results' {
		qualify_retained_rollout_results(os.real_path(os.args[1]), os.abs_path(os.args[2]),
			os.real_path(os.args[4])) or {
			eprintln(err)
			exit(1)
		}
		return
	}
	if os.args.len == 5 && os.args[3] == '--retained-recovery-reviews' {
		qualify_retained_recovery_reviews(os.real_path(os.args[1]), os.abs_path(os.args[2]),
			os.real_path(os.args[4])) or {
			eprintln(err)
			exit(1)
		}
		return
	}
	if os.args.len != 3 {
		eprintln('usage: fleet-fixture FLEET_BINARY NEW_STATE_DIR [--retained-captures CAPTURE_DIR | --retained-review-captures CAPTURE_DIR | --retained-rollout-results CAPTURE_DIR | --retained-recovery-reviews CAPTURE_DIR]')
		exit(2)
	}
	qualify(os.real_path(os.args[1]), os.abs_path(os.args[2])) or {
		eprintln(err)
		exit(1)
	}
}
