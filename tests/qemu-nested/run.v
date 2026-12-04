// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import hosttest
import os
import runtime
import sourcecommand
import strconv

const start_marker = 'VINIX NESTED QEMU: START'
const pass_marker = 'VINIX NESTED QEMU: PASS'
const fail_marker = 'VINIX NESTED QEMU: FAIL'
const tool_timeout = 300

fn positive_env(name string, fallback int) !int {
	value := os.getenv_opt(name) or { return fallback }
	number := strconv.atoi(value) or { return error('${name} must be a positive integer') }
	if number <= 0 {
		return error('${name} must be a positive integer')
	}
	return number
}

fn nested_host(repo string) !hwhost.Host {
	for old, current in {
		'VINIX_OVMF_CODE': 'VINIX_OVMF_CODE_AARCH64'
		'VINIX_OVMF_VARS': 'VINIX_OVMF_VARS_AARCH64'
	} {
		if path := os.getenv_opt(old) {
			os.setenv(current, path, false)
		}
	}
	if os.getenv('USE_TCG') == '1' {
		os.setenv('VINIX_HWTEST_TCG', '1', true)
	}
	return hwhost.find_host(repo, 'aarch64', os.getenv('VINIX_QEMU_BIN'))
}

fn prepare_kernel(host hwhost.Host, state string) !string {
	kernel_dir := os.getenv_opt('VINIX_KERNEL_DIR') or { host.root + '/kernel' }
	if os.getenv('VINIX_QEMU_NESTED_NO_BUILD') != '1' {
		println('==> Building the AArch64 kernel for both VM levels')
		hwhost.run_tool(['make', '-C', kernel_dir, 'CC=clang', 'ARCH=aarch64', 'V=' + host.v,
			'LIMINE_MP=1', '-j${runtime.nr_cpus()}'], {}, state + '/kernel-build.log', 1200)!
	}
	kernel := kernel_dir + '/bin/vinix'
	if !os.is_file(kernel) {
		return error('missing AArch64 kernel: ${kernel}')
	}
	// Both VM levels use the same copy even if another build replaces the input.
	snapshot := state + '/vinix'
	os.cp(kernel, snapshot)!
	return snapshot
}

fn inner_disk(host hwhost.Host, kernel string, state string) !string {
	println('==> Building the inner Vinix boot disk')
	os.mkdir(state)!
	source := os.dir(@FILE) + '/inner-init.c'
	object := state + '/init.o'
	init := state + '/init'
	log := state + '/build.log'
	hwhost.run_tool(['clang', '--target=aarch64-linux-none', '-nostdlib', '-ffreestanding', '-O2',
		'-c', source, '-o', object], {}, log, tool_timeout)!
	hwhost.run_tool(['ld.lld', '-m', 'aarch64elf', '--nostdlib', '-static', '-o', init, object],
		{}, log, tool_timeout)!
	archive := hwhost.build_initramfs(init, 'qemu-nested-inner', state, '')!
	hwhost.boot_media(host, kernel, archive, '', state)!
	return state + '/boot.img'
}

fn outer_extras(repo string, image string, state string) !string {
	println('==> Assembling the outer Vinix initramfs')
	userland := os.getenv_opt('VINIX_AARCH64_USERLAND_BUILD_DIR') or {
		repo + '/build-aarch64-userland'
	}
	minirootfs := os.getenv_opt('VINIX_ALPINE_MINIROOTFS') or {
		userland + '/downloads/alpine-minirootfs-3.21.7-aarch64.tar.gz'
	}
	stage := os.getenv_opt('VINIX_QEMU_SYSTEM_STAGING') or {
		repo + '/build-aarch64-qemu-system/staging'
	}
	for input in [minirootfs, stage + '/usr/bin/qemu-system-aarch64', stage + '/usr/bin/vinix-qemu',
		stage + '/usr/share/qemu/edk2-aarch64-code.fd', stage + '/usr/share/qemu/edk2-arm-vars.fd'] {
		if !os.is_file(input) {
			return error('missing nested QEMU test input: ${input}')
		}
	}
	root := state + '/outer-extras'
	log := state + '/outer-extras.log'
	os.mkdir(root)!
	hwhost.run_tool(['tar', '-xzf', minirootfs, '-C', root], {}, log, tool_timeout)!
	hwhost.run_tool(['rsync', '-a', stage + '/', root + '/'], {}, log, tool_timeout)!
	// Alpine supplies a BusyBox symlink here. Remove it before copying test PID 1.
	if os.exists(root + '/sbin/init') || os.is_link(root + '/sbin/init') {
		os.rm(root + '/sbin/init')!
	}
	os.mkdir_all(root + '/root')!
	os.cp(image, root + '/root/vinix-inner.img')!
	os.chmod(root + '/root/vinix-inner.img', 0o644)!
	os.mkdir_all(root + '/tmp')!
	os.chmod(root + '/tmp', 0o1777)!
	os.mkdir_all(root + '/run')!
	return root
}

fn run_nested() ! {
	if os.args.len != 1 {
		return error('Usage: tests/qemu-nested/run.sh')
	}
	timeout := positive_env('VINIX_QEMU_NESTED_TIMEOUT', 900)!
	memory := positive_env('VINIX_QEMU_MEM', 4096)!
	repo := hwhost.find_root(@FILE)!
	host := nested_host(repo)!
	keep := os.getenv('VINIX_QEMU_NESTED_STATE_DIR') != ''
	state := if keep {
		os.abs_path(os.getenv('VINIX_QEMU_NESTED_STATE_DIR'))
	} else {
		sourcecommand.temporary('vinix-nested')!
	}
	if keep {
		os.mkdir(state)!
	}
	defer {
		if !keep {
			os.rmdir_all(state) or {}
		}
	}
	kernel := prepare_kernel(host, state)!
	disk := inner_disk(host, kernel, state + '/inner')!
	extras := outer_extras(repo, disk, state)!
	outer := state + '/outer'
	mut qemu := if os.getenv('VINIX_QEMU_NETWORK') == '0' {
		['-nic', 'none']
	} else {
		['-netdev', 'user,id=net0', '-device', 'virtio-net-device,netdev=net0,mac=52:54:00:12:34:56']
	}
	if smp := os.getenv_opt('VINIX_QEMU_SMP') {
		qemu << ['-smp', smp]
	}
	if host.accelerator()[1] == 'tcg' {
		if cpu := os.getenv_opt('VINIX_QEMU_CPU') {
			qemu << ['-cpu', cpu]
		}
	}
	if params := os.getenv_opt('VINIX_QEMU_EXTRA') {
		qemu << hosttest.shell_split(params)!
	}
	println('==> Booting the outer Vinix guest')
	// The release ISO compresses its first module. The raw AArch64 test medium
	// preserves the USTAR bytes so even a kernel built before gzip support boots.
	outcome := hwhost.run_scenario(host, hwhost.Scenario{
		name:      'qemu-nested'
		arches:    ['aarch64']
		qemu:      qemu
		required:  [start_marker, pass_marker]
		forbidden: [fail_marker, 'V panic:']
		ending:    .poweroff
	}, hwhost.Run{
		kernel:     kernel
		guest:      os.dir(@FILE) + '/outer-init.sh'
		extras:     extras
		state:      outer
		timeout:    timeout
		memory_mib: memory
		keep:       keep
	})
	serial := outer + '/' + hwhost.serial_log_name(0)
	if output := os.getenv_opt('VINIX_QEMU_NESTED_LOG') {
		if os.is_file(serial) && os.abs_path(output) != serial {
			os.cp(serial, output)!
		}
	}
	if !outcome.passed {
		for line in outcome.tail {
			eprintln(line)
		}
		return error(outcome.reason)
	}
	println(hwhost.report(host.arch, outcome))
	println('==> ' + pass_marker)
}

fn main() {
	hwhost.watch_interrupts()
	run_nested() or {
		eprintln(err)
		exit(if hwhost.interrupted() { 130 } else { 1 })
	}
}
