// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn system_io_scenario(arch string) hwhost.Scenario {
	return disk_fixture_scenario(arch, 'system-io-report', 'system disk and network I/O under root and ordinary credentials',
		'HWTEST SYSTEM IO REPORT PASS')
}

fn disk_fixture_scenario(arch string, scenario string, about string, success string) hwhost.Scenario {
	name := '${scenario}-${arch.replace('_', '-')}'
	device := if arch == 'aarch64' { 'virtio-blk-device,drive=systemio' } else {
		'ide-hd,drive=systemio,bus=ide.0'
	}
	return hwhost.Scenario{
		name: name
		about: about
		arches: [arch]
		qemu: ['-drive', 'file={state}/system-io.raw,if=none,format=raw,id=systemio', '-device', device]
		disks: [hwhost.Disk{name: 'system-io.raw', size_mib: 8, header: 'VINIX-SYSTEM-IO-FIXTURE'}]
		required: ['HWTEST START ${name}', success, 'HWTEST PASS ${name}']
		ending: .poweroff
		timeout: 60
	}
}

fn process_group_interval_scenario(arch string) hwhost.Scenario {
	return disk_fixture_scenario(arch, 'process-group-interval', 'attributed CPU, block I/O, and pressure events in a verified process group',
		'HWTEST PROCESS GROUP INTERVAL PASS')
}

fn main() {
	mut binaries := []hwhost.RootBinary{}
	mut files := []hwhost.RootFile{}
	mut required := ['HWTEST START diagnostics', 'HWTEST DIAGNOSTICS FOLLOW PASS', 'HWTEST DIAGNOSTICS FILTER PASS',
		'HWTEST DIAGNOSTICS REPLAY PASS', 'HWTEST DIAGNOSTICS UPTIME PASS',
		'HWTEST DIAGNOSTICS RETAINED BOOT PASS', 'HWTEST DIAGNOSTICS PREVIOUS BOOT PASS',
		'HWTEST DIAGNOSTICS BOOT INVENTORY PASS', 'HWTEST DIAGNOSTICS TAIL PASS',
		'HWTEST DIAGNOSTICS FILTERED BOOTS PASS', 'HWTEST DIAGNOSTICS ADMIN TAIL PASS',
		'HWTEST DIAGNOSTICS COMPARE BOOTS PASS', 'HWTEST DIAGNOSTICS COMPARE UPTIME PASS',
		'HWTEST DIAGNOSTICS COMPARE CURRENT PREVIOUS PASS',
		'HWTEST DIAGNOSTICS COMPONENT EXPORT PASS', 'HWTEST DIAGNOSTICS RECENT EXPORT PASS',
		'HWTEST PASS diagnostics']
	if fixture := os.getenv_opt('VINIX_APP_DIAGNOSTICS_BINARY') {
		binaries << hwhost.RootBinary{source: fixture, path: 'usr/bin/vinix-app-diagnostics-fixture'}
		files << hwhost.RootFile{path: 'etc/passwd', text: 'root:x:0:0:root:/root:/bin/sh\nordinary:x:1000:1000:Ordinary:/home/ordinary:/bin/sh\n'}
		required.insert(1, 'HWTEST APP DIAGNOSTICS PASS')
	}
	suite := hwhost.Suite{
		name:         'diagnostics'
		guest:        'tests/diagnostics/guest'
		module_paths: ['.', 'tools/accounts']
		programs:     [hwhost.Program{
			source: 'desktop/services/diagnostics'
			path:   'usr/bin/vinix-diagnostics'
			flags:  ['-manualfree']
		}, hwhost.Program{
			source: 'tools/accounts/admin.v'
			path:   'usr/bin/vinix-admin'
		}]
		binaries:     binaries
		files:        files
		directories:  ['var/log', 'usr/libexec', 'home/ordinary:0700', 'tmp:1777']
		scenarios:    [hwhost.Scenario{
			name:     'diagnostics'
			about:    'system boot records, private session diagnostics, and redacted export'
			arches:   ['aarch64', 'x86_64']
			required: required
			ending:   .poweroff
			timeout:  if binaries.len == 0 { 35 } else { 90 }
		}, hwhost.Scenario{
			name:     'boot-status'
			about:    'structured outcomes from current and retained system boot probes'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START boot-status', 'HWTEST BOOT STATUS PASS',
			'HWTEST BOOT STATUS COMPARISON PASS', 'HWTEST BOOT HISTORY PASS', 'HWTEST BOOT COUNTS PASS',
			'HWTEST PASS boot-status']
			ending:   .poweroff
			timeout:  40
		}, hwhost.Scenario{
			name:     'journal-retention'
			about:    'count-only diagnostics file capacity and caller journal permissions'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START journal-retention', 'HWTEST JOURNAL RETENTION PASS', 'HWTEST PASS journal-retention']
			ending:   .poweroff
			timeout:  40
		}, hwhost.Scenario{
			name:     'journal-timeline'
			about:    'count-only journal timeline and comparison under the journal owner'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START journal-timeline', 'HWTEST JOURNAL TIMELINE PASS',
				'HWTEST JOURNAL TIMELINE COMPARISON PASS', 'HWTEST PASS journal-timeline']
			ending:   .poweroff
			timeout:  40
		}, hwhost.Scenario{
			name:     'memory-report'
			about:    'live memory and swap diagnostics as root and an ordinary account'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START memory-report', 'HWTEST MEMORY REPORT PASS', 'HWTEST PASS memory-report']
			ending:   .poweroff
			timeout:  40
		}, hwhost.Scenario{
			name:     'cpu-report'
			about:    'live system and per-CPU diagnostics as root and an ordinary account'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START cpu-report', 'HWTEST CPU REPORT PASS', 'HWTEST PASS cpu-report']
			ending:   .poweroff
			timeout:  85
		}, system_io_scenario('aarch64'), system_io_scenario('x86_64'), hwhost.Scenario{
			name:     'process-exit-report'
			about:    'caller-scoped final process resource counters, including successful exits'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START process-exit-report', 'HWTEST PROCESS EXIT REPORT PASS',
				'HWTEST PROCESS EXIT TOTALS PASS', 'HWTEST PASS process-exit-report']
			ending:   .poweroff
			timeout:  45
		}, hwhost.Scenario{
			name:     'process-group-report'
			about:    'live cgroup counters bound to a caller-inspectable process'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START process-group-report', 'HWTEST PROCESS GROUP PASS',
				'HWTEST PROCESS GROUP PLACEMENT PASS',
				'HWTEST PROCESS GROUP MEMORY PASS',
				'HWTEST PROCESS GROUP TOPOLOGY PASS',
				'HWTEST PASS process-group-report']
			ending:   .poweroff
			timeout:  45
		}, hwhost.Scenario{
			name:     'process-group-io-limits'
			about:    'local cgroup disk rates bound to a caller-inspectable process'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START process-group-io-limits', 'HWTEST PROCESS GROUP IO LIMITS PASS',
				'HWTEST PASS process-group-io-limits']
			ending:   .poweroff
			timeout:  45
		}, hwhost.Scenario{
			name:     'process-group-pressure'
			about:    'bounded notifications from a verified process resource group'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START process-group-pressure', 'HWTEST PROCESS GROUP PRESSURE PASS',
				'HWTEST PROCESS GROUP PRESSURE OBSERVATION PASS',
				'HWTEST PROCESS GROUP PRESSURE FILTER PASS',
				'HWTEST PROCESS GROUP PRESSURE EXPORT PASS',
				'HWTEST PASS process-group-pressure']
			ending:   .poweroff
			timeout:  70
		}, process_group_interval_scenario('aarch64'), process_group_interval_scenario('x86_64'), hwhost.Scenario{
			name:     'process-diagnostics'
			about:    'UID-scoped task snapshots, stacks and aggregate process failure and crash reports'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START process-diagnostics', 'HWTEST EXIT EXPORT PASS', 'HWTEST OBSERVE STACK PASS',
				'HWTEST PROCESS IO PASS', 'HWTEST PROCESS IO DELTA PASS', 'HWTEST PROCESS THREAD INVENTORY PASS',
				'HWTEST PROCESS PAGE FAULTS PASS', 'HWTEST PROCESS CPU PASS', 'HWTEST PROCESS RESIDENT PASS',
				'HWTEST PROCESS THREAD OBSERVATION PASS',
				'HWTEST OBSERVATION SUMMARY PASS',
				'HWTEST CRASH STACK PASS', 'HWTEST CRASH EXPORT PASS', 'HWTEST PASS process-diagnostics']
			ending:   .poweroff
			timeout:  90
		}, hwhost.Scenario{
			name:     'syscall-policy-crash'
			about:    'retained syscall-site stack for a seccomp process kill, limited to the eligible account'
			arches:   ['aarch64', 'x86_64']
			required: ['HWTEST START syscall-policy-crash', 'HWTEST SYSCALL POLICY CRASH PASS',
				'HWTEST SYSCALL POLICY CRASH EXPORT PASS', 'HWTEST PASS syscall-policy-crash']
			ending:   .poweroff
			timeout:  30
		}]
	}
	exit(hwhost.run_suite(suite, os.args[1..], @FILE))
}
