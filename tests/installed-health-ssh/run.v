// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.diagnosticlog
import hwhost
import json2
import net
import os
import time
import tools.accounts.trialboot
import tools.development.vmtrial
import tools.fleet.fleetcore
import tools.packages.pkgcore
import tools.sourcecommand

const probe = '/usr/bin/vinix-admin diagnostics desktop-health-receipt '
const readiness_probe = '/usr/bin/vinix-diagnostics installed-ready '
const installed_probe = '/usr/bin/vinix-admin updates installed-receipt '
const wrong_slot_uuid = '1337aa00-1111-4111-8111-aabbccddeeff'

struct ReviewFixture {
	fingerprint string @[required]
	candidate   CandidateFixture @[required]
}

struct CandidateFixture {
	architecture  string @[required]
	installed_tag string @[required]
	candidate_tag string @[required]
	source_commit string @[required]
}

struct Observation {
	format  int @[required]
	receipt trialboot.InstalledReadyReceipt @[required]
	source  ObservationSource @[required]
	samples []Sample @[required]
}

struct ObservationSource {
	name    string @[required]
	address string @[required]
	port    int @[required]
	account string @[required]
	key     string @[required]
}

struct Sample {
	requested_ms u64 @[required]
	received_ms  u64 @[required]
	receipt      diagnosticlog.DesktopHealthReceipt @[required]
}

struct ManagedObservation {
	format             int @[required]
	ticket             vmtrial.Ticket @[required]
	health             Observation @[required]
	readiness_attempts int @[required]
}

struct PromotionReview {
	fingerprint string @[required]
}

struct PromotionFirmware {
	review PromotionReview @[required]
	sha256 string @[required]
}

struct PromotionOutcome {
	format    int @[required]
	health    Observation @[required]
	firmware  PromotionFirmware @[required]
	variables string @[required]
}

struct TemplateObservation {
	sha256      string @[required]
	default_esp string @[required]
}

struct TemplateChange {
	selected        TemplateObservation @[required]
	previous_sha256 string @[required]
}

struct SelectedPromotionOutcome {
	format   int @[required]
	health   Observation @[required]
	firmware PromotionFirmware @[required]
	template TemplateChange @[required]
}

fn require(condition bool, message string) ! {
	if !condition { return error(message) }
}

fn controlled_readiness(work string, challenge string) !int {
	if !pkgcore.digest_valid(challenge) { return error('invalid readiness challenge') }
	first := os.file_size(work + '/readiness-calls') == 0
	mut log := os.open_append(work + '/readiness-calls')!
	log.writeln(challenge)!
	log.close()
	mode := os.read_file(work + '/mode')!
	if mode in ['never-ready', 'readiness-only-expired']
		|| (mode in ['ready-pending', 'managed-pending', 'readiness-only-pending'] && first) { return 75 }
	ready := json2.decode[trialboot.InstalledReadyReceipt](os.read_file(work + '/fixture-ready.json')!)!
	if mode == 'ready-previous-boot' {
		println(json2.encode(trialboot.InstalledReadyReceipt{...ready, boot_id: os.read_file(work + '/previous-boot-id')!}))
	} else if mode in ['ready-bad-measurement', 'readiness-only-bad-measurement'] {
		installed := trialboot.InstalledReceipt{...ready.installed,
			measurement: trialboot.Receipt{...ready.installed.measurement, init_sha256: '0'.repeat(64)}}
		println(json2.encode(trialboot.InstalledReadyReceipt{...ready, installed: installed}))
	} else {
		println(json2.encode(ready))
	}
	return 0
}

fn controlled_reply(work string) !int {
	command := os.getenv('SSH_ORIGINAL_COMMAND')
	if command.starts_with(installed_probe) { return controlled_installed(work, command[installed_probe.len..]) }
	if command.starts_with(readiness_probe) { return controlled_readiness(work, command[readiness_probe.len..]) }
	if !command.starts_with(probe) { return error('unexpected desktop observer command') }
	challenge := command[probe.len..]
	if !diagnosticlog.valid_health_challenge(challenge) { return error('invalid observer challenge') }
	seen := os.read_lines(work + '/calls')!
	mut log := os.open_append(work + '/calls')!
	log.writeln(challenge)!
	log.close()
	mode := os.read_file(work + '/mode')!
	boot_id := os.read_file(work + '/boot_id')!
	if mode == 'changed-firmware' && seen.len == 2 {
		path := work + '/drift-source.fd'
		mut bytes := os.read_bytes(path)!
		// Change the spare block before the fault-tolerant write header.
		bytes[256 * 1024] ^= 1
		os.write_file_array(path, bytes)!
	}
	if mode == 'selection-race' && seen.len == 2 {
		race_argv := json2.decode[[]string](os.read_file(work + '/selector-race-argv.json')!)!
		os.write_file(work + '/selector-race-winner.json', tool(race_argv, os.environ())!)!
	}
	if mode == 'timeout' { time.sleep(15 * time.second) }
	if mode == 'oversize' {
		println('x'.repeat(8192))
		return 0
	}
	state := if mode in ['stall', 'promotion-stall', 'selection-stall'] && seen.len > 0 { 'stalled' } else { 'responsive' }
	println(json2.encode(diagnosticlog.DesktopHealthReceipt{
		format:    1
		challenge: if mode == 'replay' && seen.len > 0 { seen[0] } else { challenge }
		boot_id:   if mode in ['other-boot', 'ssh-reboot'] { '11111111-2222-4333-8444-555555555555' } else { boot_id }
		state:     state
	}))
	return if state == 'responsive' && mode != 'exit-mismatch' { 0 } else { 1 }
}

fn controlled_installed(work string, challenge string) !int {
	if !pkgcore.digest_valid(challenge) { return error('invalid installed boot challenge') }
	mut log := os.open_append(work + '/installed-calls')!
	log.writeln(challenge)!
	log.close()
	mode := os.read_file(work + '/mode')!
	ready := json2.decode[trialboot.InstalledReadyReceipt](os.read_file(work + '/fixture-ready.json')!)!
	installed := ready.installed
	measurement := trialboot.Receipt{
		...installed.measurement
		challenge: if mode == 'installed-stale-challenge' { installed.measurement.challenge } else { challenge }
		init_sha256: if mode == 'installed-tampered' { '0'.repeat(64) } else { installed.measurement.init_sha256 }
	}
	if mode == 'installed-cache-replaced' {
		cache := work + '/installed-race-cache'
		os.rename(cache, cache + '.moved')!
		os.mkdir(cache, mode: 0o700)!
	}
	receipt := trialboot.InstalledReceipt{...installed, measurement: measurement}.encode()
	println(receipt)
	if mode == 'installed-multiline' { println(receipt) }
	return if mode == 'installed-command-failed' { 1 } else { 0 }
}

fn tool(argv []string, environment map[string]string) !string {
	result := sourcecommand.capture(argv, environment, 10, 4096, hwhost.interrupted)!
	if result.status != 0 { return error('${argv[0]} failed: ${result.stderr}') }
	return result.stdout
}

fn key(path string) !string {
	parts := os.read_file(path)!.fields()
	if parts.len < 2 || parts[0] != 'ssh-ed25519' { return error('expected an Ed25519 key') }
	return parts[1]
}

fn sshd_config(work string, host_key string, client_key string, account string, port int) string {
	return 'ListenAddress 127.0.0.1\nPort ${port}\nPidFile "${work}/sshd.pid"\n'
		+ 'HostKey "${host_key}"\nAuthorizedKeysFile "${client_key}"\n'
		+ 'AllowUsers ${account}\nUsePAM no\nDisableForwarding yes\nPermitTTY no\n'
		+ 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n'
		+ 'ForceCommand ${os.quoted_path(os.executable())} reply ${os.quoted_path(work)}\n'
}

fn observer_args(signed string, live string, inventory string) ![]string {
	ready_path := live + '/health-candidate.ready.json'
	ready := json2.decode[trialboot.InstalledReadyReceipt](os.read_file(ready_path)!)!
	previous := json2.decode[trialboot.InstalledReadyReceipt](os.read_file(live +
		'/boot-default.ready.json')!)!
	tag := ready.installed.measurement.release
	review := json2.decode[ReviewFixture](os.read_file(signed + '/${tag}-review.json')!)!
	request := review.candidate
	return ['observe-installed-health', review.fingerprint, signed + '/${tag}-approved',
		signed + '/allowed-signers', request.architecture, request.installed_tag, request.candidate_tag,
		request.source_commit, ready.installed.measurement.challenge, ready.installed.slot.esp_guid,
		previous.boot_id, ready_path, inventory, 'desktop']
}

fn begin_case(work string, mode string) ! {
	os.write_file(work + '/mode', mode)!
	os.write_file(work + '/calls', '')!
	os.write_file(work + '/readiness-calls', '')!
	os.write_file(work + '/installed-calls', '')!
}

fn run_case(work string, mode string, command []string, environment map[string]string) !sourcecommand.Output {
	begin_case(work, mode)!
	result := sourcecommand.capture(command, environment, 45, 16 * 1024, hwhost.interrupted)!
	os.write_file(work + '/${mode}.stdout', result.stdout)!
	os.write_file(work + '/${mode}.stderr', result.stderr)!
	os.cp(work + '/calls', work + '/${mode}.challenges')!
	os.cp(work + '/readiness-calls', work + '/${mode}.readiness-challenges')!
	os.cp(work + '/installed-calls', work + '/${mode}.installed-challenges')!
	return result
}

fn slot_pins(slot trialboot.InstalledSlot) []string {
	return ['--slot-uuids', slot.disk_guid, slot.root_guid]
}

fn qualify_installed_only(update string, arguments []string, ready trialboot.InstalledReadyReceipt,
	work string, host fleetcore.Host, wrong_pin []string, environment map[string]string) ! {
	challenge := tool([update, 'boot-challenge'], environment)!.trim_space()
	require(challenge != ready.installed.measurement.challenge, 'installed boot challenge was reused')!
	local_receipt := work + '/fixture-installed.json'
	installed := trialboot.InstalledReceipt{
		...ready.installed
		measurement: trialboot.Receipt{...ready.installed.measurement, challenge: challenge}
	}
	os.write_file(local_receipt, installed.encode() + '\n')!
	local_command := [update, 'check-installed', ...arguments[1..8], challenge, arguments[9], local_receipt]
	local := tool(local_command, environment)!
	pins := slot_pins(installed.slot)
	require(tool([...local_command, ...pins], environment)! == local,
		'complete slot pins changed the local verification output')!
	command := [update, 'check-installed-ssh', ...arguments[1..8], challenge, arguments[9], arguments[12], arguments[13]]
	result := run_case(work, 'installed-healthy', [...command, ...pins], environment)!
	require(result.status == 0 && result.stderr == '' && result.stdout == local,
		'SSH installed verification differs from local verification: ${result.stderr}')!
	require_installed_invocations(work, 'installed-healthy', [challenge])!

	mut wrong_slot := command.clone()
	wrong_slot[10] = wrong_slot_uuid
	mut wrong_approval := command.clone()
	wrong_approval[2] = '0'.repeat(64)
	mut replaced_cache := command.clone()
	cache := work + '/installed-race-cache'
	os.cp_all(arguments[2], cache, false)!
	os.chmod(cache, 0o700)!
	replaced_cache[3] = cache
	for item in [
		['installed-stale-challenge', 'format or challenge differs'],
		['installed-tampered', 'installed boot measurement differs'],
		['installed-multiline', 'expected one SSH installed boot receipt'],
		['installed-command-failed', 'exited with status 1'],
		['installed-wrong-slot', 'does not identify the expected EFI partition'],
		['installed-wrong-disk', 'expected GPT disk UUID'],
		['installed-wrong-root', 'expected GPT root partition UUID'],
		['installed-invalid-pins', 'expected distinct GPT disk'],
		['installed-unapproved', 'review fingerprint differs'],
		['installed-cache-replaced', 'staged cache changed during installed boot verification'],
	] {
		mode := item[0]
		argv := match mode {
			'installed-wrong-slot' { wrong_slot }
			'installed-wrong-disk' { [...command, '--slot-uuids', wrong_slot_uuid, installed.slot.root_guid] }
			'installed-wrong-root' { [...command, '--slot-uuids', installed.slot.disk_guid, wrong_slot_uuid] }
			'installed-invalid-pins' { [...command, '--slot-uuids', installed.slot.disk_guid, installed.slot.esp_guid] }
			'installed-unapproved' { wrong_approval }
			'installed-cache-replaced' { replaced_cache }
			else { command }
		}
		refused := run_case(work, mode, argv, environment)!
		require(refused.status != 0 && refused.stdout == '' && refused.stderr.contains(item[1]),
			'${mode} got an unexpected verdict: ${refused.stderr}')!
		require_installed_invocations(work, mode, if mode in ['installed-unapproved', 'installed-invalid-pins'] {
			[]string{}
		} else { [challenge] })!
	}
	os.write_file(arguments[12], wrong_pin.join('\t') + '\n')!
	wrong_host := run_case(work, 'installed-wrong-pin', command, environment)!
	os.write_file(arguments[12], host.row() + '\n')!
	require(wrong_host.status != 0 && wrong_host.stdout == '' && wrong_host.stderr.contains('status 255'),
		'wrong host key returned installed boot evidence: ${wrong_host.stderr}')!
	require_installed_invocations(work, 'installed-wrong-pin', [])!
	println('SSH INSTALLED ONLY PASS local proof parity and challenge, slot, host, approval, output and cache refusal')
}

fn require_installed_invocations(work string, mode string, challenges []string) ! {
	require(os.read_lines(work + '/${mode}.installed-challenges')! == challenges
		&& os.read_lines(work + '/${mode}.readiness-challenges')!.len == 0
		&& os.read_lines(work + '/${mode}.challenges')!.len == 0,
		'${mode} used an unexpected remote command or challenge')!
}

fn qualify_readiness_only(update string, arguments []string, slot trialboot.InstalledSlot, work string, host fleetcore.Host,
	wrong_pin []string, environment map[string]string) ! {
	local := tool([update, 'check-installed-ready', ...arguments[1..12], ...slot_pins(slot)], environment)!
	command := [update, 'check-installed-ready-ssh', ...arguments[1..11], arguments[12], arguments[13], '10']
	pending := run_case(work, 'readiness-only-pending', [...command, ...slot_pins(slot)], environment)!
	require(pending.status == 0 && pending.stderr == '' && pending.stdout == local,
		'SSH readiness did not match local verification: ${pending.stderr}')!
	require(os.read_lines(work + '/readiness-only-pending.readiness-challenges')! == [arguments[8], arguments[8]]
		&& os.read_lines(work + '/readiness-only-pending.challenges')!.len == 0,
		'SSH readiness did not retry the same challenge or requested a desktop health sample')!

	mut timeout := command.clone()
	timeout[timeout.len - 1] = '1'
	mut unapproved := command.clone()
	unapproved[2] = '0'.repeat(64)
	wrong_root := [...command, '--slot-uuids', slot.disk_guid, wrong_slot_uuid]
	for mode, argv in {'readiness-only-expired': timeout, 'readiness-only-bad-measurement': command,
		'readiness-only-unapproved': unapproved, 'readiness-only-wrong-root': wrong_root} {
		result := run_case(work, mode, argv, environment)!
		readiness_requested := os.read_lines(work + '/${mode}.readiness-challenges')!.len > 0
		require(result.status != 0 && result.stdout == '' && os.read_lines(work + '/${mode}.challenges')!.len == 0
			&& readiness_requested == (mode != 'readiness-only-unapproved'),
			'${mode} produced an observation or did not apply the expected SSH boundary: ${result.stderr}')!
		if mode == 'readiness-only-wrong-root' {
			require(result.stderr.contains('expected GPT root partition UUID'), 'wrong root pin failed for the wrong reason')!
		}
	}
	os.write_file(arguments[12], wrong_pin.join('\t') + '\n')!
	wrong_host := run_case(work, 'readiness-only-wrong-pin', command, environment)!
	os.write_file(arguments[12], host.row() + '\n')!
	require(wrong_host.status != 0 && wrong_host.stdout == '' && wrong_host.stderr.contains('status 255')
		&& os.read_lines(work + '/readiness-only-wrong-pin.readiness-challenges')!.len == 0
		&& os.read_lines(work + '/readiness-only-wrong-pin.challenges')!.len == 0,
		'wrong host key reached the readiness-only command')!
	println('SSH READINESS ONLY PASS local proof parity, retry, expiry, and host and measurement refusal')
}

fn qualify_ssh_readiness(update string, arguments []string, ready trialboot.InstalledReadyReceipt, live string,
	work string, host fleetcore.Host, wrong_pin []string, environment map[string]string) ! {
	os.write_file(work + '/fixture-ready.json', json2.encode(ready) + '\n')!
	os.write_file(work + '/previous-boot-id', arguments[10])!
	slot := ready.installed.slot
	qualify_installed_only(update, arguments, ready, work, host, wrong_pin, environment)!
	qualify_readiness_only(update, arguments, slot, work, host, wrong_pin, environment)!
	command := [update, 'observe-installed-health-ssh', ...arguments[1..11], arguments[12], arguments[13], '10']
	observed := run_case(work, 'ready-pending', [...command, ...slot_pins(slot)], environment)!
	require(observed.status == 0 && observed.stderr == '', 'SSH readiness and health observation failed: ${observed.stderr}')!
	proof := json2.decode[Observation](observed.stdout)!
	verify_responsive(proof, host, ready.boot_id, work + '/ready-pending.challenges')!
	require(proof.receipt == ready && os.read_lines(work + '/ready-pending.readiness-challenges')! == [arguments[8], arguments[8]],
		'SSH readiness did not retry exactly once with the expected boot challenge')!
	wrong_disk := run_case(work, 'ready-wrong-disk', [...command, '--slot-uuids', wrong_slot_uuid,
		slot.root_guid], environment)!
	require(wrong_disk.status != 0 && wrong_disk.stdout == '' && wrong_disk.stderr.contains('expected GPT disk UUID')
		&& os.read_lines(work + '/ready-wrong-disk.readiness-challenges')! == [arguments[8]]
		&& os.read_lines(work + '/ready-wrong-disk.challenges')!.len == 0,
		'wrong GPT disk pin reached the health sampler or returned evidence')!
	health := proof.samples[0].receipt
	health_path := work + '/fixture-health.json'
	os.write_file(health_path, json2.encode(health) + '\n')!
	local_health := [update, 'check-installed-health', ...arguments[1..12], health.challenge, health_path]
	require(tool([...local_health, ...slot_pins(slot)], environment)! == tool(local_health, environment)!,
		'complete slot pins changed the local health verification output')!
	println('SSH GPT SLOT PINS PASS matching disk and root, early refusal, and no health request on mismatch')

	mut timeout := command.clone()
	timeout[timeout.len - 1] = '1'
	mut wrong_challenge := command.clone()
	wrong_challenge[9] = '2'.repeat(64)
	mut wrong_slot := command.clone()
	wrong_slot[10] = '1337aa00-1111-4111-8111-aabbccddeeff'
	for mode, argv in {'never-ready': timeout, 'ready-wrong-challenge': wrong_challenge, 'ready-wrong-slot': wrong_slot,
		'ready-bad-measurement': command, 'ready-previous-boot': command} {
		result := run_case(work, mode, argv, environment)!
		require(result.status != 0 && result.stdout == '' && os.read_lines(work + '/${mode}.challenges')!.len == 0
			&& os.read_lines(work + '/${mode}.readiness-challenges')!.len > 0,
			'${mode} produced an observation, sampled health, or failed before SSH: ${result.stderr}')!
	}
	reboot := run_case(work, 'ssh-reboot', command, environment)!
	require(reboot.status != 0 && reboot.stdout == '' && reboot.stderr.contains('different boot UUIDs'),
		'health observation accepted a different boot after readiness')!
	mut unapproved := command.clone()
	unapproved[2] = '0'.repeat(64)
	refused := run_case(work, 'ssh-unapproved', unapproved, environment)!
	require(refused.status != 0 && refused.stdout == '' && os.read_lines(work + '/ssh-unapproved.readiness-challenges')!.len == 0,
		'wrong approval reached remote readiness')!
	os.write_file(arguments[12], wrong_pin.join('\t') + '\n')!
	wrong_host := run_case(work, 'ssh-wrong-pin', command, environment)!
	os.write_file(arguments[12], host.row() + '\n')!
	require(wrong_host.status != 0 && wrong_host.stdout == '' && wrong_host.stderr.contains('status 255')
		&& os.read_lines(work + '/ssh-wrong-pin.readiness-challenges')!.len == 0, 'wrong host key reached remote readiness')!

	previous := json2.decode[trialboot.InstalledReadyReceipt](os.read_file(live + '/boot-default.ready.json')!)!
	state := work + '/managed-state'
	os.mkdir(state, mode: 0o700)!
	ticket := vmtrial.Ticket{format: 1, challenge: arguments[8], current_esp: previous.installed.slot.esp_guid,
		candidate_esp: arguments[9], candidate_slot: slot, previous_boot_id: arguments[10],
		deadline_ns: vmtrial.now() + u64(60 * time.second)}
	wrong_state := work + '/managed-wrong-state'
	os.mkdir(wrong_state, mode: 0o700)!
	wrong_ticket := vmtrial.Ticket{...ticket, candidate_slot: trialboot.InstalledSlot{...slot,
		root_guid: wrong_slot_uuid}}
	vmtrial.publish(wrong_state, wrong_ticket)!
	manual := [update, 'confirm-managed-trial', ...arguments[1..8], wrong_state, arguments[11],
		arguments[12], arguments[13]]
	automatic := [update, 'confirm-managed-trial-ssh', ...arguments[1..8], wrong_state, arguments[12], arguments[13]]
	for mode, argv in {'managed-wrong-root-manual': manual, 'managed-wrong-root-ssh': automatic} {
		wrong := run_case(work, mode, argv, environment)!
		require(wrong.status != 0 && wrong.stdout == '' && wrong.stderr.contains('expected GPT root partition UUID')
			&& os.read_lines(work + '/${mode}.challenges')!.len == 0 && !vmtrial.accepted(wrong_state, wrong_ticket)!,
			'${mode} sampled health or confirmed a different GPT root')!
	}
	vmtrial.close(wrong_state, wrong_ticket)!
	vmtrial.publish(state, ticket)!
	managed := [update, 'confirm-managed-trial-ssh', ...arguments[1..8], state, arguments[12], arguments[13]]
	confirmed := run_case(work, 'managed-pending', managed, environment)!
	require(confirmed.status == 0 && confirmed.stderr == '' && vmtrial.accepted(state, ticket)!,
		'managed readiness failed to publish the live ticket marker: ${confirmed.stderr}')!
	managed_proof := json2.decode[ManagedObservation](confirmed.stdout)!
	require(managed_proof.format == 1 && managed_proof.ticket == ticket && managed_proof.readiness_attempts == 2
		&& managed_proof.health.receipt == ready, 'managed confirmation lost the readiness or ticket binding')!
	verify_responsive(managed_proof.health, host, ready.boot_id, work + '/managed-pending.challenges')!
	vmtrial.close(state, ticket)!
	println('MANAGED GPT SLOT PINS PASS valid ticket confirmed and both paths rejected a mismatched GPT root')
	println('SSH READINESS PASS pending, expiry, signed measurement and host binding, same-boot health and managed confirmation')
}

fn verify_responsive(observed Observation, host fleetcore.Host, boot_id string, challenges string) ! {
	source := ObservationSource{host.name, host.address, host.port, host.user, host.key}
	require(observed.format == 1 && observed.source == source && observed.samples.len == 3,
		'wrong pinned host or incomplete health observation')!
	seen := os.read_lines(challenges)!
	require(seen.len == 3 && seen[0] != seen[1] && seen[1] != seen[2] && seen[0] != seen[2],
		'samples did not use three distinct challenges')!
	for i, sample in observed.samples {
		require(sample.requested_ms <= sample.received_ms && sample.receipt.challenge == seen[i]
			&& sample.receipt.boot_id == boot_id && sample.receipt.state == 'responsive',
			'sample differs from the requested challenge, boot or successful state')!
		if i > 0 {
			require(sample.requested_ms >= observed.samples[i - 1].received_ms + 3000,
				'SSH samples were requested less than three seconds apart')!
		}
	}
}

fn qualify_promotion(update string, arguments []string, live string, work string, firmware_tool string,
	host fleetcore.Host, boot_id string, environment map[string]string) ! {
	previous := json2.decode[trialboot.InstalledReadyReceipt](os.read_file(live +
		'/boot-default.ready.json')!)!
	ready := json2.decode[trialboot.InstalledReadyReceipt](os.read_file(arguments[11])!)!
	pins := slot_pins(ready.installed.slot)
	wrong_root := ['--slot-uuids', ready.installed.slot.disk_guid, wrong_slot_uuid]
	current, candidate := previous.installed.slot.esp_guid, arguments[9]
	source := live + '/one-shot-vars.fd'
	input_hash := pkgcore.hash_file(source)!
	plan := json2.decode[PromotionReview](tool([firmware_tool, 'review-promote', source, current,
		candidate], environment)!)!
	reference := work + '/offline-reference.fd'
	tool([firmware_tool, 'stage-promote', plan.fingerprint, source, current, candidate, reference],
		environment)!

	command := [update, 'stage-healthy-promotion', ...arguments[1..]]
	output := work + '/promoted.fd'
	result := run_case(work, 'promote', [...command, plan.fingerprint, source, current, output, ...pins],
		environment)!
	require(result.status == 0 && result.stderr == '', 'healthy staging failed: ${result.stderr}')!
	promotion := json2.decode[PromotionOutcome](result.stdout)!
	require(promotion.format == 1 && promotion.variables == output
		&& promotion.firmware.review == plan && promotion.firmware.sha256 == pkgcore.hash_file(reference)!
		&& pkgcore.hash_file(output)! == promotion.firmware.sha256 && os.stat(output)!.mode & 0o777 == 0o600,
		'health-gated firmware differs from the reviewed offline copy')!
	verify_responsive(promotion.health, host, boot_id, work + '/promote.challenges')!

	rejected := work + '/unexpected.fd'
	wrong_promotion := run_case(work, 'promote-wrong-root', [...command, plan.fingerprint, source, current,
		rejected, ...wrong_root], environment)!
	require(wrong_promotion.status != 0 && wrong_promotion.stdout == '' && !os.exists(rejected)
		&& wrong_promotion.stderr.contains('expected GPT root partition UUID')
		&& os.read_lines(work + '/promote-wrong-root.challenges')!.len == 0,
		'wrong GPT root pin reached health or staged firmware')!
	for mode, reason in {'promotion-stall': 'desktop health reported stalled',
		'wrong-firmware-review': 'differs from review', 'pending-boot-next': 'pending BootNext',
		'changed-firmware': 'differs from review'} {
		fingerprint := if mode == 'wrong-firmware-review' { '0'.repeat(64) } else { plan.fingerprint }
		mut vars := source
		if mode == 'pending-boot-next' { vars = live + '/staged-before-boot.fd' }
		if mode == 'changed-firmware' {
			vars = work + '/drift-source.fd'
			os.cp(source, vars)!
		}
		refused := run_case(work, mode, [...command, fingerprint, vars, current, rejected], environment)!
		require(refused.status != 0 && refused.stdout == '' && refused.stderr.contains(reason)
			&& !os.exists(rejected), '${mode} produced an unexpected verdict: ${refused.stderr}')!
		count := os.read_lines(work + '/${mode}.challenges')!.len
		expected_count := if mode == 'changed-firmware' { 3 } else if mode == 'promotion-stall' { 2 } else { 0 }
		require(count == expected_count, '${mode} reached an unexpected stage of the observation')!
	}
	require(pkgcore.hash_file(source)! == input_hash, 'firmware promotion changed the approved input')!
	println('HEALTHY PROMOTION PASS reviewed output, stalled refusal, and late firmware recheck')

	bank := work + '/template-bank'
	os.mkdir(bank, mode: 0o700)!
	select_template := [firmware_tool, 'select-template', bank]
	query := [firmware_tool, 'selected-template', bank]
	tool([...select_template, 'none', source, input_hash, current], environment)!
	select_command := [update, 'select-healthy-promotion', ...arguments[1..], plan.fingerprint,
		bank, input_hash, current]
	wrong_selection := run_case(work, 'selection-wrong-root', [...select_command, ...wrong_root], environment)!
	require(wrong_selection.status != 0 && wrong_selection.stdout == ''
		&& wrong_selection.stderr.contains('expected GPT root partition UUID')
		&& os.read_lines(work + '/selection-wrong-root.challenges')!.len == 0
		&& json2.decode[TemplateObservation](tool(query, environment)!)!.sha256 == input_hash,
		'wrong GPT root pin reached health or changed firmware selection')!
	refused := run_case(work, 'selection-stall', select_command, environment)!
	require(refused.status != 0 && refused.stdout == '' && refused.stderr.contains('reported stalled')
		&& json2.decode[TemplateObservation](tool(query, environment)!)!.sha256 == input_hash,
		'stalled observation changed the firmware selection')!

	alternate := work + '/drift-source.fd'
	alternate_sha := pkgcore.hash_file(alternate)!
	race_argv := [...select_template, input_hash, alternate, alternate_sha, current]
	os.write_file(work + '/selector-race-argv.json', json2.encode(race_argv))!
	raced := run_case(work, 'selection-race', select_command, environment)!
	require(raced.status != 0 && raced.stdout == '' && raced.stderr.contains('changed during health observation')
		&& json2.decode[TemplateObservation](tool(query, environment)!)!.sha256 == alternate_sha
		&& !os.exists(bank + '/vars-${promotion.firmware.sha256}.fd'),
		'health observation replaced a concurrent firmware selection')!
	stale := run_case(work, 'stale-selection', select_command, environment)!
	require(stale.status != 0 && stale.stdout == '' && os.read_lines(work + '/stale-selection.challenges')!.len == 0,
		'stale firmware selection reached SSH')!

	tool([...select_template, alternate_sha, source, input_hash, current], environment)!
	accepted := run_case(work, 'select-promote', [...select_command, ...pins], environment)!
	require(accepted.status == 0 && accepted.stderr == '', 'selection failed: ${accepted.stderr}')!
	selection := json2.decode[SelectedPromotionOutcome](accepted.stdout)!
	require(selection.format == 1 && selection.firmware == promotion.firmware
		&& selection.template.previous_sha256 == input_hash
		&& selection.template.selected == TemplateObservation{promotion.firmware.sha256, candidate}
		&& json2.decode[TemplateObservation](tool(query, environment)!)! == selection.template.selected,
		'selected template differs from the reviewed promotion')!
	verify_responsive(selection.health, host, boot_id, work + '/select-promote.challenges')!
	selected_vars := work + '/selected-working.fd'
	tool([firmware_tool, 'prepare-template', bank, promotion.firmware.sha256, selected_vars], environment)!
	require(pkgcore.hash_file(selected_vars)! == pkgcore.hash_file(reference)!,
		'working copy differs from the offline reference')!
	boot_input := PromotionOutcome{selection.format, selection.health, selection.firmware, selected_vars}
	os.write_file(work + '/selected-cold-boot.json', json2.encode(boot_input) + '\n')!
	println('HEALTHY TEMPLATE SELECTION PASS verified output, stalled refusal and concurrent selection preservation')
}

fn qualify(update string, signed string, live string, work string, firmware_tool string) ! {
	hwhost.watch_interrupts()
	os.mkdir(work, mode: 0o700)!
	inventory := work + '/inventory.tsv'
	arguments := observer_args(signed, live, inventory)!
	ready := json2.decode[trialboot.InstalledReadyReceipt](os.read_file(arguments[11])!)!
	os.write_file(work + '/boot_id', ready.boot_id)!

	tmp := sourcecommand.temporary('vih-ssh')!
	defer { os.rmdir_all(tmp) or {} }
	client, server := tmp + '/client', tmp + '/server'
	for file in [client, server] {
		tool(['ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-f', file], os.environ())!
	}
	socket := tmp + '/agent.sock'
	mut agent := hwhost.start_child(['ssh-agent', '-D', '-a', socket], {}, work + '/agent.log')!
	defer { agent.stop() }
	for _ in 0 .. 50 {
		if os.exists(socket) || agent.poll() { break }
		time.sleep(50 * time.millisecond)
	}
	mut environment := os.environ()
	environment['SSH_AUTH_SOCK'] = socket
	tool(['ssh-add', client], environment)!
	os.rm(client)!
	account := tool(['id', '-un'], environment)!.trim_space()
	mut listener := net.listen_tcp(.ip, '127.0.0.1:0')!
	port := listener.addr()!.port()!
	listener.close()!
	host := fleetcore.parse_host(['desktop', '127.0.0.1', port.str(), account,
		key(server + '.pub')!, '/home/desktop/approved.json'])!
	os.write_file(inventory, host.row() + '\n')!
	os.cp(client + '.pub', work + '/client.pub')!
	os.cp(server + '.pub', work + '/server.pub')!
	os.write_file(work + '/sshd.conf', sshd_config(work, server, work + '/client.pub', account, int(port)))!
	sshd := os.find_abs_path_of_executable('sshd')!
	mut daemon := hwhost.start_child([sshd, '-D', '-e', '-f', work + '/sshd.conf'], {}, work + '/sshd.log')!
	defer { daemon.stop() }
	for _ in 0 .. 50 {
		if daemon.poll() { return error('loopback sshd stopped: see ${work}/sshd.log') }
		mut peer := net.dial_tcp('127.0.0.1:${port}') or {
			time.sleep(50 * time.millisecond)
			continue
		}
		peer.close()!
		break
	}

	command := [update, ...arguments]
	observed := run_case(work, 'responsive', command, environment)!
	require(observed.status == 0 && observed.stderr == '', 'healthy SSH observation failed: ${observed.stderr}')!
	verify_responsive(json2.decode[Observation](observed.stdout)!, host, ready.boot_id,
		work + '/responsive.challenges')!
	for mode, reason in {'stall': 'desktop health reported stalled', 'replay': 'format or challenge differs',
		'other-boot': 'different boot UUIDs', 'timeout': 'timed out',
		'exit-mismatch': 'disagrees with its exit status', 'oversize': 'output exceeds'} {
		result := run_case(work, mode, command, environment)!
		require(result.status != 0 && result.stdout == '' && result.stderr.contains(reason),
			'${mode} got an unexpected verdict: ${result.stderr}')!
	}
	mut wrong_pin := host.row().split('\t')
	wrong_pin[4] = key(client + '.pub')!
	os.write_file(inventory, wrong_pin.join('\t') + '\n')!
	refused := run_case(work, 'wrong-pin', command, environment)!
	require(refused.status != 0 && refused.stdout == '' && refused.stderr.contains('status 255')
		&& os.read_lines(work + '/wrong-pin.challenges')!.len == 0, 'wrong host pin reached the server command')!
	os.write_file(inventory, host.row() + '\n')!

	mut wrong_review := command.clone()
	wrong_review[2] = '0'.repeat(64)
	unapproved := run_case(work, 'wrong-review', wrong_review, environment)!
	require(unapproved.status != 0 && unapproved.stdout == ''
		&& os.read_lines(work + '/wrong-review.challenges')!.len == 0, 'unapproved review reached SSH')!
	println('INSTALLED HEALTH SSH PASS responsive cadence, stall, replay, reboot, timeout and trust refusal')
	qualify_ssh_readiness(update, arguments, ready, live, work, host, wrong_pin, environment)!
	if firmware_tool != '' {
		qualify_promotion(update, arguments, live, work, firmware_tool, host, ready.boot_id, environment)!
	}
}

fn run() !int {
	if os.args.len == 3 && os.args[1] == 'reply' { return controlled_reply(os.args[2]) }
	if os.args.len !in [5, 6] {
		return error('usage: installed-health-ssh UPDATE SIGNED_SLOT_STATE HEALTHY_TRIAL_STATE NEW_STATE_DIR [OVMF_TOOL]')
	}
	firmware_tool := if os.args.len == 6 { os.real_path(os.args[5]) } else { '' }
	qualify(os.real_path(os.args[1]), os.real_path(os.args[2]), os.real_path(os.args[3]),
		os.abs_path(os.args[4]), firmware_tool)!
	return 0
}

fn main() {
	code := run() or {
		eprintln(err)
		exit(1)
	}
	exit(code)
}
