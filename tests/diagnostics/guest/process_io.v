// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os

const process_io_payload = 'process-io-fixture'
const process_io_keys = ['rchar', 'wchar', 'read_bytes', 'write_bytes', 'net_recv_bytes',
	'net_send_bytes', 'event_wakeups', 'idle_dispatches']!

fn prepare_worker_io() ! {
	path := private_home + '/.process-io-fixture'
	os.write_file(path, process_io_payload)!
	defer { os.rm(path) or {} }
	if os.read_file(path)! != process_io_payload {
		return error('worker could not read its fixture file')
	}
}

struct GuestProcessIo {
	version                int
	pid                    int
	logical_read_bytes     u64
	logical_write_bytes    u64
	disk_read_bytes        u64
	disk_write_bytes       u64
	network_received_bytes ?u64
	network_sent_bytes     ?u64
	event_wakeups          ?u64
	idle_dispatches        ?u64
	elapsed_ms             ?u64
}

fn (view GuestProcessIo) counters() ![8]u64 {
	received := view.network_received_bytes or { return error('missing network receive counter') }
	sent := view.network_sent_bytes or { return error('missing network send counter') }
	wakeups := view.event_wakeups or { return error('missing event wakeup counter') }
	dispatches := view.idle_dispatches or { return error('missing idle dispatch counter') }
	return [view.logical_read_bytes, view.logical_write_bytes, view.disk_read_bytes,
		view.disk_write_bytes, received, sent, wakeups, dispatches]!
}

fn read_kernel_io(pid int) !map[string]u64 {
	mut file := os.open('/proc/${pid}/io')!
	defer { file.close() }
	mut bytes := [1024]u8{}
	count := file.read_into_ptr(&bytes[0], bytes.len)!
	if count <= 0 || count >= bytes.len || bytes[count - 1] != `\n` {
		return error('incomplete procfs I/O fixture for ${pid} (${count} bytes)')
	}
	text := unsafe { tos(&bytes[0], count) }
	mut result := map[string]u64{}
	for line in text.split_into_lines() {
		if line == '' { continue }
		fields := line.split_nth(': ', 2)
		if fields.len != 2 { return error('malformed procfs I/O fixture for ${pid}: ${line}') }
		result[fields[0]] = fields[1].u64()
	}
	return result
}

fn require_process_io(executable string, pid int, args []string) !GuestProcessIo {
	before := read_kernel_io(pid)!
	result := run(executable, args)
	after := read_kernel_io(pid)!
	if result.exit_code != 0 { return error('process I/O command failed: ${result.output}') }
	view := json2.decode[GuestProcessIo](result.output)!
	if view.version != 1 || view.pid != pid || view.elapsed_ms != none || json2.encode(view) + '\n' != result.output {
		return error('wrong process or unexpected output fields in process I/O report')
	}
	values := view.counters()!
	for index, key in process_io_keys {
		lower := before[key] or { return error('missing initial kernel counter ${key}') }
		upper := after[key] or { return error('missing final kernel counter ${key}') }
		if values[index] < lower || values[index] > upper {
			return error('process I/O counter ${key} disagreed with procfs')
		}
	}
	return view
}

fn require_process_io_delta(result os.Result, pid int, minimum_ms u64, before map[string]u64,
	after map[string]u64) !GuestProcessIo {
	if result.exit_code != 0 { return error('process I/O measurement failed: ${result.output}') }
	view := json2.decode[GuestProcessIo](result.output)!
	elapsed := view.elapsed_ms or { return error('process I/O measurement omitted its interval') }
	if view.version != 1 || view.pid != pid || elapsed < minimum_ms || json2.encode(view) + '\n' != result.output {
		return error('unexpected process I/O measurement: ${result.output}')
	}
	values := view.counters()!
	for index, key in process_io_keys {
		old := before[key] or { return error('missing initial kernel counter ${key}') }
		new := after[key] or { return error('missing final kernel counter ${key}') }
		if new < old || values[index] != new - old {
			return error('process I/O change ${key} disagreed with procfs')
		}
	}
	return view
}

fn inspect_worker_io_delta(pid int, gate int, ready int) ! {
	before := read_kernel_io(pid)!
	mut sampler := start_observer(['process-io-delta-json', pid.str(), '3'])
	defer { close_observer(mut sampler) }
	wait_for_diagnostics_sleep(mut sampler)!
	release_wait(gate, `i`)!
	awaiting_tid(ready)!
	// The blocked worker stays idle for the rest of the measurement window.
	require_wait_report(program, pid, pid, 1, ['inspect', pid.str()])!
	sampler.wait()
	result := os.Result{ exit_code: sampler.code, output: sampler.stdout_slurp() + sampler.stderr_slurp() }
	after := read_kernel_io(pid)!
	view := require_process_io_delta(result, pid, 2900, before, after)!
	if view.logical_read_bytes != u64(process_io_payload.len) || view.logical_write_bytes != u64(process_io_payload.len)
		|| view.network_sent_bytes != ?u64(0) {
		return error('I/O interval did not isolate the new regular-file operation')
	}
	idle := run('/usr/bin/vinix-admin', ['diagnostics', 'process-io-delta-json', pid.str(), '1'])
	require_process_io_delta(idle, pid, 900, after, read_kernel_io(pid)!)!
}
