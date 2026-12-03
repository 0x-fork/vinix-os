// SPDX-License-Identifier: GPL-2.0-or-later
module main

import crypto.sha256
import os
import tools.sourcecommand

const absence_header = 'vinix-ssh-reconciliation-fleet-absences\t1\nhost\taccount\n'
const drift_header = 'vinix-ssh-reconciliation-fleet-drift\t1\nhost\taccount\tlocal-principal\tdirectory-principal\n'
const repeated_command = '--list-fleet-repeated-absences'
const repeated_selection = '--select-fleet-repeated-review'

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

fn replay_repeated_absences(binary string, retained string, output string) ! {
	os.mkdir(output, mode: 0o700)!
	os.mkdir(output + '/empty-path', mode: 0o700)!
	help := capture(output, 'help', [binary, '--help'])!
	if help.status != 0 || !help.stdout.contains('vinix-ssh-directory ${repeated_command} PREVIOUS_RECEIPT_DIR') {
		return error('${repeated_command} is missing from help')
	}
	for arch in ['arm', 'x86'] {
		source := retained + '/' + arch + '-input'
		full := source + '/directory-review'
		empty := source + '/emptied-last-host'
		changed := source + '/changed-last-host'
		truncated := source + '/truncated-receipt'
		full_pin := receipt_digest(full)!
		empty_pin := receipt_digest(empty)!
		prefix := [binary, repeated_command]
		for label, args in {
			'full':     [full, full_pin, full, full_pin]
			'forward':  [full, full_pin, empty, empty_pin]
			'backward': [empty, empty_pin, full, full_pin]
		} {
			header := 'vinix-ssh-reconciliation-fleet-repeated-absences\t1\nprevious-sha256\t${args[1]}\ncurrent-sha256\t${args[3]}\nhost\taccount\n'
			expected := header + 'first\tretired\n' + if label == 'full' { 'second\tretired\n' } else { '' }
			result := capture(output, '${arch}-${label}', [...prefix, ...args])!
			if result.status != 0 || result.stdout != expected || result.stderr != '' {
				return error('${arch} ${label} did not produce the expected repeated absences')
			}
		}
		for label, args in {
			'wrong-previous-pin': [full, '0'.repeat(64), full, full_pin]
			'wrong-current-pin':  [full, full_pin, full, '0'.repeat(64)]
			'changed-host':       [full, full_pin, changed, receipt_digest(changed)!]
			'truncated':          [full, full_pin, truncated, receipt_digest(truncated)!]
		} {
			result := capture(output, '${arch}-${label}', [...prefix, ...args])!
			if result.status != 1 || result.stdout != '' || result.stderr == '' {
				return error('${arch} ${label} failed to refuse with empty standard output')
			}
		}
		for command in ['--compare-fleet', '--export-fleet-changes'] {
			args := [command, full, full_pin, empty, empty_pin]
			previous := capture(output, '${arch}${command}-previous', [retained + '/vinix-ssh-directory', ...args])!
			current := capture(output, '${arch}${command}', [binary, ...args])!
			if previous.status != 0 || current.status != 0 || current.stdout == ''
				|| previous.stdout != current.stdout || previous.stderr != current.stderr {
				return error('${arch} output changed for ${command}')
			}
		}
		println('${arch} passed three repeated absence lists, four refusals, and both prior report comparisons')
	}
}

fn verify_repeated_selection(binary string, baseline string, output string, label string,
	args []string) ! {
	reference_args := [baseline, '--select-fleet-review', args[0], ...args[3..]]
	reference := capture(output, label + '-ordinary', reference_args)!
	result := capture(output, label, [binary, repeated_selection, ...args])!
	approval := 'Previous approved receipt SHA-256 ${args[2]}\nCurrent approved receipt SHA-256 ${args[4]}\n'
	if reference.status != 0 || result.status != 0 || result.stdout == ''
		|| result.stdout != reference.stdout || result.stderr != approval + reference.stderr {
		return error('${label} changed the reviewed absence or omitted either approval and the destination pin')
	}
}

fn replay_repeated_selections(binary string, retained string, output string) ! {
	os.mkdir(output, mode: 0o700)!
	os.mkdir(output + '/empty-path', mode: 0o700)!
	help := capture(output, 'help', [binary, '--help'])!
	if help.status != 0 || !help.stdout.contains('vinix-ssh-directory ${repeated_selection} INVENTORY') {
		return error('${repeated_selection} is missing from help')
	}
	baseline := retained + '/vinix-ssh-directory'
	for arch in ['arm', 'x86'] {
		source := retained + '/' + arch + '-input'
		full := source + '/directory-review'
		empty := source + '/emptied-last-host'
		changed := source + '/changed-last-host'
		truncated := source + '/truncated-receipt'
		inventory := source + '/inventory.tsv'
		changed_inventory := output + '/' + arch + '-changed-inventory.tsv'
		os.write_file(changed_inventory, os.read_file(inventory)!.replace('/approved.json', '/changed.json'))!
		full_pin := receipt_digest(full)!
		empty_pin := receipt_digest(empty)!
		for label, args in {
			'first':    [inventory, full, full_pin, full, full_pin, 'first', 'retired']
			'second':   [inventory, full, full_pin, full, full_pin, 'second', 'retired']
			'forward':  [inventory, full, full_pin, empty, empty_pin, 'first', 'retired']
			'backward': [inventory, empty, empty_pin, full, full_pin, 'first', 'retired']
		} {
			verify_repeated_selection(binary, baseline, output, '${arch}-${label}', args)!
		}
		for label, args in {
			'previous-empty':     [inventory, empty, empty_pin, full, full_pin, 'second', 'retired']
			'current-empty':      [inventory, full, full_pin, empty, empty_pin, 'second', 'retired']
			'wrong-previous-pin': [inventory, full, '0'.repeat(64), full, full_pin, 'first', 'retired']
			'wrong-current-pin':  [inventory, full, full_pin, full, '0'.repeat(64), 'first', 'retired']
			'changed-other-host': [inventory, full, full_pin, changed, receipt_digest(changed)!, 'first', 'retired']
			'changed-inventory':  [changed_inventory, full, full_pin, full, full_pin, 'second', 'retired']
			'truncated-receipt':  [inventory, full, full_pin, truncated, receipt_digest(truncated)!, 'first', 'retired']
			'non-absent-account': [inventory, full, full_pin, full, full_pin, 'second', 'alice']
			'missing-account':    [inventory, full, full_pin, full, full_pin, 'first']
		} {
			result := capture(output, '${arch}-${label}', [binary, repeated_selection, ...args])!
			if result.status != 1 || result.stdout != '' || result.stderr == ''
				|| result.stderr.starts_with('Previous approved receipt') {
				return error('${arch} ${label} failed to refuse without publishing a selection')
			}
		}
		println('${arch}: four byte-identical host-bound selections and nine refusals with empty standard output')
	}
}

fn main() {
	drift := os.args.len == 5 && os.args[4] == '--drift'
	repeated := os.args.len == 5 && os.args[4] == '--repeated'
	selection := os.args.len == 5 && os.args[4] == '--repeated-selection'
	if os.args.len != 4 && !drift && !repeated && !selection {
		eprintln('expected DIRECTORY_BINARY RETAINED_STATE NEW_OUTPUT_DIRECTORY [--drift|--repeated|--repeated-selection]')
		exit(2)
	}
	binary, inputs, output := os.abs_path(os.args[1]), os.abs_path(os.args[2]), os.abs_path(os.args[3])
	if selection {
		replay_repeated_selections(binary, inputs, output) or {
			eprintln(err.msg())
			exit(1)
		}
		return
	}
	if repeated {
		replay_repeated_absences(binary, inputs, output) or {
			eprintln(err.msg())
			exit(1)
		}
		return
	}
	replay(binary, inputs, output, drift) or {
		eprintln(err.msg())
		exit(1)
	}
}
