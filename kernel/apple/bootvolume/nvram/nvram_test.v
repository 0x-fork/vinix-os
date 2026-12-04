// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module nvram

const macos_ids = 'DEADBEEF-CAFE-4000-8000-1234567890AB:8d0c2007-73bb-49f9-8018-64627f66a6cb'
const vinix_ids = 'DEADBEEF-CAFE-4000-8000-1234567890AC:8d0c2007-73bb-49f9-8018-64627f66a6cc'

fn test_firmware_boot_selector_format() {
	target := parse_target(macos_ids) or { panic('missing target') }
	assert unsafe { (&target.value[0]).vstring_with_len(target_size) } ==
		'EF57347C-0000-AA11-AA11-00306543ECAC:EFBEADDE-FECA-0040-8000-1234567890AB:8D0C2007-73BB-49F9-8018-64627F66A6CB'
	assert parse_target('00000000-0000-0000-0000-000000000000:8d0c2007-73bb-49f9-8018-64627f66a6cb') == none
	assert parse_target('DEADBEEF-CAFE-4000-8000-1234567890AG:8d0c2007-73bb-49f9-8018-64627f66a6cb') == none
}

fn nvram_bank(mut data []u8, offset int, generation u8, default &Target) int {
	for i, b in '3VVN' {
		data[offset + i] = b
	}
	for i in 4 .. store_header_size {
		data[offset + i] = 0
	}
	data[offset + 6] = 1 // 64 KiB
	data[offset + 8] = generation
	data[offset + 14] = 1
	data[offset + 17] = 0x20 // system quota
	entry := record(default)
	start := offset + store_header_size
	for i in 0 .. variable_header_size {
		data[start + i] = entry[i]
	}
	data[start + 8] = u8(default_key.len)
	for i, b in default_key {
		data[start + variable_header_size + i] = b
	}
	for i, b in default.value {
		data[start + variable_header_size + default_key.len + i] = b
	}
	return start + variable_header_size + default_key.len + target_size
}

fn test_one_time_target_only_appends_to_the_active_bank() {
	macos := parse_target(macos_ids) or { panic('missing macOS target') }
	vinix := parse_target(vinix_ids) or { panic('missing Vinix target') }
	mut data := []u8{len: bank_size * 2, init: 0xff}
	nvram_bank(mut data, 0, 3, &vinix)
	next := nvram_bank(mut data, bank_size, 4, &vinix)
	first := plan(data, &macos) or { panic('no append slot') }
	assert first.offset == next && !first.already_selected

	entry := record(&macos)
	for i, b in entry {
		data[next + i] = b
	}
	pending := plan(data, &macos) or { panic('missing selected target') }
	assert pending.already_selected
	assert plan(data, &vinix) == none
	// Firmware consumes the selection by clearing the record's active state.
	data[next + 2] = 0x7c
	saved := plan(data, &vinix) or { panic('no append slot after consumption') }
	assert saved.offset == next + record_size && !saved.already_selected
	assert plan(data, &macos) == plan(data, &vinix)
	// A partial or corrupted record cannot be followed by another write.
	data[saved.offset + 3] = 0
	assert plan(data, &macos) == none
	data[saved.offset + 3] = 0xff
	data[next + 32] ^= 1
	assert plan(data, &macos) == none
}
