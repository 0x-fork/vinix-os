// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.activityproc
import os

fn test_activity_inspector_command_preserves_argument_boundaries() {
	command := activity_inspector_command("/bin/worker\x00--mode\x00two words\x00it's\x00\x00")
	defer { unsafe { command.free() } }
	assert command == "/bin/worker --mode 'two words' 'it'\\''s' ''"
	assert activity_inspector_command('') == ''
}

fn test_activity_inspector_wraps_utf8_details_and_bounds_keyboard_scroll() {
	mut inspector := ActivityInspector{ width: 240, status_available: true, command_available: true, memory_available: true, files_available: true }
	defer { inspector.close() }
	inspector.command = 'worker --argument-with-long-text Привет ещё текст'.clone()
	inspector.status = 'State:\tR (running)\nUid:\t501\nThreads:\t3'.clone()
	inspector.maps = '00000000-00001000 rw-p 00000000 00:00 0 [heap]'.clone()
	inspector.smaps = 'Rss: 4 kB\nPrivate_Dirty: 4 kB\nShared_Clean: 0 kB'.clone()
	inspector.files = '0: /dev/tty\n1: pipe:[123]\n2: socket:[456]'.clone()
	inspector.rebuild_lines()
	assert inspector.overview_lines.len > 3
	assert inspector.memory_lines.len >= 5
	assert inspector.file_lines.len >= 3
	tree := inspector.build(340, 218)
	free_tree(tree)
	assert inspector.visible_rows == 5
	inspector.key_input('\x1b[F')
	assert inspector.scroll == inspector.overview_lines.len - 5
	inspector.key_input('\x1b[H')
	assert inspector.scroll == 0
	assert inspector.handle(activity_inspect_memory)
	assert inspector.tab == .memory && inspector.scroll == 0
	assert inspector.handle(activity_inspect_files)
	assert inspector.tab == .files && inspector.scroll == 0
	assert !inspector.handle('unrelated')
}

fn test_activity_inspector_reports_missing_proc_data_truthfully() {
	mut inspector := ActivityInspector{oom_adjustment: 100, limits: activityproc.ProcessLimits{
		open_files: activityproc.ResourceLimits{}, address_space: activityproc.ResourceLimits{}
	}, locked_bytes: 4096, security: activityproc.ProcessSecurity{filter_count: 1}}
	defer { inspector.close() }
	inspector.sample(2147483647)
	assert inspector.pid == 2147483647
	assert !inspector.status_available
	assert !inspector.command_available
	assert !inspector.memory_available
	assert !inspector.files_available
	assert inspector.oom_adjustment == none
	assert inspector.limits == activityproc.ProcessLimits{}
	assert inspector.locked_bytes == none
	assert inspector.security == activityproc.ProcessSecurity{}
	assert inspector.error == tr('activity.inspector.unavailable')
	assert inspector.command == '' && inspector.executable == ''
	assert inspector.overview_lines.len > 0
	assert inspector.memory_lines.len > 0
	assert inspector.file_lines.len > 0
}

fn test_activity_inspector_open_file_limits_parse_the_proc_columns() ! {
	kernel_row := 'Limit                     Soft Limit           Hard Limit           Units     \n' +
		'Max processes             65535                65535                processes \n' +
		'Max open files            1024                 1048576              files     \n' +
		'Max locked memory         unlimited            unlimited            bytes     \n'
	assert activityproc.process_limits(kernel_row).open_files? == activityproc.ResourceLimits{
		soft: activityproc.ResourceLimit{value: 1024}
		hard: activityproc.ResourceLimit{value: 1048576}
	}
	assert activityproc.process_limits('Max open files\t0\t0\tfiles\n').open_files? == activityproc.ResourceLimits{}
	assert activityproc.process_limits('Max open files 18446744073709551615 unlimited files\n').open_files? ==
		activityproc.ResourceLimits{
		soft: activityproc.ResourceLimit{value: max_u64}
		hard: activityproc.ResourceLimit{unlimited: true}
	}
	assert activityproc.process_limits('Max open files unlimited unlimited files\n').open_files? ==
		activityproc.ResourceLimits{
		soft: activityproc.ResourceLimit{unlimited: true}
		hard: activityproc.ResourceLimit{unlimited: true}
	}
	for malformed in ['', 'Max processes 2 3 processes\n', 'Max open files 1 2 files', 'Max open files\n',
		'Max open files 1 files\n', 'Max open files +1 2 files\n', 'Max open files 1 -2 files\n',
		'Max open files 18446744073709551616 unlimited files\n', 'Max open files unlimited 2 files\n',
		'Max open files 3 2 files\n', 'Max open files 1 2 bytes\n', 'Max open files 1 2 files extra\n',
		'Max open files 1 2 files\x00\n', 'Max open files 1 unlimitedfiles\n',
		'Max open files 1 2 files\n\tMax open files bad\n', 'Max open files 1 2 files\nMax open files 1 2 files\n',
		'Max open files 1 2 files\nMax processes'] {
		assert activityproc.process_limits(malformed).open_files == none, malformed
	}
}

fn test_activity_inspector_memory_limits_are_independent_and_locked_bytes_are_exact() ! {
	limits := activityproc.process_limits('Max open files 8 9 files\n' +
		'Max locked memory 0 unlimited bytes\nMax address space 104857600 209715200 bytes\n')
	assert (limits.open_files?).soft.value == 8
	assert limits.locked_memory? == activityproc.ResourceLimits{
		hard: activityproc.ResourceLimit{unlimited: true}
	}
	assert limits.address_space? == activityproc.ResourceLimits{
		soft: activityproc.ResourceLimit{value: 104857600}
		hard: activityproc.ResourceLimit{value: 209715200}
	}
	for locked_row in ['Max locked memory 0 0 bytes\nMax locked memory 1 1 bytes\n',
		'Max locked memory 1 0 bytes\n', 'Max locked memory unlimited 1 bytes\n',
		'Max locked memory 0 0 files\n', 'Max locked memory 0 0 bytes extra\n'] {
		partial := activityproc.process_limits('Max open files 0 0 files\n${locked_row}Max address space 0 0 bytes\n')
		assert partial.locked_memory == none, locked_row
		assert partial.open_files? == activityproc.ResourceLimits{}
		assert partial.address_space? == activityproc.ResourceLimits{}
	}
	assert activityproc.locked_memory_bytes('Name:\tworker\nVmLck:\t0 kB\n')? == 0
	assert activityproc.locked_memory_bytes('VmLck:\t4 kB\nVmLckExtra:\t100 kB\n')? == 4096
	for malformed in ['', 'VmLck: 1 kB', 'VmLck: 1\n', 'VmLck: 1 B\n', 'VmLck: 1 kb\n',
		'VmLck: -1 kB\n', 'VmLck: 1 kB junk\n', 'VmLck: 18014398509481984 kB\n',
		'VmLck: 1 kB\nVmLck: 0 kB\n', 'VmLck: invalid\nVmLck: 0 kB\n'] {
		assert activityproc.locked_memory_bytes(malformed) == none, malformed
	}
}

fn test_activity_inspector_open_file_limits_show_only_live_verified_details() {
	mut app := ActivityApp{}
	defer { app.close_app() }
	app.inspector.pid = 42
	app.inspector.accounting_id = 25
	app.inspector.width = 700
	app.inspector.tab = .files
	app.inspector.files_available = true
	app.inspector.files = '0: /dev/tty'.clone()
	app.inspector.rebuild_lines()
	assert app.inspector.file_lines[0] == 'Soft open-file limit: Unavailable'
	assert app.inspector.file_lines[1] == 'Hard open-file limit: Unavailable'
	app.inspector.limits = activityproc.ProcessLimits{open_files: activityproc.ResourceLimits{
		hard: activityproc.ResourceLimit{unlimited: true}
	}}
	app.inspector.rebuild_lines()
	assert app.inspector.file_lines[0] == 'Soft open-file limit: 0'
	assert app.inspector.file_lines[1] == 'Hard open-file limit: Unlimited'
	assert '0: /dev/tty' in app.inspector.file_lines

	app.inspector.tab = .memory
	app.inspector.memory_available = true
	app.inspector.maps = '[heap]'.clone()
	app.inspector.smaps = 'Rss: 4 kB'.clone()
	assert app.inspector.memory_lines[0] == 'Locked memory: Unavailable'
	app.inspector.locked_bytes = 0
	app.inspector.limits = activityproc.process_limits('Max locked memory 4096 8192 bytes\n' +
		'Max address space unlimited unlimited bytes\n')
	app.inspector.rebuild_lines()
	assert app.inspector.memory_lines[..5] == [
		'Locked memory: 0 B',
		'Soft locked-memory limit: 4096 B',
		'Hard locked-memory limit: 8192 B',
		'Soft address-space limit: Unlimited',
		'Hard address-space limit: Unlimited',
	]
	assert '[heap]' in app.inspector.memory_lines
	app.inspector.locked_bytes = 4096
	app.inspector.limits = activityproc.process_limits('Max address space 0 0 bytes\nMax open files 0 unlimited files\n')
	app.inspector.rebuild_lines()
	assert app.inspector.memory_lines[0] == 'Locked memory: 4096 B'
	assert app.inspector.memory_lines[1] == 'Soft locked-memory limit: Unavailable'
	assert app.inspector.memory_lines[3] == 'Soft address-space limit: 0 B'
	assert app.inspector.memory_lines[4] == 'Hard address-space limit: 0 B'

	// A fresh process table has handed the same PID to a different process.
	app.monitor.rows << ActivityRow{pid: 42, accounting_id: 26}
	app.refresh_inspector()
	assert app.inspector.exited
	assert app.inspector.limits == activityproc.ProcessLimits{}
	assert app.inspector.locked_bytes == none
	assert app.inspector.file_lines == ['0: /dev/tty']
	assert app.inspector.memory_lines == ['Memory maps:', '[heap]', 'Memory details (kB):', 'Rss: 4 kB']
}

fn test_activity_inspector_parses_filesystem_ids_and_octal_umask_independently() ! {
	status := activityproc.process_status('VinixAccountingId:\t19\nUid:\t11\t22\t33\t0\n' +
		'Gid:\t1\t2\t3\t4294967295\nUmask:\t0026\n')
	assert status.accounting_id? == 19
	assert status.filesystem_credentials.uid? == 0
	assert status.filesystem_credentials.gid? == max_u32
	assert status.filesystem_credentials.umask? == 0o26
	assert status.inspected_details(0).filesystem_credentials == activityproc.ProcessFilesystemCredentials{}
	for invalid in ['Uid: 1 2 3', 'Uid: 1 2 3 4 5', 'Uid: 1 2 3 -1', 'Uid: 1 2 3 4294967296',
		'Uid: 1 2a 3 4', 'Uid:1 2 3 4', 'Uid: 1 2 3 04', 'Uid: 1 2 3 4\nUid: 1 2 3 4'] {
		parsed := activityproc.process_status('${invalid}\nGid: 1 2 3 4\nUmask: 00\n')
		assert parsed.filesystem_credentials.uid == none, invalid
		assert parsed.filesystem_credentials.gid? == 4
		assert parsed.filesystem_credentials.umask? == 0
	}
	for invalid in ['Umask:', 'Umask: 0088', 'Umask: 1777', 'Umask: 00000', 'Umask: 00 22',
		'Umask: 0000\nUmask: 0000'] {
		assert activityproc.process_status('${invalid}\n').filesystem_credentials.umask == none, invalid
	}
	for zero in ['0', '00', '0000'] {
		assert activityproc.process_status('Umask:\t${zero}\n').filesystem_credentials.umask? == 0
	}
	assert activityproc.process_status('Umask: 0000').filesystem_credentials.umask == none
}

fn test_activity_inspector_shows_and_retires_verified_filesystem_credentials() {
	mut app := ActivityApp{}
	defer { app.close_app() }
	app.inspector.pid = 42
	app.inspector.accounting_id = 25
	app.inspector.width = 700
	app.inspector.tab = .files
	app.inspector.files_available = true
	app.inspector.files = '0: /dev/tty'.clone()
	app.inspector.rebuild_lines()
	assert app.inspector.file_lines[2..5] == ['Filesystem UID: Unavailable',
		'Filesystem GID: Unavailable', 'File creation mask: Unavailable']
	app.inspector.file_credentials = activityproc.ProcessFilesystemCredentials{
		uid: 0, gid: 1234, umask: 0o26
	}
	app.inspector.rebuild_lines()
	assert app.inspector.file_lines[2..6] == ['Filesystem UID: 0', 'Filesystem GID: 1234',
		'File creation mask: 0026', '0: /dev/tty']
	app.inspector.file_credentials = activityproc.ProcessFilesystemCredentials{
		uid: 0, gid: 1234, umask: 0
	}
	app.inspector.rebuild_lines()
	assert 'File creation mask: 0000' in app.inspector.file_lines
	app.monitor.rows << ActivityRow{pid: 42, accounting_id: 26}
	app.refresh_inspector()
	assert app.inspector.exited
	assert app.inspector.file_credentials == activityproc.ProcessFilesystemCredentials{}
	assert app.inspector.file_lines == ['0: /dev/tty']
}

fn test_activity_inspector_oom_adjustment_accepts_only_in_range_proc_values() ! {
	assert activity_oom_adjustment('-1000\n')? == -1000
	assert activity_oom_adjustment('-81\n')? == -81
	assert activity_oom_adjustment('0\n')? == 0
	assert activity_oom_adjustment('207\n')? == 207
	assert activity_oom_adjustment('1000\n')? == 1000
	for malformed in ['', '0', '-\n', '\n', ' 1\n', '2\r\n', '+7\n', '7 \n', '7a\n', '1\n2\n',
		'-1001\n', '1001\n', '99999\n', '9999999\n', '-0\n', '01\n', '0\x00\n'] {
		assert activity_oom_adjustment(malformed) == none, malformed
	}
}

fn test_activity_inspector_process_security_fields_are_independent_and_strict() ! {
	base := activityproc.process_status('Name:\tworker\nVinixAccountingId:\t42\n' +
		'NoNewPrivs:\t0\nSeccomp:\t0\nSeccomp_filters:\t0\n')
	assert base.accounting_id? == 42
	assert base.security.no_new_privileges? == false
	assert base.security.seccomp_mode? == .disabled
	assert base.security.filter_count? == 0
	strict := activityproc.process_status('Seccomp:\t1\nSeccomp_filters:\t0\n')
	assert strict.security.seccomp_mode? == .strict
	assert strict.security.filter_count? == 0
	assert strict.security.no_new_privileges == none
	for bad_privilege in ['2', '-1', '1 garbage', '01', '', '1\x00'] {
		partial := activityproc.process_status('NoNewPrivs: ${bad_privilege}\nSeccomp: 2\nSeccomp_filters: 3\n')
		assert partial.security.no_new_privileges == none, bad_privilege
		assert partial.security.seccomp_mode? == .filter
		assert partial.security.filter_count? == 3
	}
	for bad_filter in ['-1', '18446744073709551616', '1 2', '3\r', '', '3x'] {
		partial := activityproc.process_status('NoNewPrivs:\t1\nSeccomp: 4\nSeccomp_filters: ${bad_filter}\n')
		assert partial.security.no_new_privileges? == true
		assert partial.security.seccomp_mode == none
		assert partial.security.filter_count == none, bad_filter
	}
	duplicates := activityproc.process_status('VinixAccountingId: 42\nVinixAccountingId: 42\n' +
		'NoNewPrivs: 0\nNoNewPrivs: 0\nSeccomp: invalid\nSeccomp: 2\n' +
		'Seccomp_filters: 3\nSeccomp_filters: 4\n')
	assert duplicates == activityproc.ProcessStatus{}
	assert activityproc.process_status('VinixAccountingId: 0\n').accounting_id == none
	assert activityproc.process_status('Seccomp: 0\nSeccomp_filters: 0') == activityproc.ProcessStatus{}
	assert activityproc.process_status('a'.repeat(activity_inspect_limit) + '\n') == activityproc.ProcessStatus{}
}

fn test_activity_inspector_overview_security_rows_disappear_after_pid_reuse() {
	mut app := ActivityApp{}
	defer { app.close_app() }
	app.inspector.pid = 42
	app.inspector.accounting_id = 25
	app.inspector.width = 700
	app.inspector.status_available = true
	app.inspector.status = 'Name: worker\n'.clone()
	app.inspector.rebuild_lines()
	assert app.inspector.overview_lines[..3] == [
		'No new privileges: Unavailable', 'Seccomp mode: Unavailable', 'Seccomp filters: Unavailable',
	]
	app.inspector.security = activityproc.process_status('NoNewPrivs: 0\nSeccomp: 0\nSeccomp_filters: 0\n').security
	app.inspector.rebuild_lines()
	assert app.inspector.overview_lines[..3] == ['No new privileges: Off', 'Seccomp mode: Off', 'Seccomp filters: 0']
	app.inspector.security = activityproc.process_status('NoNewPrivs: 1\nSeccomp: 2\nSeccomp_filters: 3\n').security
	app.inspector.rebuild_lines()
	assert app.inspector.overview_lines[..3] == ['No new privileges: On', 'Seccomp mode: Filter', 'Seccomp filters: 3']
	app.monitor.rows << ActivityRow{pid: 42, accounting_id: 26}
	app.refresh_inspector()
	assert app.inspector.exited
	assert app.inspector.security == activityproc.ProcessSecurity{}
	assert app.inspector.overview_lines[0] == 'Executable:'
}

fn test_activity_inspector_parses_independent_fixed_width_capability_masks() ! {
	status := activityproc.process_status('VinixAccountingId:\t42\nCapInh:\t0000000000000000\n' +
		'CapPrm:\t000001ffffffffff\nCapEff:\t0000010000000400\nCapBnd:\tFFFFFFFFFFFFFFFF\n' +
		'CapAmb:\t000000000000000a \t\n')
	assert status.accounting_id? == 42
	assert status.capabilities.inheritable? == 0
	assert status.capabilities.permitted? == u64(0x1ffffffffff)
	assert status.capabilities.effective? == u64(0x10000000400)
	assert status.capabilities.bounding? == max_u64
	assert status.capabilities.ambient? == 10
	for invalid in ['0', '00000000000000000', '0x00000000000000', '000000000000000g',
		'0000000000000000 extra', '0000000000000000\r', '+000000000000000'] {
		parsed := activityproc.process_status('CapEff: ${invalid}\nCapAmb: 0000000000000000\n')
		assert parsed.capabilities.effective == none, invalid
		assert parsed.capabilities.ambient? == 0
	}
	duplicate := activityproc.process_status('CapEff: 0000000000000001\nCapEff: 0000000000000001\n')
	assert duplicate.capabilities == activityproc.ProcessCapabilities{}
	assert activityproc.process_status('CapEff: 0000000000000001').capabilities == activityproc.ProcessCapabilities{}
	assert status.inspected_capabilities(-1) == activityproc.ProcessCapabilities{}
}

fn test_activity_inspector_renders_capability_masks_until_pid_reuse() {
	mut app := ActivityApp{}
	defer { app.close_app() }
	app.inspector.pid = 42
	app.inspector.accounting_id = 25
	app.inspector.width = 700
	app.inspector.capabilities = activityproc.ProcessCapabilities{
		effective:  u64(0)
		permitted:  u64(0x10000000400)
		bounding:   max_u64
	}
	app.inspector.rebuild_lines()
	assert 'Inheritable capabilities: Unavailable' in app.inspector.overview_lines
	assert 'Effective capabilities: 0000000000000000' in app.inspector.overview_lines
	assert 'Permitted capabilities: 0000010000000400' in app.inspector.overview_lines
	assert 'Bounding capabilities: ffffffffffffffff' in app.inspector.overview_lines
	assert 'Ambient capabilities: Unavailable' in app.inspector.overview_lines
	app.monitor.rows << ActivityRow{pid: 42, accounting_id: 26}
	app.refresh_inspector()
	assert app.inspector.exited
	assert app.inspector.capabilities == activityproc.ProcessCapabilities{}
	assert !app.inspector.overview_lines.any(it.starts_with('Effective capabilities:'))
}

fn test_activity_inspector_formats_live_leader_affinity_and_clears_it_on_reuse() {
	assert activityproc.cpu_affinity_text(u64(1)) == '0'
	assert activityproc.cpu_affinity_text(~u64(0)) == '0-63'
	mask := u64(0b11101) | (u64(3) << 62)
	assert activityproc.cpu_affinity_text(mask) == '0,2-4,62-63'
	assert activityproc.process_cpu_affinity(0) == none
	mut app := ActivityApp{}
	defer { app.close_app() }
	app.inspector.pid = 42
	app.inspector.accounting_id = 25
	app.inspector.width = 700
	app.inspector.rebuild_lines()
	assert 'Leader CPU affinity: Unavailable' in app.inspector.overview_lines
	app.inspector.cpu_affinity = mask
	app.inspector.rebuild_lines()
	assert 'Leader CPU affinity: 0,2-4,62-63' in app.inspector.overview_lines
	app.monitor.rows << ActivityRow{pid: 42, accounting_id: 26}
	app.refresh_inspector()
	assert app.inspector.exited
	assert app.inspector.cpu_affinity == none
	assert !app.inspector.overview_lines.any(it.starts_with('Leader CPU affinity:'))
}

fn activity_scheduling_stat(nice string, priority string, policy string) string {
	return '42 (work) S\nchild) S 1 42 42 0 -1 0 0 0 0 0 1 2 0 0 20 ${nice}' +
		' 1 0 42 0 2 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 ${priority} ${policy}\n'
}

fn test_activity_inspector_parses_live_leader_scheduling_from_numbered_stat_fields() ! {
	default := activity_scheduling_stat('0', '0', '0')
	assert activityproc.parse_leader_scheduling(default, 42)? == activityproc.LeaderScheduling{}
	assert activityproc.parse_leader_scheduling(activity_scheduling_stat('-20', '99', '2'), 42)? ==
		activityproc.LeaderScheduling{policy: .round_robin, nice: -20, realtime_priority: 99}
	assert activityproc.parse_leader_scheduling(activity_scheduling_stat('19', '0', '3'), 42)? ==
		activityproc.LeaderScheduling{policy: .batch, nice: 19}
	assert activityproc.parse_leader_scheduling(default, 43) == none
	assert activityproc.parse_leader_scheduling(default.replace('child) S ', 'child) Z '), 42) == none
	assert activityproc.parse_leader_scheduling(default.trim_space(), 42) == none
	assert activityproc.parse_leader_scheduling(default.replace(' 1 0 42 ', ' 1\n0 42 '), 42) == none
	assert activityproc.parse_leader_scheduling(default.replace(' 1 0 42 ', ' 1 0  42 '), 42) == none
	assert activityproc.parse_leader_scheduling(default.replace('work', 'x'.repeat(1024)), 42) == none
	assert activityproc.process_leader_scheduling(0) == none
	for nice in ['20', '-21', '-0', '+1', '18446744073709551616', '1a', ''] {
		assert activityproc.parse_leader_scheduling(activity_scheduling_stat(nice, '0', '0'), 42) == none, nice
	}
	for policy in ['4', '7', '4294967296', '-1', ''] {
		assert activityproc.parse_leader_scheduling(activity_scheduling_stat('0', '0', policy), 42) == none, policy
	}
	for priority in ['0', '100', '-1', '+1'] {
		assert activityproc.parse_leader_scheduling(activity_scheduling_stat('0', priority, '1'), 42) == none, priority
	}
	assert activityproc.parse_leader_scheduling(activity_scheduling_stat('0', '1', '0'), 42) == none
}

fn test_activity_inspector_shows_and_clears_live_leader_scheduling() {
	mut app := ActivityApp{}
	defer { app.close_app() }
	app.inspector.pid = 42
	app.inspector.accounting_id = 25
	app.inspector.width = 700
	app.inspector.rebuild_lines()
	assert 'Leader scheduling policy: Unavailable' in app.inspector.overview_lines
	assert 'Leader nice value: Unavailable' in app.inspector.overview_lines
	assert 'Leader real-time priority: Unavailable' in app.inspector.overview_lines
	app.inspector.leader_scheduling = activityproc.LeaderScheduling{}
	app.inspector.rebuild_lines()
	assert 'Leader scheduling policy: SCHED_OTHER' in app.inspector.overview_lines
	assert 'Leader nice value: 0' in app.inspector.overview_lines
	assert 'Leader real-time priority: 0' in app.inspector.overview_lines
	app.inspector.leader_scheduling = activityproc.LeaderScheduling{policy: .fifo, nice: -7, realtime_priority: 12}
	app.inspector.rebuild_lines()
	assert 'Leader scheduling policy: SCHED_FIFO' in app.inspector.overview_lines
	assert 'Leader nice value: -7' in app.inspector.overview_lines
	assert 'Leader real-time priority: 12' in app.inspector.overview_lines
	app.monitor.rows << ActivityRow{pid: 42, accounting_id: 26}
	app.refresh_inspector()
	assert app.inspector.exited
	assert app.inspector.leader_scheduling == none
	assert !app.inspector.overview_lines.any(it.starts_with('Leader '))
}

fn test_activity_inspector_requires_a_readable_matching_second_identity() {
	assert activity_inspector_identity_verified(25, 25, 25, true)
	assert !activity_inspector_identity_verified(25, 25, 25, false)
	assert !activity_inspector_identity_verified(25, 25, 0, false)
	assert !activity_inspector_identity_verified(25, 25, 0, true)
	assert !activity_inspector_identity_verified(25, 25, 26, true)
	assert !activity_inspector_identity_verified(25, 0, 25, true)
	assert !activity_inspector_identity_verified(0, 0, 0, true)
}

fn test_activity_inspector_parses_process_fault_counts_without_child_counts() ! {
	stat := '42 (worker) R \n name)) S 1 42 42 0 -1 0 18446744073709551615 789 17 91 0 0\n'
	faults := activityproc.parse_process_page_faults(stat, 42) or { return error('valid process stat sample') }
	assert faults == activityproc.ProcessPageFaults{minor: max_u64, major: 17}
	zero := stat.replace('18446744073709551615 789 17 91', '0 789 0 91')
	assert activityproc.parse_process_page_faults(zero, 42)? == activityproc.ProcessPageFaults{}
	assert activityproc.parse_process_page_faults(stat, 43) == none
	assert activityproc.parse_process_page_faults(stat.replace('name)) S', 'name)) Z'), 42) == none
	assert activityproc.parse_process_page_faults(stat.replace('name', 'x'.repeat(1024)), 42) == none
	assert activityproc.parse_process_page_faults(stat.trim_space(), 42) == none
	assert activityproc.parse_process_page_faults(stat.replace(' 91 0 0', ''), 42) == none
	assert activityproc.parse_process_page_faults(stat.replace(' 17 ', ' -17 '), 42) == none
	assert activityproc.parse_process_page_faults(stat.replace(' 17 ', '  17 '), 42) == none
	assert activityproc.parse_process_page_faults(stat.replace('18446744073709551615', '18446744073709551616'), 42) == none
	assert activityproc.process_page_faults(0) == none
}

fn test_activity_inspector_shows_live_fault_counts_and_clears_them_when_pid_is_reused() {
	mut app := ActivityApp{}
	defer { app.close_app() }
	app.inspector.pid = 42
	app.inspector.accounting_id = 25
	app.inspector.width = 700
	app.inspector.rebuild_lines()
	assert 'Minor page faults: Unavailable' in app.inspector.memory_lines
	assert 'Major page faults: Unavailable' in app.inspector.memory_lines
	app.inspector.page_faults = activityproc.ProcessPageFaults{minor: 18446744073709551615}
	app.inspector.rebuild_lines()
	assert 'Minor page faults: 18446744073709551615' in app.inspector.memory_lines
	assert 'Major page faults: 0' in app.inspector.memory_lines
	app.monitor.rows << ActivityRow{pid: 42, accounting_id: 26}
	app.refresh_inspector()
	assert app.inspector.exited
	assert app.inspector.page_faults == none
	assert !app.inspector.memory_lines.any(it.starts_with('Minor page faults:'))
	assert !app.inspector.memory_lines.any(it.starts_with('Major page faults:'))
}

fn test_activity_inspector_export_contains_selected_process_data() {
	mut inspector := ActivityInspector{
		pid:        42
		pid_text:   '42'.clone()
		executable: '/bin/worker'.clone()
		command:    '/bin/worker --task'.clone()
		status:     'Name: worker\nState: S'.clone()
		maps:       '0000-1000 rw-p [heap]'.clone()
		smaps:      'Rss: 4 kB'.clone()
		statm:      '1 1 0'.clone()
		files:      '0: /dev/tty'.clone()
		limits:     activityproc.process_limits('Max open files 12345 23456 files\n' +
			'Max locked memory 34567 45678 bytes\nMax address space 56789 67890 bytes\n')
		locked_bytes: 98304
		page_faults: activityproc.ProcessPageFaults{minor: 13579024, major: 24680135}
		cpu_affinity: 3
		leader_scheduling: activityproc.LeaderScheduling{policy: .round_robin, nice: -7, realtime_priority: 91}
		security: activityproc.ProcessSecurity{no_new_privileges: true, seccomp_mode: .filter, filter_count: 654321}
		capabilities: activityproc.ProcessCapabilities{effective: u64(0x9ee999)}
	}
	defer { inspector.close() }
	home := os.join_path(os.temp_dir(), 'vinix-activity-inspector-test')
	defer { unsafe { home.free() } }
	os.mkdir_all(home)!
	path := os.join_path(home, 'Activity-Monitor-42.txt')
	defer {
		os.rm(path) or {}
		os.rmdir(home) or {}
		unsafe { path.free() }
	}
	assert inspector.export_report(home)
	report := os.read_file(path)!
	defer { unsafe { report.free() } }
	assert report.contains('PID: 42')
	assert report.contains('/bin/worker --task')
	assert report.contains('Rss: 4 kB')
	assert report.contains('0: /dev/tty')
	assert !report.contains('12345') && !report.contains('23456')
	assert !report.contains('34567') && !report.contains('45678')
	assert !report.contains('56789') && !report.contains('67890') && !report.contains('98304')
	assert !report.contains('No new privileges:') && !report.contains('Seccomp mode:')
	assert !report.contains('Leader CPU affinity:')
	assert !report.contains('SCHED_RR') && !report.contains('Leader scheduling policy:')
	assert !report.contains('654321')
	assert !report.contains('Effective capabilities:') && !report.contains('9ee999')
	assert !report.contains('13579024') && !report.contains('24680135')
	assert inspector.export_status != ''
}
