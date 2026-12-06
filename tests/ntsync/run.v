// SPDX-License-Identifier: GPL-2.0-or-later
module main

import crypto.sha256
import guesthost
import hosttest
import json2
import os
import time

fn digest(path string) !string {
	return sha256.sum(os.read_bytes(path)!).hex()
}

fn copy_probe(source string, destination string, arch string) ! {
	header := os.read_bytes(source)!
	valid := header.len >= 64 && header[..7] == [u8(0x7f), `E`, `L`, `F`, 2, 1, 1]
	machine := if header.len >= 20 { int(header[18]) | (int(header[19]) << 8) } else { 0 }
	if !valid || machine != if arch == 'aarch64' { 183 } else { 62 } {
		return error('prebuilt init must be a little-endian ELF64 for the requested architecture')
	}
	os.cp(source, destination)!
	os.chmod(destination, 0o755)!
}

fn reference(program string, device string, state string, timeout int) ! {
	mut process := os.new_process(program)
	defer { process.close() }
	process.set_args(['--reference', '--device', device])
	process.set_redirect_stdio()
	process.run()
	deadline := time.now().unix_milli() + i64(timeout) * 1000
	mut forced := false
	for process.is_alive() {
		if time.now().unix_milli() >= deadline { forced = true; process.signal_kill(); break }
		time.sleep(20 * time.millisecond)
	}
	process.wait()
	output := process.stdout_slurp() + process.stderr_slurp()
	os.write_file(state + '/reference.log', output)!
	print(output)
	passed := !forced && process.code == 0
		&& output.count('NTSYNC CONFORMANCE: PASS') == 1 && !output.contains('NTSYNC FAIL:')
	os.write_file(state + '/reference.json', json2.encode({
		'probe_sha256': json2.Any(digest(program)!)
		'device': json2.Any(device)
		'status': json2.Any(process.code)
		'forced': json2.Any(forced)
		'passed': json2.Any(passed)
		'log_sha256': json2.Any(digest(state + '/reference.log')!)
	}, prettify: true) + '\n')!
	if !passed { return error('Linux reference probe failed; see ' + state + '/reference.log') }
}

fn run() ! {
	options := guesthost.parse(os.args[1..], [
		hosttest.Option{name: '--arch', value: true, choices: ['aarch64', 'x86_64']},
		hosttest.Option{name: '--state-dir', value: true},
		hosttest.Option{name: '--kernel-dir', value: true},
		hosttest.Option{name: '--prebuilt-init', value: true},
		hosttest.Option{name: '--timeout', value: true},
		hosttest.Option{name: '--device', value: true},
		hosttest.Option{name: '--build-only'},
		hosttest.Option{name: '--reference'},
	], [], 'Usage: run.v --arch aarch64|x86_64 --state-dir FRESH-DIR [--prebuilt-init EXACT-ELF] [--kernel-dir DIR | --reference [--device /dev/ntsync] | --build-only] [--timeout SECONDS]')!
	for name in ['--arch', '--state-dir'] {
		if !options.has(name) { return error('missing required ' + name) }
	}
	if options.has('--build-only') && options.has('--reference') {
		return error('choose build-only or reference, not both')
	}
	if options.has('--device') && !options.has('--reference') {
		return error('--device selects a Linux reference device; Vinix uses /dev/ntsync')
	}
	timeout := options.integer('--timeout', 600)!
	if timeout <= 0 { return error('timeout must be positive') }
	arch := options.value('--arch', '')
	state := options.value('--state-dir', '')
	if os.exists(state) { return error('state directory must be fresh') }
	os.mkdir_all(state)!
	work := os.real_path(state)
	root := os.real_path(os.dir(@FILE) + '/../..')
	os.mkdir(work + '/build')!
	mut hashes := map[string]json2.Any{}
	prebuilt := if options.has('--prebuilt-init') {
		os.real_path(options.value('--prebuilt-init', ''))
	} else { '' }
	mut program := work + '/build/init'
	if prebuilt != '' {
		copy_probe(prebuilt, program, arch)!
	} else {
		program = guesthost.compile_init(root + '/tests/ntsync/guestfixture/core.v', work + '/build', arch, false)!
		for file in ['core.v', 'semantics.v', 'concurrency.v', 'storage.v'] {
			hashes[file] = digest(root + '/tests/ntsync/guestfixture/' + file)!
		}
		hashes['fixture.c'] = digest(work + '/build/fixture.c')!
	}
	hashes['probe'] = digest(program)!
	hashes['runner'] = digest(@FILE)!
	mut inputs := {
		'architecture': json2.Any(arch)
		'probe': json2.Any(program)
		'prebuilt_init': json2.Any(prebuilt)
		'built_from_sources': json2.Any(prebuilt == '')
		'hashes': json2.Any(hashes)
	}
	os.write_file(work + '/inputs.json', json2.encode(inputs, prettify: true) + '\n')!
	if options.has('--build-only') { println(program); return }
	if options.has('--reference') {
		reference(program, options.value('--device', '/dev/ntsync'), work, timeout)!
		return
	}
	// Snapshot the kernel as well as the probe before making the boot image.
	// A later rebuild of the caller's kernel cannot change this run's inputs.
	kernel_source := os.real_path(options.value('--kernel-dir', root + '/kernel') + '/bin/vinix')
	os.mkdir_all(work + '/kernel/bin')!
	os.cp(kernel_source, work + '/kernel/bin/vinix')!
	archive := guesthost.image(program, work)!
	configured := guesthost.launch(program, archive, work, work + '/kernel', arch, true)!
	hashes['kernel'] = digest(work + '/kernel/bin/vinix')!
	hashes['initramfs'] = digest(archive)!
	hashes['iso'] = digest(work + '/test.iso')!
	hashes['launcher'] = digest(configured.command[0])!
	inputs['kernel_source'] = kernel_source
	inputs['kernel'] = work + '/kernel/bin/vinix'
	inputs['initramfs'] = archive
	inputs['iso'] = work + '/test.iso'
	inputs['command'] = configured.command.map(json2.Any(it))
	inputs['timeout_seconds'] = timeout
	inputs['hashes'] = hashes
	os.write_file(work + '/inputs.json', json2.encode(inputs, prettify: true) + '\n')!
	positive, negative := guesthost.verdict_policy(['NTSYNC CONFORMANCE: PASS'],
		['NTSYNC FAIL:', 'NTSYNC CONFORMANCE: FAIL'], false)
	mut failure := ''
	status := guesthost.boot(configured.command, configured.env, work, positive, negative,
		timeout, true) or { failure = err.msg(); -1 }
	log_hash := if os.is_file(work + '/serial.log') { digest(work + '/serial.log')! } else { '' }
	os.write_file(work + '/result.json', json2.encode({
		'passed': json2.Any(status == 0)
		'status': json2.Any(status)
		'error': json2.Any(failure)
		'inputs_sha256': json2.Any(digest(work + '/inputs.json')!)
		'probe_sha256': json2.Any(digest(program)!)
		'kernel_sha256': json2.Any(digest(work + '/kernel/bin/vinix')!)
		'iso_sha256': json2.Any(digest(work + '/test.iso')!)
		'log_sha256': json2.Any(log_hash)
	}, prettify: true) + '\n')!
	if status != 0 { return error('Vinix NTsync guest failed; see ' + work + '/serial.log: ' + failure) }
}

fn main() {
	run() or { eprintln(err.msg()); exit(1) }
}
