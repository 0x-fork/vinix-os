// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.activityproc
import time

const process_page_faults_syntax = 'process-page-faults-json PID'
const process_page_faults_delta_syntax = 'process-page-faults-delta-json PID SECONDS'

struct ProcessPageFaultReport {
	version      int = 1
	pid          int
	minor_faults u64
	major_faults u64
	elapsed_ms   ?u64
}

struct ProcessPageFaultSample {
	identity u64
	at_ns    u64
	report   ProcessPageFaultReport
}

// Reading auxv invokes the kernel's protected process-inspection check.
fn check_fault_inspection(auxv int) ! {
	mut byte := u8(0)
	defer { clear_task_bytes(&byte, 1) }
	if C.diagnostics_pread(auxv, &byte, 1, 0) < 0 {
		return task_read_error('page-fault access', C.errno)
	}
}

fn capture_process_page_faults(pid int) !ProcessPageFaultSample {
	proc_fd := open_inspection_procfs()!
	defer { C.close(proc_fd) }
	directory := pid.str()
	defer { unsafe { directory.free() } }
	status_fd := open_inspection_entry(proc_fd, directory, 'status')!
	defer { C.close(status_fd) }
	before := live_process_identity(pid, read_task_status(status_fd)!)!
	auxv_fd := open_inspection_entry(proc_fd, directory, 'auxv')!
	defer { C.close(auxv_fd) }
	check_fault_inspection(auxv_fd)!
	stat_fd := open_inspection_entry(proc_fd, directory, 'stat')!
	defer { C.close(stat_fd) }
	mut stat := [1024]u8{}
	defer { clear_task_bytes(&stat[0], uint(stat.len)) }
	count := C.diagnostics_pread(stat_fd, &stat[0], stat.len, 0)
	if count < 0 { return task_read_error('page-fault counters', C.errno) }
	at_ns := time.sys_mono_now()
	check_fault_inspection(auxv_fd)!
	after := live_process_identity(pid, read_task_status(status_fd)!)!
	if before != after { return error('process changed during page-fault inspection') }
	counts := activityproc.parse_process_page_faults(unsafe { tos(&stat[0], count) }, pid) or {
		return error('invalid process page-fault counters')
	}
	return ProcessPageFaultSample{
		identity: before
		at_ns:    at_ns
		report:   ProcessPageFaultReport{
			pid:          pid
			minor_faults: counts.minor
			major_faults: counts.major
		}
	}
}

fn read_process_page_faults(args []string) !ProcessPageFaultReport {
	if args.len != 1 { return error('usage: vinix-diagnostics ${process_page_faults_syntax}') }
	return capture_process_page_faults(positive_id(args[0])!)!.report
}

fn process_page_fault_delta(before ProcessPageFaultSample, after ProcessPageFaultSample) !ProcessPageFaultReport {
	if before.identity == 0 || before.identity != after.identity || before.report.pid != after.report.pid {
		return error('process changed between page-fault samples')
	}
	if after.at_ns <= before.at_ns || after.at_ns - before.at_ns < u64(time.millisecond) {
		return error('process page-fault sampling clock did not advance')
	}
	if after.report.minor_faults < before.report.minor_faults || after.report.major_faults < before.report.major_faults {
		return error('process page-fault counters went backwards')
	}
	return ProcessPageFaultReport{
		pid:          after.report.pid
		minor_faults: after.report.minor_faults - before.report.minor_faults
		major_faults: after.report.major_faults - before.report.major_faults
		elapsed_ms:   (after.at_ns - before.at_ns) / u64(time.millisecond)
	}
}

fn sample_process_page_faults(args []string) !ProcessPageFaultReport {
	pid, seconds := parse_process_counter_interval(args, process_page_faults_delta_syntax, 'page-fault')!
	before := capture_process_page_faults(pid)!
	time.sleep(seconds * time.second)
	after := capture_process_page_faults(pid)!
	return process_page_fault_delta(before, after)
}
