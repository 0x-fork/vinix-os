// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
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

fn request(send int, receive int, command u8, width u32, height u32, payload string) ![]u8 {
	mut header := []u8{len: 152}
	binary.little_endian_put_u32(mut header, 0x56415050)
	header[4] = 11
	header[5] = command
	binary.little_endian_put_u32(mut header[8..], width)
	binary.little_endian_put_u32(mut header[12..], height)
	header[16 + 36] = 1 // English keyboard layout.
	header[16 + 64] = 1 // Scale.
	binary.little_endian_put_u32(mut header[148..], u32(payload.len))
	header << payload.bytes()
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

struct WittyConnection {
	send    int
	receive int
mut:
	physical_keys bool
	child         &os.Process
}

fn connect_witty(executable string, args []string, mut env map[string]string) !WittyConnection {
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
	if C.fcntl(requests[1], C.F_SETFD, C.FD_CLOEXEC) != 0
		|| C.fcntl(replies[0], C.F_SETFD, C.FD_CLOEXEC) != 0 {
		os.fd_close(requests[0])
		os.fd_close(requests[1])
		os.fd_close(replies[0])
		os.fd_close(replies[1])
		return error('could not isolate the compositor pipe ends')
	}
	mut child := os.new_process(executable)
	env['VINIX_REQUEST_FD'] = requests[0].str()
	env['VINIX_RESPONSE_FD'] = replies[1].str()
	child.set_environment(env)
	child.set_args(args)
	child.run()
	os.fd_close(requests[0])
	os.fd_close(replies[1])
	mut connection := WittyConnection{ send: requests[1], receive: replies[0], child: child }
	hello := response(connection.receive) or {
		connection.close()
		return err
	}
	if !hello.bytestr().starts_with('VEXT') {
		connection.close()
		return error('missing Witty handshake')
	}
	connection.physical_keys = hello.len >= 8 && binary.little_endian_u32(hello[4..]) & 1024 != 0
	return connection
}

fn (mut connection WittyConnection) close() {
	os.fd_close(connection.send)
	os.fd_close(connection.receive)
	if connection.child.is_alive() {
		connection.child.signal_kill()
	}
	connection.child.wait()
	connection.child.close()
}

fn check_redraws(executable string, btop bool) ! {
	args := if btop {
		['-e', '/usr/bin/btop', '--utf-force']
	} else {
		['-e', os.executable(), '--output']
	}
	mut env := os.environ()
	mut connection := connect_witty(executable, args, mut env)!
	defer { connection.close() }
	mut child := connection.child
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
		poll := request(connection.send, connection.receive, 4, width, height, '')!
		if poll.len != 1 {
			return error('invalid Witty poll response')
		}
		// The compositor can ask for a tree on its own redraw cadence.
		tree := request(connection.send, connection.receive, 1, width, height, '')!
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
				_ = request(connection.send, connection.receive, 6, 0, 0, '')!
				child.wait()
				return error('Witty RSS grew from ${warm_rss} to ${rss} KiB')
			}
		}
		time.sleep(8 * time.millisecond)
	}
	_ = request(connection.send, connection.receive, 6, 0, 0, '')!
	child.wait()
	if child.code != 0 || frames < minimum_frames || warm_rss == 0 {
		return error('Witty did not render and close successfully')
	}
	println('Witty redraw memory: PASS')
}

// ZLE calls this widget after Witty's cursor hook, when that hook is enabled.
const cursor_zshrc = 'function probe_witty_cursor() {
    local fd reply
    zmodload zsh/system || return
    sysopen -ru fd -- "$TTY" || return
    printf \'\\033P\$q q\\033\\\\\' >&"\$_witty_fd"
    sysread -i "$fd" -t 3 -s 64 reply || reply=timeout
    exec {fd}<&-
    print -r -- "$reply" > "$VINIX_CURSOR_REPLY"
}
zle -N zle-line-init probe_witty_cursor
'

fn check_prompt_cursor(executable string, directory string, config string, expected int) ! {
	os.write_file(os.join_path(directory, 'witty', 'config.witty'), config)!
	reply_path := os.join_path(directory, 'reply')
	if os.exists(reply_path) { os.rm(reply_path)! }
	mut env := os.environ()
	env['ZDOTDIR'] = directory
	env['XDG_CONFIG_HOME'] = directory
	env['VINIX_CURSOR_REPLY'] = reply_path
	mut connection := connect_witty(executable, ['--command=/bin/zsh'], mut env)!
	defer { connection.close() }
	_ = request(connection.send, connection.receive, 1, 640, 360, '')!
	stopwatch := time.new_stopwatch()
	for stopwatch.elapsed() < 5 * time.second {
		reply := os.read_file(reply_path) or { '' }
		if reply.ends_with('\n') {
			_ = request(connection.send, connection.receive, 6, 0, 0, '')!
			connection.child.wait()
			if reply != '\x1bP1\$r${expected} q\x1b\\\n' {
				return error('expected prompt cursor ${expected}, got bytes ${reply.bytes()}')
			}
			println('Witty prompt cursor ${expected}: PASS')
			return
		}
		time.sleep(20 * time.millisecond)
	}
	return error('Zsh prompt did not report its cursor style')
}

fn check_cursors(executable string) ! {
	temp := os.exec(['/bin/mktemp', '-d'])
	if temp.exit_code != 0 { return error(temp.output) }
	directory := temp.output.trim_space()
	defer { os.rmdir_all(directory) or {} }
	os.mkdir(os.join_path(directory, 'witty'))!
	os.write_file(os.join_path(directory, '.zshrc'), cursor_zshrc)!
	check_prompt_cursor(executable, directory, '', 2)!
	check_prompt_cursor(executable, directory,
		'cursor-style = underline\ncursor-style-blink = true\nshell-integration-features = title\n',
		3)!
	check_prompt_cursor(executable, directory, 'shell-integration-features = cursor\n', 5)!
}

fn wait_for_file(path string, expected string) ! {
	stopwatch := time.new_stopwatch()
	for stopwatch.elapsed() < 5 * time.second {
		contents := os.read_file(path) or { '' }
		if contents == expected {
			return
		}
		time.sleep(20 * time.millisecond)
	}
	return error('timed out waiting for ${os.file_name(path)} to contain ${expected.trim_space()}')
}

fn (connection &WittyConnection) key(text string, physical string) ! {
	if connection.physical_keys && physical != '' {
		_ = request(connection.send, connection.receive, 11, 0, 0, physical + '\x00' + text)!
	} else {
		_ = request(connection.send, connection.receive, 3, 0, 0, text)!
	}
}

fn check_history(executable string) ! {
	temp := os.exec(['/bin/mktemp', '-d'])
	if temp.exit_code != 0 {
		return error(temp.output)
	}
	home := temp.output.trim_space()
	defer { os.rmdir_all(home) or {} }
	// Use the image's global Zsh history configuration. The one personal
	// startup command signals when ZLE is ready for input.
	os.write_file(os.join_path(home, '.zshrc'), 'zle-line-init() { print -r -- ready > "$HOME/ready"; }\n'
		+ 'zle -N zle-line-init\n')!
	mut env := os.environ()
	env.delete('HISTFILE')
	env.delete('ZDOTDIR')
	env['HOME'] = home
	env['XDG_CONFIG_HOME'] = home
	env['LANG'] = 'C.UTF-8'
	// The fixture home can be on disk. Witty's shared surface needs tmpfs.
	env['TMPDIR'] = '/tmp'
	ready := os.join_path(home, 'ready')
	recalled := os.join_path(home, 'recalled')
	{
		mut connection := connect_witty(executable, ['--command=/bin/zsh'], mut env)!
		defer { connection.close() }
		_ = request(connection.send, connection.receive, 1, 640, 360, '')!
		wait_for_file(ready, 'ready\n')!
		connection.key('print -r -- reverse-history >> "$HOME/recalled"', '')!
		connection.key('\r', '')!
		wait_for_file(recalled, 'reverse-history\n')!
		connection.key('print -r -- up-history >> "$HOME/recalled"', '')!
		connection.key('\r', '')!
		wait_for_file(recalled, 'reverse-history\nup-history\n')!
		history := os.read_file(os.join_path(home, '.zsh_history')) or {
			return error('Zsh did not save history while the first Witty shell was still open')
		}
		if !history.contains('reverse-history') || !history.contains('up-history') {
			return error('Zsh history is missing commands from the open shell')
		}
	}
	os.rm(ready)!
	os.rm(recalled)!
	mut connection := connect_witty(executable, ['--command=/bin/zsh'], mut env)!
	defer { connection.close() }
	_ = request(connection.send, connection.receive, 1, 640, 360, '')!
	wait_for_file(ready, 'ready\n')!
	connection.key('\x1b[A', '\x1b[1;1:1A')!
	connection.key('\r', '')!
	wait_for_file(recalled, 'up-history\n')!
	connection.key('\x12', '\x1b[114:82;5:1u')!
	connection.key('reverse-history', '')!
	connection.key('\r', '')!
	wait_for_file(recalled, 'up-history\nreverse-history\n')!
	_ = request(connection.send, connection.receive, 6, 0, 0, '')!
	println('Witty persistent history with Up and Ctrl+R: PASS')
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
	cursor := os.args.len == 3 && os.args[2] == '--cursor'
	history := os.args.len == 3 && os.args[2] == '--history'
	if os.args.len != 2 && !btop && !cursor && !history {
		eprintln('usage: redraw-memory /path/to/witty [--btop | --cursor | --history]')
		exit(2)
	}
	if cursor {
		check_cursors(os.args[1]) or {
			eprintln(err)
			exit(1)
		}
		return
	}
	if history {
		check_history(os.args[1]) or {
			eprintln(err)
			exit(1)
		}
		return
	}
	check_redraws(os.args[1], btop) or {
		eprintln(err)
		exit(1)
	}
}
