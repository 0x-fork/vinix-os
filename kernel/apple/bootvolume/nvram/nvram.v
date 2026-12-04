// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module nvram

// Apple IONVRAMV3Handler stores variables in 64 KiB generations. The boot
// firmware consumes alt-boot-volume on the next boot.
// https://github.com/apple-oss-distributions/xnu/blob/main/iokit/Kernel/IONVRAMV3Handler.cpp
pub const bank_size = 65536
const store_header_size = 24
const variable_header_size = 36
const active_state = u8(0x7f)
const system_guid = [u8(0x40), 0xa0, 0xdd, 0xd2, 0x77, 0xf8, 0x43, 0x92, 0xb4, 0xa3, 0x1e, 0x73,
	0x04, 0x20, 0x65, 0x16]!
const next_key = 'alt-boot-volume\x00'
const next_key_size = 16
const default_key = 'boot-volume\x00'
const apfs_type = 'EF57347C-0000-AA11-AA11-00306543ECAC'
pub const target_size = 3 * 36 + 2
pub const record_size = variable_header_size + next_key_size + target_size

pub struct Target {
pub:
	value [target_size]u8
}

// The installer supplies APFS partition UUID and volume group UUID. Format
// them as the firmware's APFS boot-volume selector.
pub fn parse_target(text string) ?Target {
	if text.len != 2 * 36 + 1 || text[36] != `:` {
		return none
	}
	mut value := [target_size]u8{}
	for i in 0 .. apfs_type.len {
		value[i] = apfs_type[i]
	}
	value[36] = `:`
	for start in [0, 37]! {
		mut nonzero := false
		for i in 0 .. 36 {
			mut c := text[start + i]
			if i in [8, 13, 18, 23] {
				if c != `-` { return none }
			} else {
				if c >= `a` && c <= `f` { c -= 32 }
				if !(c >= `0` && c <= `9`) && !(c >= `A` && c <= `F`) {
					return none
				}
				nonzero = nonzero || c != `0`
			}
			value[37 + start + i] = c
		}
		if !nonzero { return none }
	}
	value[73] = `:`
	// Firmware prints the GPT UUID's on-disk bytes in order. diskutil
	// prints the canonical UUID, whose first three fields are little-endian.
	mut at := 37
	for width in [8, 4, 4]! {
		for i := 0; i < width / 2; i += 2 {
			left := at + i
			right := at + width - i - 2
			value[left], value[right] = value[right], value[left]
			value[left + 1], value[right + 1] = value[right + 1], value[left + 1]
		}
		at += width + 1
	}
	return Target{ value: value }
}

fn le32(data []u8, at int) u32 {
	return u32(data[at]) | u32(data[at + 1]) << 8 | u32(data[at + 2]) << 16 | u32(data[at + 3]) << 24
}

fn crc32(data []u8) u32 {
	mut crc := ~u32(0)
	for byte in data {
		crc ^= u32(byte)
		for _ in 0 .. 8 {
			crc = (crc >> 1) ^ (0xedb88320 & (u32(0) - (crc & 1)))
		}
	}
	return ~crc
}

fn matches(data []u8, text string) bool {
	if data.len != text.len { return false }
	for i, byte in data {
		if byte != text[i] { return false }
	}
	return true
}

pub struct Update {
pub:
	offset           int
	already_selected bool
}

// Only append to erased bytes in a validated active bank. Firmware manages
// bank recycling. Pending selections created elsewhere are preserved.
pub fn plan(data []u8, target &Target) ?Update {
	if data.len < bank_size || data.len % bank_size != 0 { return none }
	mut bank := -1
	mut generation := u32(0)
	for offset := 0; offset < data.len; offset += bank_size {
		if !matches(data[offset..offset + 4], '3VVN') { continue }
		gen := le32(data, offset + 8)
		if gen == generation && bank >= 0 { return none }
		if bank < 0 || gen > generation {
			generation = gen
			bank = offset
		}
	}
	if bank < 0 || data[bank + 14] != 1 { return none }
	size := le32(data, bank + 4)
	if size < store_header_size || size > bank_size { return none }
	mut offset := bank + store_header_size
	end := bank + int(size)
	mut system_used := u32(0)
	mut found_default := false
	mut found_next := false
	for offset + variable_header_size <= end && data[offset] != 0xff {
		if data[offset] != 0xaa || data[offset + 1] != 0x55 { return none }
		name_size := le32(data, offset + 8)
		value_size := le32(data, offset + 12)
		if name_size == 0 || u64(name_size) + value_size > u64(end - offset - variable_header_size) {
			return none
		}
		name_at := offset + variable_header_size
		value_at := name_at + int(name_size)
		next := value_at + int(value_size)
		if data[value_at - 1] != 0 || crc32(data[value_at..next]) != le32(data, offset + 32) {
			return none
		}
		mut system := true
		for i, byte in system_guid {
			system = system && data[offset + 16 + i] == byte
		}
		if system && data[offset + 2] == active_state {
			system_used += u32(next - offset)
			if matches(data[name_at..value_at], default_key) {
				found_default = true
			}
			if matches(data[name_at..value_at], next_key) {
				if found_next || value_size != target_size { return none }
				for i, byte in target.value {
					if data[value_at + i] != byte { return none }
				}
				found_next = true
			}
		}
		offset = next
	}
	if !found_default { return none }
	if found_next { return Update{ already_selected: true } }
	if end - offset < record_size || system_used + record_size > le32(data, bank + 16) {
		return none
	}
	for i in offset .. end {
		if data[i] != 0xff { return none }
	}
	return Update{ offset: offset }
}

pub fn record(target &Target) [record_size]u8 {
	mut entry := [record_size]u8{}
	entry[0] = 0xaa
	entry[1] = 0x55
	entry[2] = active_state
	entry[8] = next_key.len
	entry[12] = target_size
	for i, byte in system_guid {
		entry[16 + i] = byte
	}
	crc := crc32(unsafe { (&target.value[0]).vbytes(target_size) })
	for i in 0 .. 4 {
		entry[32 + i] = u8(crc >> (i * 8))
	}
	for i in 0 .. next_key.len {
		entry[variable_header_size + i] = next_key[i]
	}
	for i, byte in target.value {
		entry[variable_header_size + next_key.len + i] = byte
	}
	return entry
}
