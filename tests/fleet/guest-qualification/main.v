// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import crypto.sha256
import encoding.base64
import hwhost
import os
import time
import tools.packages.pkgprotocol
import tools.sourcecommand
import x.json2

const lock_path = '/home/fleet-admin/approved.json'
const wrong_password = 'deliberately incorrect fixture input'

fn (target &Target) inventory(key string) string {
	return '${target.name}\t127.0.0.1\t${target.port}\tfleet-admin\t${key}\t${lock_path}\n'
}

fn (target &Target) pinned_options(work string) []string {
	return ['-F', '/dev/null', '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes', '-o',
		'HostKeyAlgorithms=ssh-ed25519', '-o', 'HostKeyAlias=fixture-${target.name}', '-o',
		'UserKnownHostsFile="${work}/known_hosts"', '-o', 'GlobalKnownHostsFile=none', '-o',
		'IdentityFile=none', '-o', 'ConnectTimeout=3', '-o', 'Port=${target.port}']
}

fn (target &Target) remote(work string, command []string, env map[string]string) !string {
	return checked(['ssh', ...target.pinned_options(work), '-nT', 'fleet-admin@127.0.0.1', ...command], env)
}

fn (target &Target) require_login(work string, env map[string]string) ! {
	argv := ['ssh', ...target.pinned_options(work), '-nT', 'fleet-admin@127.0.0.1', '/bin/busybox',
		'id', '-u']
	deadline := time.sys_mono_now() + 65 * time.second
	for time.sys_mono_now() < deadline && !hwhost.interrupted() {
		result := sourcecommand.capture(argv, env, 5, 4096, hwhost.interrupted)!
		if result.status == 0 && result.stdout.trim_space().u32() >= 1000 { return }
		if !result.stderr.contains('Connection refused') && !result.stderr.contains('Connection reset')
			&& !result.stderr.contains('Connection closed') && !result.stderr.contains('timed out') {
			return error('${target.name} did not authenticate as an ordinary SSH account: ${result.stderr}')
		}
		time.sleep(200 * time.millisecond)
	}
	return error('${target.name} did not accept connections through its SSH forward')
}

fn (target &Target) stage_lock(work string, env map[string]string, file string) ! {
	if file.contains_any('\n\r"\\') { return error('fixture state path cannot be quoted for SFTP') }
	batch := work + '/sftp.batch'
	os.write_file(batch, 'put "${file}" ${lock_path}\n')!
	checked(['sftp', ...target.pinned_options(work), '-b', batch, 'fleet-admin@127.0.0.1'], env)!
}

struct Fixture {
	fleet       string
	work        string
	environment map[string]string
}

fn (fixture &Fixture) record(label string, result sourcecommand.Output) ! {
	mut log := os.open_append(fixture.work + '/operations.log')!
	defer { log.close() }
	log.writeln('${label}: exit ${result.status}\n${result.stdout}${result.stderr}')!
}

fn (fixture &Fixture) command(label string, arguments []string) !sourcecommand.Output {
	result := sourcecommand.capture([fixture.fleet, ...arguments], fixture.environment, 45,
		128 * 1024, hwhost.interrupted)!
	fixture.record(label, result)!
	return result
}

fn (fixture &Fixture) apply(argv []string, passwords []string) !sourcecommand.Output {
	mut child := sourcecommand.spawn_pty([fixture.fleet, ...argv], fixture.environment, fixture.work)!
	defer { child.close() or {} }
	mut output := ''
	mut sent := 0
	mut buffer := []u8{len: 512}
	deadline := time.sys_mono_now() + 45 * time.second
	for time.sys_mono_now() < deadline && !hwhost.interrupted() {
		count := child.read(mut buffer, 100)!
		if count == 0 {
			if !child.settle(2)! || sent != passwords.len {
				return error('package apply did not finish its PTY prompt: ${output}')
			}
			result := sourcecommand.Output{ status: child.poll()!.return_code, stdout: output }
			fixture.record('${argv[0]} ${argv.last()}', result)!
			return result
		}
		if count > 0 { output += buffer[..count].bytestr() }
		if output.len > 64 * 1024 { return error('package apply produced excessive output') }
		if output.count('Your administrator password: ') > sent {
			if sent >= passwords.len { return error('package apply prompted for an unexpected password') }
			child.write((passwords[sent] + '\n').bytes())!
			sent++
		}
		if passwords.any(output.contains(it)) { return error('package apply exposed the fixture password') }
	}
	return error('package apply timed out: ${output}')
}

fn require_status(result sourcecommand.Output, status int, markers []string) ! {
	if result.status != status || markers.any(!result.stdout.contains(it) && !result.stderr.contains(it)) {
		return error('wanted status ${status}, markers ${markers}, got ${result.status}: ${result.stdout}${result.stderr}')
	}
}

struct SavedGuestHost {
	host   string
	status string
}

struct SavedGuestRollout {
	format        int
	review_sha256 string
	preflight     string
	exit_status   ?int
	hosts         []SavedGuestHost
}

fn require_saved_rollout(path string, digest string, preflight string, code int, aliases []string,
	statuses []string) ! {
	info := os.lstat(path)!
	if info.get_filetype() != .regular || info.mode & 0o777 != 0o600 {
		return error('fleet result was not saved as a private regular file')
	}
	lines := os.read_lines(path)!
	if lines.len < 2 { return error('fleet result is missing a checkpoint') }
	initial := json2.decode[SavedGuestRollout](lines.first())!
	final := json2.decode[SavedGuestRollout](lines.last())!
	exit_status := final.exit_status or { return error('fleet result is missing its final exit status') }
	if initial.exit_status != none || initial.hosts.len != aliases.len || initial.hosts.any(it.status != 'skipped')
		|| final.format != 1 || final.review_sha256 != digest || final.preflight != preflight
		|| exit_status != code || final.hosts.map(it.host) != aliases
		|| final.hosts.map(it.status) != statuses {
		return error('saved rollout did not match the packaged OpenSSH result')
	}
}

fn (fixture &Fixture) audit(audit []string, digest string, matches []bool) ! {
	result := fixture.command('audit', audit)!
	check_audit_rows(result, result.stdout.split_into_lines(), digest, matches)!
}

fn check_audit_rows(result sourcecommand.Output, lines []string, digest string, matches []bool) ! {
	status := if matches.all(it) { 0 } else { 3 }
	if result.status != status || lines.len != matches.len {
		return error('incorrect fleet audit result: ${result.status} ${result.stdout}${result.stderr}')
	}
	for index, line in lines {
		name := ['first', 'second'][index]
		matched := matches[index]
		prefix := '${name} ${if matched { 'match' } else { 'drift' }} '
		if !line.starts_with(prefix) { return error('missing audit for ${name}: ${line}') }
		mut report := pkgprotocol.decode_deployment_audit(line[prefix.len..])!
		defer { report.close() }
		check_guest_audit_details(report, digest, matched)!
	}
}

fn check_guest_audit_details(report pkgprotocol.DeploymentAudit, digest string, matched bool) ! {
	if report.matches != matched || report.deployment_sha256 != digest
		|| report.rows.map(it.id) != ['fleet-common', 'fleet-editor']
		|| report.rows.any(it.expected_version != '1.0.0'
		|| it.status != (if matched { 'match' } else { 'missing' })) {
		return error('incorrect package audit details: ${json2.encode(report)}')
	}
}

struct SavedGuestAudit {
	format int
	status string
	host   ?string
	audit  ?pkgprotocol.DeploymentAudit
}

fn (fixture &Fixture) audit_result(result_file string, scope []string, lock_digest string,
	host string, status string) ! {
	result := fixture.command('audit saved result ${os.base(result_file)} ${status}', ['audit-result',
		scope[0], result_file, ...scope[1..]])!
	export := fixture.command('export saved result audit ${os.base(result_file)} ${status}',
		['export-result-audit', scope[0], result_file, ...scope[1..]])!
	if export.status != result.status || export.stderr != result.stderr {
		return error('checkpoint audit export returned a different result: ${export.status} ${export.stderr}')
	}
	if status == 'unavailable' {
		if result.status != 1 || result.stdout != '' || export.stdout != ''
			|| !result.stderr.contains('${host} returned status')
			|| !result.stderr.contains('SHA-256 differs') {
			return error('checkpoint audit accepted the substituted remote lock: ${result.stdout}${result.stderr}')
		}
		return
	}
	require_status(result, if status == 'drift' { 3 } else { 0 }, [])!
	report := json2.decode[SavedGuestAudit](result.stdout)!
	if report.format != 1 || report.status != status || result.stderr != '' {
		return error('unexpected checkpoint audit report: ${result.stdout}${result.stderr}')
	}
	if status == 'no_unconfirmed' {
		if report.host != none || report.audit != none || export.stdout !=
			'{"format":1,"status":"no_unconfirmed"}\n' {
			return error('checkpoint with no unconfirmed host returned a package audit')
		}
		return
	}
	if report.host != ?string(host) { return error('checkpoint audit selected the wrong host') }
	details := report.audit or { return error('checkpoint audit omitted package coverage') }
	check_guest_audit_details(details, lock_digest, status == 'match')!
	matching := if status == 'match' { 2 } else { 0 }
	missing := if status == 'match' { 0 } else { 2 }
	expected := '{"format":1,"status":"${status}","matching_rows":${matching},"missing_rows":${missing},"changed_rows":0}\n'
	if export.stdout != expected {
		return error('checkpoint audit export returned unexpected counts or included private data: ${export.stdout}')
	}
}

fn (fixture &Fixture) saved_audit(arguments []string, label string, lock_digest string, matches []bool) ! {
	output := fixture.work + '/audit-' + label
	result := fixture.command('save ${label} coverage', ['audit-save-all', ...arguments, output])!
	data := os.read_file(output + '/audit.tsv')!
	digest := sha256.hexhash(data)
	status := if matches.all(it) { 0 } else { 3 }
	require_status(result, status, ['Captured 2 host audits.', 'Audit SHA-256 ${digest}'])!
	inspected := fixture.command('inspect ${label} coverage', ['inspect-audit', output, arguments[3], digest])!
	require_status(inspected, status, ['Approved fleet receipt SHA-256 ${arguments[2]}'])!
	lines := inspected.stdout.split_into_lines().filter(it.starts_with('first match {')
		|| it.starts_with('first drift {') || it.starts_with('second match {') || it.starts_with('second drift {'))
	check_audit_rows(inspected, lines, lock_digest, matches)!
}

fn (fixture &Fixture) audit_all(arguments []string, architecture string, lock_digest string, expected []string) ! {
	result := fixture.command('audit-all ${expected.join(" ")}', ['audit-all', ...arguments])!
	status := if 'unavailable' in expected { 1 } else if 'drift' in expected { 3 } else { 0 }
	report := '{"format":1,"architecture":"${architecture}","review_sha256":"${arguments[2]}","lock_sha256":"${lock_digest}","hosts":[{"host":"first","status":"${expected[0]}"},{"host":"second","status":"${expected[1]}"}]}\n'
	if result.status != status || result.stdout != report || (result.stderr != '') != (status == 1) {
		return error('incorrect full audit status: ${result.status} ${result.stdout}${result.stderr}')
	}
	exported := fixture.command('export-audit-all ${expected.join(" ")}', ['export-audit-all', ...arguments])!
	matching := expected.filter(it == 'match').len
	drifting := expected.filter(it == 'drift').len
	unavailable := expected.filter(it == 'unavailable').len
	summary := if unavailable > 0 { 'unavailable' } else if drifting > 0 { 'drift' } else { 'match' }
	counts := '{"format":1,"status":"${summary}","matching_hosts":${matching},"drifting_hosts":${drifting},"unavailable_hosts":${unavailable}}\n'
	diagnostic := if unavailable > 0 { 'vinix-fleet: one or more reviewed host audits were unavailable\n' } else { '' }
	if exported.status != status || exported.stdout != counts || exported.stderr != diagnostic {
		return error('incorrect full audit export: ${exported.status} ${exported.stdout}${exported.stderr}')
	}
}

struct LiveSpace {
	sufficient bool
}

struct LiveReviewHost {
	host   string
	status string
	space  ?LiveSpace
}

struct LiveReviewReport {
	format        int
	architecture  string
	review_sha256 string
	lock_sha256   string
	hosts         []LiveReviewHost
}

fn (fixture &Fixture) check_review(arguments []string, architecture string, lock_digest string, expected []string) ! {
	result := fixture.command('check-review ${expected.join(" ")}', ['check-review', ...arguments])!
	status := if 'unavailable' in expected { 1 } else if 'changed' in expected { 3 } else { 0 }
	require_status(result, status, [])!
	report := json2.decode[LiveReviewReport](result.stdout)!
	if report.format != 1 || report.architecture != architecture || report.review_sha256 != arguments[2]
		|| report.lock_sha256 != lock_digest || report.hosts.map(it.host) != ['first', 'second']
		|| report.hosts.map(it.status) != expected || (result.stderr != '') != (status == 1) {
		return error('unexpected live review report: ${result.stdout}${result.stderr}')
	}
	for host in report.hosts {
		if space := host.space {
			if host.status == 'unavailable' || !space.sufficient {
				return error('unexpected disk-space result for ${host.host}')
			}
		} else if host.status != 'unavailable' {
			return error('missing disk-space result for ${host.host}')
		}
	}
	exported := fixture.command('export-review-check ${expected.join(" ")}', ['export-review-check', ...arguments])!
	ready := expected.filter(it == 'match').len
	changed := expected.filter(it == 'changed').len
	unavailable := expected.filter(it == 'unavailable').len
	counts := '{"format":1,"hosts":2,"ready":${ready},"changed":${changed},"insufficient_space":0,"unavailable":${unavailable}}\n'
	if exported.status != status || exported.stdout != counts || exported.stderr != '' {
		return error('unexpected count-only live review report: ${exported.status} ${exported.stdout}${exported.stderr}')
	}
}

fn review_terms(directory string) ![]string {
	lines := os.read_lines(directory + '/review.tsv')!
	if lines.len != 4 { return error('expected two host rows in the review receipt') }
	mut terms := lines[..2].clone()
	for line in lines[2..] {
		fields := line.split_nth('\t', 7)
		if fields.len != 7 { return error('expected a pinned host and its package proposal') }
		mut review := pkgprotocol.decode_review(base64.decode_str(fields[6]))!
		defer { review.close() }
		// Free space can change between connections on a live guest.
		terms << fields[..6].join('\t') + '\t' + json2.encode(pkgprotocol.Review{
			...review
			disk_available: 0
		})
	}
	return terms
}

fn (fixture &Fixture) deploy(first &Target, second &Target) ! {
	work := fixture.work
	env := fixture.environment
	for target in [first, second] {
		target.require_login(work, env)!
	}
	deployment_path := work + '/lock.json'
	bytes := first.remote(work, ['/usr/bin/vinix-package', 'deployment-lock', 'fleet-editor'], env)!
	mut document := pkgprotocol.decode_deployment_document(bytes)!
	defer { document.close() }
	if document.format != 2 || document.packages != ['fleet-editor']
		|| document.locked.map(it.id) != ['fleet-common', 'fleet-editor'] {
		return error('invalid deployment lock produced by guest package CLI')
	}
	os.write_file(deployment_path, bytes)!
	for target in [first, second] {
		target.stage_lock(work, env, deployment_path)!
	}
	lock_digest := sha256.hexhash(bytes)
	inventory := work + '/inventory.tsv'
	receipt := work + '/receipt'
	review := ['review', inventory, deployment_path, receipt, second.name, first.name]
	os.write_file(inventory, second.inventory(first.key) + first.inventory(second.key))!
	wrong_key := fixture.command('review with swapped host pins', review)!
	if wrong_key.status != 1 || os.exists(receipt) || !wrong_key.stderr.contains('second returned status 255')
		|| !wrong_key.stderr.contains('REMOTE HOST IDENTIFICATION HAS CHANGED') {
		return error('review did not refuse the wrong Ed25519 host pin: ${wrong_key.stderr}')
	}
	os.write_file(inventory, second.inventory(second.key) + first.inventory(first.key))!
	require_status(fixture.command('review two guests', review)!, 0, ['Captured 2 host reviews.'])!
	ordered := work + '/ordered-receipt'
	require_status(fixture.command('review both aliases in order', ['review', inventory,
		deployment_path, ordered, first.name, second.name])!, 0, ['Captured 2 host reviews.'])!
	complete := work + '/complete-receipt'
	require_status(fixture.command('review complete inventory', ['review-all', inventory,
		deployment_path, complete])!, 0, ['Captured 2 host reviews.'])!
	if review_terms(complete)! != review_terms(ordered)! {
		return error('all-host review differs from the explicit ordered receipt')
	}
	digest := sha256.hexhash(os.read_file(receipt + '/review.tsv')!)
	inspected := fixture.command('inspect receipt', ['inspect', receipt])!
	require_status(inspected, 0, ['Receipt SHA-256 ${digest}',
		'Deployment lock SHA-256 ${lock_digest}', 'Pinned host key ssh-ed25519 ${first.key}',
		'Pinned host key ssh-ed25519 ${second.key}'])!
	proposals := inspected.stdout.split_into_lines().filter(it.starts_with('{'))
	if proposals.len != 2 { return error('review is missing a package proposal') }
	for proposal in proposals {
		mut item := pkgprotocol.decode_review(proposal)!
		defer { item.close() }
		if item.operation != 'deploy-add' || !item.rows.any(it.id == 'fleet-editor' && it.action == 'install')
			|| item.rows.any(it.action == 'remove') {
			return error('incorrect additions proposal: ${proposal}')
		}
	}
	audit := ['audit', inventory, receipt, digest, first.name, second.name]
	aliases := [first.name, second.name]
	saved_audit := [inventory, receipt, digest, deployment_path]
	bad_audit_pin := fixture.command('refuse full audit export with wrong approval', ['export-audit-all',
		inventory, receipt, '0'.repeat(64), deployment_path])!
	require_status(bad_audit_pin, 1, ['approved SHA-256'])!
	if bad_audit_pin.stdout != '' { return error('invalid audit export approval produced standard output') }
	apply_first := ['apply', inventory, receipt, digest, first.name]
	rollout := ['apply-all', inventory, receipt, digest]
	checked_rollout := [...rollout, '--preflight', deployment_path]
	fixture.check_review(saved_audit, document.architecture, lock_digest, ['match', 'match'])!
	fixture.audit(audit, lock_digest, [false, false])!
	fixture.audit_all(saved_audit, document.architecture, lock_digest, ['drift', 'drift'])!
	fixture.saved_audit(saved_audit, 'before', lock_digest, [false, false])!
	denied_result := work + '/rollout-denied.jsonl'
	require_status(fixture.apply([...rollout, '--save-result', denied_result], [wrong_password])!, 1, ['password was rejected',
		'first unconfirmed', 'second skipped'])!
	require_saved_rollout(denied_result, digest, 'not_requested', 1, aliases, ['unconfirmed', 'skipped'])!
	fixture.audit_result(denied_result, saved_audit, lock_digest, first.name, 'drift')!
	fixture.audit(audit, lock_digest, [false, false])!
	changed := work + '/changed-lock.json'
	os.write_file(changed, bytes + ' ')!
	second.stage_lock(work, env, changed)!
	incomplete := work + '/incomplete-receipt'
	require_status(fixture.command('refuse partial review', ['review-all', inventory,
		deployment_path, incomplete])!, 1, ['second returned status', 'SHA-256 differs'])!
	if os.exists(incomplete) { return error('second host failure published a partial review') }
	fixture.check_review(saved_audit, document.architecture, lock_digest, ['match', 'unavailable'])!
	blocked_result := work + '/rollout-blocked.jsonl'
	require_status(fixture.apply([...checked_rollout, '--save-result', blocked_result], [])!, 1, ['first match, space sufficient',
		'second unavailable', 'first skipped', 'second skipped', 'fleet preflight withheld the rollout'])!
	require_saved_rollout(blocked_result, digest, 'blocked', 1, aliases, ['skipped', 'skipped'])!
	fixture.audit_result(blocked_result, saved_audit, lock_digest, '', 'no_unconfirmed')!
	fixture.audit_all(saved_audit, document.architecture, lock_digest, ['drift', 'unavailable'])!
	partial := work + '/audit-partial'
	require_status(fixture.command('refuse partial coverage', ['audit-save-all', ...saved_audit, partial])!,
		1, ['second returned status', 'SHA-256 differs'])!
	if os.exists(partial) { return error('second host failure published a partial audit') }
	second.stage_lock(work, env, deployment_path)!
	first.stage_lock(work, env, changed)!
	require_status(fixture.apply(apply_first, [test_password])!, 1, ['SHA-256 differs'])!
	first.stage_lock(work, env, deployment_path)!
	fixture.audit(audit, lock_digest, [false, false])!
	second.stage_lock(work, env, changed)!
	partial_result := work + '/rollout-partial.jsonl'
	require_status(fixture.apply([...rollout, '--save-result', partial_result], [test_password, test_password])!, 1, ['first confirmed',
		'second unconfirmed', 'SHA-256 differs'])!
	require_saved_rollout(partial_result, digest, 'not_requested', 1, aliases, ['confirmed', 'unconfirmed'])!
	fixture.audit_result(partial_result, saved_audit, lock_digest, second.name, 'unavailable')!
	retry := work + '/retry-receipt'
	remaining_review := ['review-remaining', inventory, partial_result, receipt, digest, deployment_path,
		retry]
	failed_retry := fixture.command('refuse remaining review with wrong remote lock', remaining_review)!
	require_status(failed_retry, 1, ['second returned status', 'SHA-256 differs'])!
	if failed_retry.stdout != '' || os.exists(retry) { return error('failed remaining review published output') }
	second.stage_lock(work, env, deployment_path)!
	fixture.audit_result(partial_result, saved_audit, lock_digest, second.name, 'drift')!
	fixture.check_review(saved_audit, document.architecture, lock_digest, ['changed', 'match'])!
	require_status(fixture.apply(checked_rollout, [])!, 3, ['first changed, space sufficient',
		'second match, space sufficient', 'first skipped', 'second skipped', 'fleet preflight withheld the rollout'])!
	fixture.audit(audit, lock_digest, [true, false])!
	fixture.audit_all(saved_audit, document.architecture, lock_digest, ['match', 'drift'])!
	fixture.saved_audit(saved_audit, 'first', lock_digest, [true, false])!
	// A broken lock on the confirmed guest proves the recovery does not contact it.
	first.stage_lock(work, env, changed)!
	checkpoint_text := os.read_file(partial_result)!
	require_status(fixture.command('review remaining host after interrupted rollout', remaining_review)!,
		0, ['Captured 1 host reviews.'])!
	retry_text := os.read_file(retry + '/review.tsv')!
	if retry_text.split_into_lines()[2..].map(it.all_before('\t')) != [second.name]
		|| os.read_file(partial_result)! != checkpoint_text {
		return error('remaining review included a confirmed host or changed the checkpoint')
	}
	retry_digest := sha256.hexhash(retry_text)
	success_result := work + '/rollout-success.jsonl'
	require_status(fixture.apply(['apply-all', inventory, retry, retry_digest, '--preflight', deployment_path,
		'--save-result', success_result],
		[test_password])!, 0, ['second match, space sufficient', 'second confirmed'])!
	require_saved_rollout(success_result, retry_digest, 'passed', 0, [second.name], ['confirmed'])!
	fixture.audit_result(success_result, [inventory, retry, retry_digest, deployment_path], lock_digest,
		'', 'no_unconfirmed')!
	unused := work + '/complete-remaining-receipt'
	require_status(fixture.command('completed rollout needs no review', ['review-remaining', inventory,
		success_result, retry, retry_digest, deployment_path, unused])!, 0, ['No hosts remain'])!
	if os.exists(unused) { return error('a completed rollout created another receipt') }
	first.stage_lock(work, env, deployment_path)!
	fixture.audit_result(partial_result, saved_audit, lock_digest, second.name, 'match')!
	fixture.audit(audit, lock_digest, [true, true])!
	fixture.audit_all(saved_audit, document.architecture, lock_digest, ['match', 'match'])!
	fixture.saved_audit(saved_audit, 'after', lock_digest, [true, true])!
}

fn run() ! {
	if os.args.len !in [8, 11] || os.args[1] !in ['aarch64', 'x86_64']! {
		return error('usage: fleet-guest ARCH KERNEL PACKAGED_NETWORK_ROOT FLEET_BINARY NEW_STATE_DIR PORT1 PORT2 [DIRECTORY_BINARY LDAP_PORT LDAP_TRUST_PEM]')
	}
	directory := os.args.len == 11
	hwhost.watch_interrupts()
	host := hwhost.find_host(hwhost.find_root(@FILE)!, os.args[1], '')!
	kernel, input, fleet, work := os.abs_path(os.args[2]), os.abs_path(os.args[3]), os.abs_path(os.args[4]), os.abs_path(os.args[5])
	first_port, second_port := os.args[6].int(), os.args[7].int()
	if !os.is_file(kernel) || !os.is_executable(fleet) || first_port < 1024 || first_port > 65535
		|| second_port < 1024 || second_port > 65535 || first_port == second_port {
		return error('provide a kernel, an executable fleet CLI and two distinct unprivileged TCP ports')
	}
	os.mkdir(work, mode: 0o700)!
	client := work + '/client'
	checked(['ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-f', client], {})!
	defer { os.rm(client) or {} }
	stage, guest := stage_guest(host, input, work, client + '.pub', directory)!
	socket := work + '/agent.sock'
	mut agent := hwhost.start_child(['ssh-agent', '-D', '-a', socket], {}, work + '/agent.log')!
	defer { agent.stop() }
	for _ in 0 .. 30 {
		if os.exists(socket) || agent.poll() { break }
		time.sleep(100 * time.millisecond)
	}
	mut env := os.environ()
	env['SSH_AUTH_SOCK'] = socket
	checked(['ssh-add', client], env)!
	os.rm(client)!
	mut first := start_target(host, 'first', first_port, work + '/first', kernel, stage, guest)!
	defer { first.child.stop() }
	mut second := start_target(host, 'second', second_port, work + '/second', kernel, stage, guest)!
	defer { second.child.stop() }
	if first.key == second.key { return error('both guests presented the same SSH host key') }
	os.write_file(work + '/known_hosts', 'fixture-first ssh-ed25519 ${first.key}\nfixture-second ssh-ed25519 ${second.key}\n')!
	fixture := Fixture{ fleet: fleet, work: work, environment: env }
	fixture.deploy(&first, &second)!
	if directory {
		fixture.review_directory(&first, &second, os.abs_path(os.args[8]), os.args[9], os.abs_path(os.args[10]))!
	}
	for target in [&first, &second] {
		target.remote(work, ['/bin/busybox', 'touch', '/home/fleet-admin/finish'], env)!
	}
	first.wait_serial('HWTEST PASS fleet-packaged-ssh', 20)!
	second.wait_serial('HWTEST PASS fleet-packaged-ssh', 20)!
	println('FLEET QEMU PASS two pinned OpenSSH hosts, SFTP, full and selective review, live preflight, reviewed PTY rollout, stop on failure, audit and package integrity')
}

fn main() {
	run() or {
		eprintln(err)
		exit(1)
	}
}
