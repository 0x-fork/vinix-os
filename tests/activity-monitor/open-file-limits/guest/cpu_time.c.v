// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activityproc
import math
import os
import time

struct C.timeval {
	tv_sec  i64
	tv_usec i64
}

const guest_stat_tick_ns = u64(10_000_000)
const guest_user_target_ns = u64(60_000_000)
const guest_system_target_ns = u64(40_000_000)

fn cpu_usage_times(who i32) !activityproc.ProcessCpuTimes {
	mut usage := C.rusage{}
	if C.getrusage(who, &usage) != 0 { return error('read split CPU time with getrusage') }
	return activityproc.ProcessCpuTimes{
		user_ns:   u64(usage.ru_utime.tv_sec) * 1_000_000_000 + u64(usage.ru_utime.tv_usec) * 1_000
		system_ns: u64(usage.ru_stime.tv_sec) * 1_000_000_000 + u64(usage.ru_stime.tv_usec) * 1_000
	}
}

fn split_cpu_thread(context voidptr) voidptr {
	mut usage := cpu_usage_times(C.RUSAGE_THREAD) or { return voidptr(1) }
	user_end := usage.user_ns + guest_user_target_ns
	deadline := time.sys_mono_now() + 4_000_000_000
	mut result := u64(os.getpid())
	for usage.user_ns < user_end {
		for _ in 0 .. 65_536 {
			result ^= result << 13
			result ^= result >> 7
			result ^= result << 17
		}
		if time.sys_mono_now() >= deadline { return voidptr(2) }
		usage = cpu_usage_times(C.RUSAGE_THREAD) or { return voidptr(1) }
	}
	system_end := usage.system_ns + guest_system_target_ns
	for usage.system_ns < system_end {
		for _ in 0 .. 2048 { unsafe { C.syscall(isize(C.SYS_getpid)) } }
		if time.sys_mono_now() >= deadline { return voidptr(3) }
		usage = cpu_usage_times(C.RUSAGE_THREAD) or { return voidptr(1) }
	}
	unsafe { *(&u64(context)) = result }
	return unsafe { nil }
}

fn sample_split_cpu(pid int) !activityproc.ProcessCpuTimes {
	reading := activityproc.process_accounting(pid) or { return error('missing authorized process stat') }
	return reading.cpu_times or { return error('missing split CPU time in process stat') }
}

fn check_ordinary_split_cpu(pid int) ! {
	if activityproc.process_accounting(C.getppid()) != none {
		return error('ordinary reader received protected process CPU times for root')
	}
	path := '/proc/${pid}'
	id := accounting_id(path)!
	usage_before := cpu_usage_times(C.RUSAGE_SELF)!
	at_before := time.sys_mono_now()
	before := sample_split_cpu(pid)!
	if accounting_id(path)! != id { return error('split CPU baseline accounting identity changed') }
	mut worker := C.pthread_t{}
	mut checksum := u64(0)
	mut thread_result := unsafe { nil }
	if C.pthread_create(&worker, unsafe { nil }, split_cpu_thread, unsafe { &checksum }) != 0
		|| unsafe { C.pthread_join(worker, &thread_result) } != 0 || thread_result != unsafe { nil }
		|| checksum == 0 {
		return error('ordinary split CPU workload failed: ${u64(thread_result)}')
	}
	lower := cpu_usage_times(C.RUSAGE_SELF)!
	sample := sample_split_cpu(pid)!
	at_after := time.sys_mono_now()
	upper := cpu_usage_times(C.RUSAGE_SELF)!
	if accounting_id(path)! != id || sample.user_ns < before.user_ns + guest_user_target_ns - guest_stat_tick_ns
		|| sample.system_ns < before.system_ns + guest_system_target_ns - guest_stat_tick_ns
		|| sample.user_ns / guest_stat_tick_ns < lower.user_ns / guest_stat_tick_ns
		|| sample.system_ns / guest_stat_tick_ns < lower.system_ns / guest_stat_tick_ns
		|| sample.user_ns / guest_stat_tick_ns > upper.user_ns / guest_stat_tick_ns
		|| sample.system_ns / guest_stat_tick_ns > upper.system_ns / guest_stat_tick_ns {
		return error('split process CPU time disagreed with getrusage or accounting identity')
	}
	if at_after <= at_before { return error('monotonic clock did not advance during CPU work') }
	elapsed := at_after - at_before
	user_rate, system_rate := sample.utilization_since(before, elapsed)
	user := user_rate or { return error('missing user CPU utilization') }
	system := system_rate or { return error('missing system CPU utilization') }
	// Allow a tick at each endpoint for stat rounding and reads around it.
	tolerance := 200.0 * f64(guest_stat_tick_ns) / f64(elapsed)
	user_reference := 100.0 * f64(upper.user_ns - usage_before.user_ns) / f64(elapsed)
	system_reference := 100.0 * f64(upper.system_ns - usage_before.system_ns) / f64(elapsed)
	if user <= 0 || system <= 0 || math.abs(user - user_reference) > tolerance
		|| math.abs(system - system_reference) > tolerance {
		return error('CPU utilization disagreed with getrusage and the monotonic interval')
	}
}

fn raw_stat_split_cpu(path string) !activityproc.ProcessCpuTimes {
	row := os.read_file(path)!
	end := row.last_index(') ') or { return error('missing command delimiter in raw CPU stat') }
	fields := row[end + 2..].trim_space().split(' ')
	if fields.len < 13 { return error('short raw CPU stat') }
	return activityproc.ProcessCpuTimes{
		user_ns:   fields[11].u64() * guest_stat_tick_ns
		system_ns: fields[12].u64() * guest_stat_tick_ns
	}
}

fn check_root_split_cpu(pid int) ! {
	path := '/proc/${pid}'
	id := accounting_id(path)!
	at_before := time.sys_mono_now()
	process := sample_split_cpu(pid)!
	stat := raw_stat_split_cpu(path + '/stat')!
	leader := raw_stat_split_cpu(path + '/task/${pid}/stat')!
	if process != stat || process.user_ns < leader.user_ns + guest_user_target_ns - guest_stat_tick_ns
		|| process.system_ns < leader.system_ns + guest_system_target_ns - guest_stat_tick_ns
		|| accounting_id(path)! != id {
		return error('split CPU time did not include the joined sibling or match raw process stat')
	}
	report('HWTEST DETAIL split CPU ns process_user=${process.user_ns} process_system=${process.system_ns} leader_user=${leader.user_ns} leader_system=${leader.system_ns}')
	time.sleep(20 * time.millisecond)
	after := sample_split_cpu(pid)!
	at_after := time.sys_mono_now()
	if at_after <= at_before || accounting_id(path)! != id {
		return error('blocked process CPU interval was unverified')
	}
	user, system := after.utilization_since(process, at_after - at_before)
	if user != ?f64(0) || system != ?f64(0) {
		return error('blocked process did not have zero user and system CPU utilization')
	}
}
