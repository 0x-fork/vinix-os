// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module mountinventory

import encoding.utf8
import os
import strconv

const snapshot_limit = 4 * 1024 * 1024

pub struct Inventory {
pub:
	version int = 1
	mounts  []Mount
}

pub struct Mount {
pub:
	id           u64
	parent_id    u64
	device_major u64
	device_minor u64
	root         string
	mount_point  string
	filesystem   string
	source       string
	read_only    bool
	options      []string
}

pub fn read() !Inventory {
	return read_snapshot('/proc/self/mountinfo')
}

fn read_snapshot(path string) !Inventory {
	mut file := os.open(path)!
	defer { file.close() }
	mut chunk := []u8{len: 8192}
	mut data := []u8{cap: chunk.len}
	for {
		count := file.read(mut chunk) or {
			if err is os.Eof { break }
			return err
		}
		if count == 0 { break }
		if data.len + count > snapshot_limit {
			return error('mount inventory exceeds the size limit')
		}
		data << chunk[..count]
	}
	return parse_snapshot(data.bytestr())
}

fn mount_number(value string) !u64 {
	for ch in value {
		if ch < `0` || ch > `9` { return error('invalid mount inventory number') }
	}
	return strconv.parse_uint(value, 10, 64) or { error('invalid mount inventory number') }
}

// Keep mountinfo's octal escapes. Extend them to bytes which cannot be
// represented literally in a UTF-8 JSON string or printed safely.
fn mount_token(value string) string {
	valid_utf8 := utf8.validate_str(value)
	if valid_utf8 && !value.bytes().any(it < 32 || it == 127) { return value }
	mut encoded := []u8{cap: value.len}
	for ch in value {
		if ch < 32 || ch == 127 || (!valid_utf8 && ch >= 128) {
			encoded << `\\`
			encoded << `0` + (ch >> 6)
			encoded << `0` + ((ch >> 3) & 7)
			encoded << `0` + (ch & 7)
		} else {
			encoded << ch
		}
	}
	return encoded.bytestr()
}

fn parse_mount(line string) !Mount {
	fields := line.fields()
	separator := fields.index('-')
	if separator < 6 || fields.len < separator + 4
		|| !fields[3].starts_with('/') || !fields[4].starts_with('/') {
		return error('invalid mount inventory row')
	}
	device := fields[2].split(':')
	options := fields[5].split(',')
	if device.len != 2 || ('ro' in options) == ('rw' in options) || '' in options {
		return error('invalid mount inventory device or options')
	}
	id := mount_number(fields[0])!
	parent := mount_number(fields[1])!
	if id == 0 || parent == 0 { return error('invalid mount inventory identifier') }
	return Mount{
		id:           id
		parent_id:    parent
		device_major: mount_number(device[0])!
		device_minor: mount_number(device[1])!
		root:         mount_token(fields[3])
		mount_point:  mount_token(fields[4])
		filesystem:   mount_token(fields[separator + 1])
		source:       mount_token(fields[separator + 2])
		read_only:    'ro' in options
		options:      options.map(mount_token(it))
	}
}

fn parse_snapshot(text string) !Inventory {
	if !text.ends_with('\n') { return error('mount inventory snapshot is empty or incomplete') }
	mut mounts := []Mount{}
	mut ids := map[u64]bool{}
	// Procfs ends rows with LF. A carriage return can be part of a path.
	for line in text[..text.len - 1].split('\n') {
		mount := parse_mount(line)!
		if mount.id in ids { return error('duplicate mount inventory identifier') }
		ids[mount.id] = true
		mounts << mount
	}
	return Inventory{ mounts: mounts }
}
