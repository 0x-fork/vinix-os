// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os
import tools.fleet.fleetcore
import x.json2

#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

fn C.read(int, voidptr, uint) int

const apply_result_limit = 32 * 1024

fn read_apply_result(path string) !string {
	invalid := 'use a private, bounded fleet result file owned by the calling account'
	if path.contains('\x00') { return error(invalid) }
	fd := C.open(path.str, C.O_RDONLY | C.O_CLOEXEC | C.O_NOFOLLOW | C.O_NONBLOCK)
	if fd < 0 { return error(invalid) }
	defer { C.close(fd) }
	mut info := C.stat{}
	if C.fstat(fd, unsafe { &info }) != 0 || info.st_mode & 0o170000 != 0o100000
		|| info.st_uid != u32(os.geteuid()) || info.st_mode & 0o077 != 0
		|| info.st_size < 0 || info.st_size > apply_result_limit {
		return error(invalid)
	}
	// A writer can append while this reader validates the prefix admitted by fstat.
	mut bytes := []u8{len: int(info.st_size)}
	mut read := 0
	for read < bytes.len {
		count := C.read(fd, unsafe { &u8(bytes.data) + read }, uint(bytes.len - read))
		if count < 0 && C.errno == C.EINTR { continue }
		if count <= 0 { return error('fleet result changed or could not be read') }
		read += int(count)
	}
	return bytes.bytestr()
}

fn valid_apply_transition(previous FleetApplyResult, next FleetApplyResult) bool {
	if previous.exit_status != none { return false }
	if previous.preflight == 'checking' {
		if next.preflight == 'blocked' {
			return next.hosts == previous.hosts && (next.exit_status == ?int(1)
				|| next.exit_status == ?int(3))
		}
		if next.preflight != 'passed' { return false }
	} else if next.preflight != previous.preflight {
		return false
	}
	mut index := 0
	for index < previous.hosts.len && previous.hosts[index].status == 'confirmed' { index++ }
	if index == previous.hosts.len { return false }
	mut expected := previous.hosts.clone()
	if expected[index].status == 'skipped' {
		expected[index].status = 'unconfirmed'
		return next.exit_status == none && next.hosts == expected
	}
	if next.exit_status == ?int(1) { return next.hosts == previous.hosts }
	expected[index].status = 'confirmed'
	status := if index + 1 == expected.len { ?int(0) } else { none }
	return next.exit_status == status && next.hosts == expected
}

fn latest_apply_checkpoint(text string, approved string, aliases []string) !FleetApplyResult {
	last_newline := text.last_index('\n') or { return error('no complete fleet result checkpoint') }
	maximum := 2 * aliases.len + 1
	lines := text[..last_newline].split_nth('\n', maximum + 1)
	if last_newline == 0 || lines.len > maximum {
		return error('invalid fleet result checkpoint count')
	}
	mut previous := FleetApplyResult{}
	for index, line in lines {
		record := json2.decode[FleetApplyResult](line) or {
			return error('invalid fleet result checkpoint at line ${index + 1}')
		}
		// Accept the canonical writer format, including field presence and uniqueness.
		if record.format != 1 || json2.encode(record) != line || record.review_sha256 != approved
			|| record.hosts.map(it.host) != aliases {
			return error('fleet result checkpoint differs from the approved review or format at line ${index + 1}')
		}
		if index == 0 {
			if record.preflight !in ['not_requested', 'checking'] || record.exit_status != none
				|| record.hosts.any(it.status != 'skipped') {
				return error('invalid initial fleet result checkpoint')
			}
		} else if !valid_apply_transition(previous, record) {
			return error('invalid fleet result transition at line ${index + 1}')
		}
		previous = record
	}
	return previous
}

struct ApplyResultCounts {
	format  int = 1
	outcome string
	hosts   int
mut:
	confirmed   int
	unconfirmed int
	skipped     int
}

fn apply_result_outcome(result FleetApplyResult) string {
	return if code := result.exit_status {
		if code == 0 { 'complete' } else { 'failed' }
	} else {
		'unfinished'
	}
}

fn summarize_apply_result(result FleetApplyResult) ApplyResultCounts {
	mut counts := ApplyResultCounts{outcome: apply_result_outcome(result), hosts: result.hosts.len}
	for host in result.hosts {
		match host.status {
			'confirmed' { counts.confirmed++ }
			'unconfirmed' { counts.unconfirmed++ }
			'skipped' { counts.skipped++ }
			else {}
		}
	}
	return counts
}

fn load_apply_checkpoint(path string, approved string, receipt Receipt) !FleetApplyResult {
	mut aliases := receipt.entries.map(it.host.name)
	aliases.sort()
	return latest_apply_checkpoint(read_apply_result(path)!, approved, aliases)
}

fn report_apply_result(path string, directory string, approved string, counts_only bool) ! {
	receipt := load_approved_receipt(directory, approved)!
	result := load_apply_checkpoint(path, approved, receipt)!
	if counts_only {
		println(json2.encode(summarize_apply_result(result)))
	} else {
		println(json2.encode(result))
	}
}

struct ApplyAttemptState {
	outcome     string
	preflight   string
	exit_status ?int
}

struct ApplyHostChange {
	host     string
	previous string
	current  string
}

struct ApplyResultComparison {
	format        int = 1
	review_sha256 string
	previous      ApplyAttemptState
	current       ApplyAttemptState
	changes       []ApplyHostChange
}

struct ApplyResultChangeCounts {
	format           int = 1
	previous_outcome string
	current_outcome  string
	hosts            int
mut:
	unchanged                int
	skipped_to_unconfirmed   int
	skipped_to_confirmed     int
	unconfirmed_to_skipped   int
	unconfirmed_to_confirmed int
	confirmed_to_skipped     int
	confirmed_to_unconfirmed int
}

fn apply_attempt_state(result FleetApplyResult) ApplyAttemptState {
	return ApplyAttemptState{
		outcome:     apply_result_outcome(result)
		preflight:   result.preflight
		exit_status: result.exit_status
	}
}

fn summarize_apply_result_changes(previous FleetApplyResult, current FleetApplyResult) !ApplyResultChangeCounts {
	mut counts := ApplyResultChangeCounts{
		previous_outcome: apply_result_outcome(previous)
		current_outcome:  apply_result_outcome(current)
		hosts:            previous.hosts.len
	}
	for index, before in previous.hosts {
		after := current.hosts[index]
		if before.status == after.status {
			counts.unchanged++
			continue
		}
		match before.status + ':' + after.status {
			'skipped:unconfirmed' { counts.skipped_to_unconfirmed++ }
			'skipped:confirmed' { counts.skipped_to_confirmed++ }
			'unconfirmed:skipped' { counts.unconfirmed_to_skipped++ }
			'unconfirmed:confirmed' { counts.unconfirmed_to_confirmed++ }
			'confirmed:skipped' { counts.confirmed_to_skipped++ }
			'confirmed:unconfirmed' { counts.confirmed_to_unconfirmed++ }
			else { return error('invalid fleet rollout status change') }
		}
	}
	return counts
}

fn compare_apply_results(previous_path string, current_path string, directory string, approved string,
	counts_only bool) ! {
	receipt := load_approved_receipt(directory, approved)!
	previous := load_apply_checkpoint(previous_path, approved, receipt) or {
		return error('previous result: ${err.msg()}')
	}
	current := load_apply_checkpoint(current_path, approved, receipt) or {
		return error('current result: ${err.msg()}')
	}
	// Both checkpoints have the exact same sorted alias list from the receipt.
	if counts_only {
		println(json2.encode(summarize_apply_result_changes(previous, current)!))
		return
	}
	mut changes := []ApplyHostChange{}
	for index, before in previous.hosts {
		after := current.hosts[index]
		if before.status != after.status {
			changes << ApplyHostChange{host: before.host, previous: before.status, current: after.status}
		}
	}
	println(json2.encode(ApplyResultComparison{
		review_sha256: approved
		previous:      apply_attempt_state(previous)
		current:       apply_attempt_state(current)
		changes:       changes
	}))
}

fn (checkpoint FleetApplyResult) remaining_hosts() []FleetApplyHost {
	return checkpoint.hosts.filter(it.status != 'confirmed')
}

fn review_remaining(inventory string, result_path string, directory string, approved string,
	lock_path string, destination string) ! {
	receipt := load_approved_receipt(directory, approved)!
	checkpoint := load_apply_checkpoint(result_path, approved, receipt)!
	versions := checked_review_versions(lock_path, receipt)!
	// A saved result is already in ascending alias order. Re-review every
	// alias not confirmed in that snapshot, including one with an uncertain apply.
	remaining := checkpoint.remaining_hosts().map(it.host)
	if remaining.len == 0 {
		fleetcore.read_inventory(inventory)!
		println('No hosts remain in the saved rollout.')
		return
	}
	hosts := reviewed_hosts(inventory, receipt, remaining)!
	write_fleet_review(destination, hosts, receipt, versions)!
}

struct RecoveryReviewVerification {
	format                 int = 1
	original_review_sha256 string
	recovery_review_sha256 string
	hosts                  []FleetApplyHost
}

struct VerifiedRecoveryReview {
	checkpoint        FleetApplyResult
	hosts             []FleetApplyHost
	packages_per_host int
}

struct RecoveryReviewCounts {
	format            int = 1
	rollout_outcome    string
	confirmed          int
	remaining          int
	unconfirmed        int
	skipped            int
	packages_per_host int
}

fn verify_recovery_review(result_path string, directory string, approved string,
	recovery_directory string, recovery_pin string, lock_path string) !VerifiedRecoveryReview {
	receipt := load_approved_receipt(directory, approved)!
	checkpoint := load_apply_checkpoint(result_path, approved, receipt)!
	remaining := checkpoint.remaining_hosts()
	if remaining.len == 0 { return error('no hosts remain in the saved rollout') }
	recovery := load_approved_receipt(recovery_directory, recovery_pin)!
	if receipt.architecture != recovery.architecture || receipt.lock_sha256 != recovery.lock_sha256
		|| receipt.names != recovery.names {
		return error('the recovery review differs from the original architecture, deployment lock or requested roots')
	}
	aliases := remaining.map(it.host)
	mut recovered := recovery.entries.clone()
	recovered.sort(a.host.name < b.host.name)
	if recovered.map(it.host.name) != aliases {
		return error('the recovery review does not cover exactly the unfinished hosts')
	}
	hosts := fleetcore.select_hosts(receipt.entries.map(it.host), aliases)!
	versions := checked_review_versions(lock_path, receipt)!
	for index, entry in recovered {
		if entry.host != hosts[index] {
			return error('${entry.host.name} differs from the pinned original host')
		}
		mut proposal := checked_locked_review(entry, versions)!
		proposal.close()
	}
	return VerifiedRecoveryReview{checkpoint, remaining, versions.len}
}

fn report_recovery_review(args []string, counts_only bool) ! {
	verified := verify_recovery_review(args[0], args[1], args[2], args[3], args[4], args[5]) or {
		if counts_only { return error('recovery review verification failed') }
		return err
	}
	if counts_only {
		rollout := summarize_apply_result(verified.checkpoint)
		println(json2.encode(RecoveryReviewCounts{
			rollout_outcome:   rollout.outcome
			confirmed:         rollout.confirmed
			remaining:         verified.hosts.len
			unconfirmed:       rollout.unconfirmed
			skipped:           rollout.skipped
			packages_per_host: verified.packages_per_host
		}))
		return
	}
	println(json2.encode(RecoveryReviewVerification{
		original_review_sha256: args[2]
		recovery_review_sha256: args[4]
		hosts:                  verified.hosts
	}))
}
