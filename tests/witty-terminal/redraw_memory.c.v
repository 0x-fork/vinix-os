// SPDX-License-Identifier: GPL-2.0-or-later
module main

import encoding.binary
import os
import time

#include <fcntl.h>
#include <unistd.h>

fn C.pipe(&i32) int
fn C.fcntl(int, int, ...int) int
fn C.read(int, voidptr, u64) i64
fn C.write(int, voidptr, u64) i64
fn C.getpagesize() int

const surface_prefix = 'vinix-surface:'

fn read_exact(fd int, mut data []u8) ! {
	mut offset := 0
	for offset < data.len {
		count := C.read(fd, unsafe { &u8(data.data) + offset }, u64(data.len - offset))
		if count <= 0 {
			return error('Witty closed its response pipe')
		}
		offset += int(count)
	}
}

fn response(fd int) ![]u8 {
	mut header := []u8{len: 144}
	read_exact(fd, mut header)!
	if binary.little_endian_u32(header) != 0x56415050 || header[4] != 11 || header[5] != 0 {
		return error('invalid Witty response')
	}
	length := binary.little_endian_u32(header[140..])
	if length > 1024 * 1024 {
		return error('unexpected Witty response length ${length}')
	}
	mut payload := []u8{len: int(length)}
	read_exact(fd, mut payload)!
	return payload
}

fn request(send int, receive int, command u8, width u32, height u32) ![]u8 {
	mut header := []u8{len: 152}
	binary.little_endian_put_u32(mut header, 0x56415050)
	header[4] = 11
	header[5] = command
	binary.little_endian_put_u32(mut header[8..], width)
	binary.little_endian_put_u32(mut header[12..], height)
	header[16 + 36] = 1 // English keyboard layout.
	header[16 + 64] = 1 // Scale.
	if C.write(send, header.data, u64(header.len)) != header.len {
		return error('could not send Witty request')
	}
	return response(receive)
}

fn surface_path(tree []u8) !string {
	tree_bytes := unsafe { tos(tree.data, tree.len) }
	start := tree_bytes.index(surface_prefix) or { return '' }
	if start < 4 {
		return error('surface path is missing its length')
	}
	length := int(binary.little_endian_u32(tree[start - 4..]))
	if length <= surface_prefix.len || length > tree.len - start {
		return error('invalid surface path length')
	}
	return tree_bytes[start + surface_prefix.len..start + length]
}

fn surface_state(path string) ![3]u32 {
	mut file := os.open(path)!
	defer { file.close() }
	header := file.read_bytes(48)
	if header.len != 48 || binary.little_endian_u32(header) != 0x31534656 {
		return error('invalid Witty surface header')
	}
	return [binary.little_endian_u32(header[12..]), binary.little_endian_u32(header[16..]),
		binary.little_endian_u32(header[36..])]!
}

fn rss_kib(pid int) !u64 {
	fields := os.read_file('/proc/${pid}/statm')!.fields()
	if fields.len < 2 {
		return error('Witty process has no RSS sample')
	}
	return fields[1].u64() * u64(C.getpagesize()) / 1024
}

fn check_redraws(executable string, btop bool) ! {
	mut requests := [2]i32{}
	mut replies := [2]i32{}
	if C.pipe(&requests[0]) != 0 {
		return error('could not open Witty request pipe')
	}
	if C.pipe(&replies[0]) != 0 {
		os.fd_close(requests[0])
		os.fd_close(requests[1])
		return error('could not open Witty response pipe')
	}
	defer {
		os.fd_close(requests[1])
		os.fd_close(replies[0])
	}
	if C.fcntl(requests[1], C.F_SETFD, C.FD_CLOEXEC) != 0
		|| C.fcntl(replies[0], C.F_SETFD, C.FD_CLOEXEC) != 0 {
		os.fd_close(requests[0])
		os.fd_close(replies[1])
		return error('could not isolate the compositor pipe ends')
	}
	mut child := os.new_process(executable)
	mut env := os.environ()
	env['VINIX_REQUEST_FD'] = requests[0].str()
	env['VINIX_RESPONSE_FD'] = replies[1].str()
	child.set_environment(env)
	child.set_args(if btop {
		['-e', '/usr/bin/btop', '--utf-force']
	} else {
		['-e', os.executable(), '--output']
	})
	child.run()
	os.fd_close(requests[0])
	os.fd_close(replies[1])
	defer {
		if child.is_alive() {
			child.signal_kill()
		}
		child.wait()
		child.close()
	}
	hello := response(replies[0])!
	if !hello.bytestr().starts_with('VEXT') {
		return error('missing Witty handshake')
	}
	mut path := ''
	mut last_sequence := u32(0)
	mut frames := 0
	mut warm_rss := u64(0)
	widths := if btop { [u32(1160), u32(1320)]! } else { [u32(640), u32(1000)]! }
	heights := if btop { [u32(700), u32(820)]! } else { [u32(360), u32(620)]! }
	build_count := if btop { 9500 } else { 3000 }
	minimum_frames := if btop { 35 } else { 100 }
	for i in 0 .. build_count {
		dimensions := if i < 80 { 0 } else { 1 }
		width := widths[dimensions]
		height := heights[dimensions]
		poll := request(requests[1], replies[0], 4, width, height)!
		if poll.len != 1 {
			return error('invalid Witty poll response')
		}
		// The compositor can ask for a tree on its own redraw cadence.
		tree := request(requests[1], replies[0], 1, width, height)!
		next_path := surface_path(tree)!
		if next_path != '' {
			state := surface_state(next_path)!
			if next_path != path || state[2] != last_sequence {
				frames++
				last_sequence = state[2]
			}
			path = next_path
		}
		if i == 200 {
			state := surface_state(path)!
			if state[0] != width || state[1] != height {
				return error('Witty did not publish its resized surface')
			}
			warm_rss = rss_kib(child.pid)!
		}
		if i >= 200 && i % 100 == 0 {
			rss := rss_kib(child.pid)!
			println('builds=${i + 1} frames=${frames} rss_kib=${rss}')
			if rss > warm_rss + 24 * 1024 {
				_ = request(requests[1], replies[0], 6, 0, 0)!
				child.wait()
				return error('Witty RSS grew from ${warm_rss} to ${rss} KiB')
			}
		}
		time.sleep(8 * time.millisecond)
	}
	_ = request(requests[1], replies[0], 6, 0, 0)!
	child.wait()
	if child.code != 0 || frames < minimum_frames || warm_rss == 0 {
		return error('Witty did not render and close successfully')
	}
	println('Witty redraw memory: PASS')
}

fn main() {
	if os.args.len == 2 && os.args[1] == '--output' {
		for i in 0 .. 2000 {
			print('\x1b[H\x1b[2J')
			for row in 0 .. 20 {
				println('Witty redraw memory fixture ${i} row ${row}')
			}
			time.sleep(20 * time.millisecond)
		}
		return
	}
	btop := os.args.len == 3 && os.args[2] == '--btop'
	if os.args.len != 2 && !btop {
		eprintln('usage: redraw-memory /path/to/witty [--btop]')
		exit(2)
	}
	check_redraws(os.args[1], btop) or {
		eprintln(err)
		exit(1)
	}
}
