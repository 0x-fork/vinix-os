// SPDX-License-Identifier: GPL-2.0-or-later
module main

import crypto.sha256
import os
import tools.sourcecommand

const absence_header = 'vinix-ssh-reconciliation-fleet-absences\t1\nhost\taccount\n'
const drift_header = 'vinix-ssh-reconciliation-fleet-drift\t1\nhost\taccount\tlocal-principal\tdirectory-principal\n'

fn capture(output string, label string, argv []string) !sourcecommand.Output {
	result := sourcecommand.capture(argv, {'PATH': output + '/empty-path'}, 15, 32 * 1024, unsafe { nil })!
	os.write_file(output + '/' + label + '.stdout', result.stdout)!
	os.write_file(output + '/' + label + '.stderr', result.stderr)!
	os.write_file(output + '/' + label + '.status', '${result.status}\n')!
	return result
}

fn receipt_digest(directory string) !string {
	return sha256.hexhash(os.read_file(directory + '/review.tsv')!)
}

fn expected_list(drift bool, empty_host bool) string {
	if drift {
		if empty_host { return drift_header }
		return drift_header + 'second\talice\talice.second@example.test\tAlice.Cert@example.test\n'
	}
	return absence_header + 'first\tretired\n' + if empty_host { '' } else { 'second\tretired\n' }
}

fn replay(binary string, retained string, output string, drift bool) ! {
	os.mkdir(output, mode: 0o700)!
	os.mkdir(output + '/empty-path', mode: 0o700)!
	command := if drift { '--list-fleet-drift' } else { '--list-fleet-absences' }
	help := capture(output, 'help', [binary, '--help'])!
	if help.status != 0 || !help.stdout.contains('vinix-ssh-directory ' + command + ' INVENTORY') {
		return error('${command} is missing from help')
	}
	for arch in ['arm', 'x86'] {
		source := retained + '/' + arch + '-input'
		full := source + '/directory-review'
		empty := source + '/emptied-last-host'
		changed := source + '/changed-last-host'
		truncated := source + '/truncated-receipt'
		inventory := source + '/inventory.tsv'
		full_pin := receipt_digest(full)!
		prefix := [binary, command, inventory]
		for label, args in {
			'full': [full, full_pin, 'first', 'second']
			'reordered': [full, full_pin, 'second', 'first']
			'empty-host': [empty, receipt_digest(empty)!, 'first', 'second']
		} {
			result := capture(output, arch + '-' + label, [...prefix, ...args])!
			if result.status != 0 || result.stdout != expected_list(drift, label == 'empty-host') || result.stderr != '' {
				return error('${arch} ${label} did not produce the expected ${command} report')
			}
		}
		for label, args in {
			'wrong-pin': [full, '0'.repeat(64), 'first', 'second']
			'partial-scope': [full, full_pin, 'first']
			'duplicate-host': [full, full_pin, 'first', 'first']
			'changed-row': [changed, receipt_digest(changed)!, 'first', 'second']
			'truncated': [truncated, receipt_digest(truncated)!, 'first', 'second']
		} {
			result := capture(output, arch + '-' + label, [...prefix, ...args])!
			if result.status != 1 || result.stdout != '' || result.stderr == '' {
				return error('${arch} ${label} failed to refuse with empty standard output')
			}
		}
		baseline := retained + '/vinix-ssh-directory'
		for alias in ['first', 'second'] {
			args := ['--select-fleet-review', inventory, full, full_pin, alias, 'retired']
			previous := capture(output, '${arch}-select-${alias}-previous', [baseline, ...args])!
			current := capture(output, '${arch}-select-${alias}', [binary, ...args])!
			if previous.status != 0 || current.status != 0 || current.stdout == ''
				|| current.stdout != previous.stdout || current.stderr != previous.stderr {
				return error('${arch} ${alias} changed the existing withdrawal review selector')
			}
		}
		println('${arch}: three exact lists, five refusals with empty standard output, two existing selections matched')
	}
}

fn main() {
	drift := os.args.len == 5 && os.args[4] == '--drift'
	if os.args.len != 4 && !drift {
		eprintln('expected DIRECTORY_BINARY RETAINED_STATE NEW_OUTPUT_DIRECTORY [--drift]')
		exit(2)
	}
	replay(os.abs_path(os.args[1]), os.abs_path(os.args[2]), os.abs_path(os.args[3]), drift) or {
		eprintln(err.msg())
		exit(1)
	}
}
