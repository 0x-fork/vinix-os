// SPDX-License-Identifier: GPL-2.0-or-later
module main

import json2
import os

#include <sys/mman.h>
#include <sys/mount.h>

fn C.getpagesize() int

const fault_pages = 32

struct GuestPageFaults {
	version      int @[required]
	pid          int @[required]
	minor_faults u64 @[required]
	major_faults u64 @[required]
	elapsed_ms   ?u64
}

fn touch_process_fault_pages() ! {
	length := usize(C.getpagesize() * fault_pages)
	memory := C.mmap(unsafe { nil }, length, C.PROT_READ | C.PROT_WRITE,
		C.MAP_PRIVATE | C.MAP_ANONYMOUS, -1, 0)
	if isize(memory) == -1 { return error('could not map page-fault workload') }
	unsafe { C.memset(memory, 0x53, length) }
	if C.munmap(memory, length) != 0 { return error('could not unmap page-fault workload') }
}

fn kernel_fault_stat(pid int) !string {
	mut file := os.open('/proc/${pid}/stat')!
	defer { file.close() }
	mut bytes := [1024]u8{}
	count := file.read_into_ptr(&bytes[0], bytes.len)!
	if count <= 0 || count >= bytes.len || bytes[count - 1] != `\n` {
		return error('incomplete procfs stat fixture')
	}
	return unsafe { tos(&bytes[0], count) }.clone()
}

fn kernel_fault_counts(pid int) ![2]u64 {
	text := kernel_fault_stat(pid)!
	command_end := text.last_index(') ') or { return error('missing procfs command delimiter') }
	fields := text[command_end + 2..].split(' ')
	if fields.len <= 9 { return error('missing procfs fault fields') }
	return [fields[7].u64(), fields[9].u64()]!
}

fn decode_page_faults(result os.Result, pid int) !GuestPageFaults {
	if result.exit_code != 0 { return error('page-fault command failed: ${result.output}') }
	view := json2.decode[GuestPageFaults](result.output, strict: true)!
	if view.version != 1 || view.pid != pid {
		return error('unexpected process page-fault report: ${result.output}')
	}
	return view
}

fn inspect_worker_page_faults(pid int, gate int, ready int) ! {
	before := kernel_fault_counts(pid)!
	direct := run(program, ['process-page-faults-json', pid.str()])
	alias := run(admin_program, ['diagnostics', 'process-page-faults-json', pid.str()])
	view := decode_page_faults(direct, pid)!
	if alias != direct || view.elapsed_ms != none || view.minor_faults != before[0]
		|| view.major_faults != before[1] {
		return error('cumulative page-fault reports disagreed with procfs')
	}
	mut sampler := start_observer(['process-page-faults-delta-json', pid.str(), '3'])
	defer { close_observer(mut sampler) }
	wait_for_diagnostics_sleep(mut sampler)!
	release_wait(gate, `f`)!
	awaiting_tid(ready)!
	require_wait_report(program, pid, pid, 1, ['inspect', pid.str()])!
	sampler.wait()
	result := os.Result{ exit_code: sampler.code, output: sampler.stdout_slurp() + sampler.stderr_slurp() }
	after := kernel_fault_counts(pid)!
	delta := decode_page_faults(result, pid)!
	if (delta.elapsed_ms or { u64(0) }) < 2900 || after[0] < before[0] || after[1] < before[1]
		|| delta.minor_faults != after[0] - before[0] || delta.major_faults != after[1] - before[1]
		|| delta.minor_faults < u64(fault_pages) || delta.major_faults != 0 {
		return error('page-fault interval did not match the anonymous page workload: ${result.output}')
	}
	idle := decode_page_faults(run(admin_program, ['diagnostics', 'process-page-faults-delta-json',
		pid.str(), '1']), pid)!
	if idle.minor_faults != 0 || idle.major_faults != 0 || (idle.elapsed_ms or { u64(0) }) < 900 {
		return error('idle page-fault interval did not preserve zeroes')
	}
}

fn check_no_page_fault_report(args []string) ! {
	mut child := start_observer(args)
	defer { close_observer(mut child) }
	child.wait()
	if child.code != 1 || child.stdout_slurp() != '' || child.stderr_slurp() == '' {
		return error('invalid or unavailable page-fault request produced a report')
	}
}

fn check_page_fault_bind_mount(pid int) ! {
	args := ['process-page-faults-json', pid.str()]
	decode_page_faults(run(program, args), pid)!
	for invalid in [['process-page-faults-json', '0'], ['process-page-faults-json', '1/../2'],
		['process-page-faults-delta-json', pid.str(), '0'], ['process-page-faults-delta-json', pid.str(), '11']] {
		check_no_page_fault_report(invalid)!
	}
	source := os.join_path('/tmp', 'proc-page-fault-fixture')
	stat := '/proc/${pid}/stat'
	os.write_file(source, kernel_fault_stat(pid)!)!
	defer { os.rm(source) or {} }
	if C.mount(source.str, stat.str, unsafe { nil }, u64(C.MS_BIND), unsafe { nil }) != 0 {
		return error('could not bind page-fault procfs fixture: errno ${C.errno}')
	}
	defer { C.umount2(stat.str, 0) }
	check_no_page_fault_report(args)!
}
