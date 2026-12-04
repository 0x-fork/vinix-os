// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module volumecli

const health_json_capacity = 512

fn health_json_state(report &Health) &char {
	return match health_exit(report) {
		3 { &char(c'warning') }
		4 { &char(c'unavailable') }
		else { &char(c'healthy') }
	}
}

@[direct_array_access]
fn format_health_json(report &Health, output &char, capacity uint) i32 {
	if !health_valid(report) { return -1 }
	state := health_json_state(report)
	if report.protocol == 1 {
		return C.snprintf(output, capacity, c'{"version":1,"protocol":"ata","status":"%s","smart_supported":%s,"smart_enabled":%s,"smart_data_available":%s}\n',
			state, json_flag(report.flags, 1), json_flag(report.flags, 2), json_flag(report.flags, 4))
	}
	temperature := u32(report.data[1]) | (u32(report.data[2]) << 8)
	mut thermal := [6]char{}
	mut thermal_text := &char(c'null')
	if temperature != 0 {
		C.snprintf(&thermal[0], sizeof(thermal), c'%u', temperature)
		thermal_text = unsafe { &thermal[0] }
	}
	mut media_errors := [33]u8{}
	mut error_log_entries := [33]u8{}
	nvme_counter(unsafe { &report.data[160] }, &media_errors[0])
	nvme_counter(unsafe { &report.data[176] }, &error_log_entries[0])
	return C.snprintf(output, capacity, c'{"version":1,"protocol":"nvme","scope":"controller","status":"%s","critical_warning":%u,"temperature_kelvin":%s,"available_spare_percent":%u,"spare_threshold_percent":%u,"percentage_used":%u,"media_errors":"0x%s","error_log_entries":"0x%s"}\n',
		state, u32(report.data[0]), thermal_text, u32(report.data[3]), u32(report.data[4]),
		u32(report.data[5]), &media_errors[0], &error_log_entries[0])
}

@[direct_array_access]
fn show_health_json(report &Health) i32 {
	mut output := [health_json_capacity]char{}
	count := format_health_json(report, &output[0], sizeof(output))
	if count < 0 || count >= output.len {
		C.fputs(c'vinix-volume: invalid health JSON report\n', C.stderr)
		return 1
	}
	if C.fputs(&output[0], C.stdout) < 0 || C.fflush(C.stdout) != 0 || C.ferror(C.stdout) != 0 {
		C.perror(c'vinix-volume: health output')
		return 1
	}
	return health_exit(report)
}
