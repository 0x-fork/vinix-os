// SPDX-License-Identifier: GPL-2.0-or-later
@[has_globals]
module volumecli

@[c_extern]
__global C.stderr voidptr

const status_json_capacity = 768

fn status_json_usage() i32 {
	C.fputs(c'usage: vinix-volume status-json DEVICE\n', C.stderr)
	return 2
}

fn status_json_flag(flags u64, bit u64) &char {
	return if flags & bit != 0 { c'true' } else { c'false' }
}

@[direct_array_access]
fn format_status_json(result &Status, output &char, capacity uint) i32 {
	// The kernel uses UINT64_MAX for a device without a mapper slot.
	mut slot := [21]char{}
	mut slot_text := &char(c'null')
	if result.slot != u64(-1) {
		C.snprintf(&slot[0], sizeof(slot), c'%lu', result.slot)
		slot_text = unsafe { &slot[0] }
	}
	return C.snprintf(output, capacity, c'{"version":1,"size_bytes":%lu,"sector_bytes":%lu,"disk_id":%lu,"offset_bytes":%lu,"slot":%s,"generation":%lu,"read_only":%s,"offline":%s,"supports_flush":%s,"logical_volume":%s,"uses_parent_counters":%s,"supports_discard":%s,"encrypted":%s,"reads":%lu,"writes":%lu,"read_bytes":%lu,"write_bytes":%lu,"flushes":%lu,"errors":%lu,"last_error":%lu}\n',
		result.bytes, result.sector, result.disk_id, result.start, slot_text, result.generation,
		status_json_flag(result.flags, 1), status_json_flag(result.flags, 2), status_json_flag(result.flags, 4),
		status_json_flag(result.flags, 8), status_json_flag(result.flags, 16), status_json_flag(result.flags, 32),
		status_json_flag(result.flags, 64), result.reads, result.writes, result.read_bytes,
		result.write_bytes, result.flushes, result.errors, result.last_error)
}

@[direct_array_access]
fn show_status_json(result &Status) i32 {
	mut output := [status_json_capacity]char{}
	count := format_status_json(result, &output[0], sizeof(output))
	if count < 0 || count >= output.len {
		C.fputs(c'vinix-volume: could not format status JSON\n', C.stderr)
		return 1
	}
	if C.fputs(&output[0], C.stdout) < 0 || C.fflush(C.stdout) != 0 || C.ferror(C.stdout) != 0 {
		C.perror(c'vinix-volume: status output')
		return 1
	}
	return 0
}

fn report_device_status(path &char, json bool) i32 {
	flags := C.O_RDONLY | C.O_CLOEXEC | if json { C.O_NONBLOCK } else { 0 }
	fd := C.open(path, flags)
	if fd < 0 {
		C.perror(c'vinix-volume: open')
		return 1
	}
	defer { C.close(fd) }
	mut result := Status{}
	if C.ioctl(fd, u64(0x56560004), &result) != 0 {
		C.perror(c'vinix-volume: status')
		return 1
	}
	if result.version != 1 || result.reserved != 0 {
		if json {
			C.fputs(c'vinix-volume: unsupported status version\n', C.stderr)
		} else {
			C.printf(c'vinix-volume: unsupported status version\n')
		}
		return 1
	}
	if json { return show_status_json(&result) }
	C.printf(c'bytes=%lu sector=%lu readonly=%lu offline=%lu flush=%lu discard=%lu encrypted=%lu\nreads=%lu writes=%lu read_bytes=%lu write_bytes=%lu flushes=%lu\nerrors=%lu last_error=%lu disk=%lu offset=%lu slot=%lu generation=%lu\n',
		result.bytes, result.sector, result.flags & 1, (result.flags >> 1) & 1, (result.flags >> 2) & 1,
		(result.flags >> 5) & 1, (result.flags >> 6) & 1, result.reads, result.writes,
		result.read_bytes, result.write_bytes, result.flushes, result.errors, result.last_error,
		result.disk_id, result.start, result.slot, result.generation)
	return 0
}
