// SPDX-License-Identifier: GPL-2.0-or-later
module main

import os

// Reserve the last byte of the buffer to detect a truncated procfs read.
fn read_proc_snapshot(path string, buffer &u8, capacity int) !int {
	mut file := os.open(path)!
	defer { file.close() }
	mut length := 0
	for length < capacity {
		count := file.read_into_ptr(unsafe { buffer + length }, capacity - length) or {
			if err is os.Eof { break }
			return err
		}
		if count == 0 { break }
		length += count
	}
	if length == capacity { return error('${path} exceeds the snapshot read limit') }
	return length
}
