// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module volumecli

@[direct_array_access]
fn test_health_json_distinguishes_ata_states_without_device_identity() {
	mut report := Health{ version: 1, protocol: 1, disk_id: 987654321, flags: 15 }
	report.identify[20] = `x`
	report.identify[21] = `x`
	mut output := [health_json_capacity]char{}
	for flags, status in {
		u64(15): 'healthy'
		31:      'warning'
		1:       'unavailable'
	} {
		report.flags = flags
		length := format_health_json(&report, &output[0], sizeof(output))
		assert length > 0 && length < output.len
		json := unsafe { tos_clone(&u8(&output[0])) }
		data_available := flags != 1
		expected := '{"version":1,"protocol":"ata","status":"${status}","smart_supported":true,"smart_enabled":${data_available},"smart_data_available":${data_available}}\n'
		assert json == expected
	}
}

@[direct_array_access]
fn test_health_json_preserves_all_nvme_warning_bits_and_media_error_bits() {
	mut report := Health{ version: 1, protocol: 2, disk_id: 987654321, flags: 31 }
	report.identify[4] = `x`
	report.identify[5] = `x`
	report.data[0] = 0x80
	report.data[3] = 97
	report.data[4] = 10
	report.data[5] = 200
	report.data[175] = 0x80
	report.data[176] = 1
	mut output := [health_json_capacity]char{}
	length := format_health_json(&report, &output[0], sizeof(output))
	assert length > 0 && length < output.len
	assert unsafe { tos_clone(&u8(&output[0])) } == '{"version":1,"protocol":"nvme","scope":"controller","status":"warning","critical_warning":128,"temperature_kelvin":null,"available_spare_percent":97,"spare_threshold_percent":10,"percentage_used":200,"media_errors":"0x80000000000000000000000000000000","error_log_entries":"0x00000000000000000000000000000001"}\n'
	report.data[0] = 0
	report.data[1] = 44
	report.data[2] = 1
	report.flags = 15
	assert format_health_json(&report, &output[0], sizeof(output)) > 0
	healthy := unsafe { tos_clone(&u8(&output[0])) }
	assert healthy.contains('"status":"healthy","critical_warning":0,"temperature_kelvin":300,')
}

@[direct_array_access]
fn test_health_json_rejects_bad_abi_reports_without_writing_output() {
	mut report := Health{ version: 1, protocol: 1, disk_id: 5, flags: 15 }
	mut output := [health_json_capacity]char{}
	output[0] = char(`x`)
	report.data[511] = 1
	assert format_health_json(&report, &output[0], sizeof(output)) == -1
	assert output[0] == char(`x`)
	report.data[511] = 0
	report.reserved[0] = 1
	assert format_health_json(&report, &output[0], sizeof(output)) == -1
	assert output[0] == char(`x`)
}
