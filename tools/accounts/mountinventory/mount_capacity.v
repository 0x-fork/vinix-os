// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module mountinventory

pub enum CapacityStatus {
	measured
	unavailable
	different_mount
}

pub struct MountCapacity {
pub:
	mount    Mount
	status   CapacityStatus
	capacity ?Capacity
}

pub struct CapacityInventory {
pub:
	version int = 1
	mounts  []MountCapacity
}

// Mount inventory keeps octal escapes intact for display. Unescape once
// when looking up a path, including octal-escaped invalid UTF-8 bytes.
fn decode_mount_path(token string) !string {
	if !token.starts_with('/') { return error('invalid mount path') }
	mut result := []u8{cap: token.len}
	for i := 0; i < token.len; i++ {
		ch := token[i]
		if ch == 0 { return error('invalid mount path') }
		if ch != `\\` {
			result << ch
			continue
		}
		if i + 3 >= token.len { return error('incomplete mount path escape') }
		mut value := 0
		for digit_index in i + 1 .. i + 4 {
			digit := token[digit_index]
			if digit < `0` || digit > `7` { return error('invalid mount path escape') }
			value = value * 8 + int(digit - `0`)
		}
		if value == 0 || value > 255 || value == `/` { return error('invalid mount path escape') }
		result << u8(value)
		i += 3
	}
	return result.bytestr()
}

pub fn read_mount_capacities() !CapacityInventory {
	inventory := read()!
	mut rows := []MountCapacity{cap: inventory.mounts.len}
	for mount in inventory.mounts {
		rows << measure_mount(mount)
	}
	return CapacityInventory{ mounts: rows }
}
