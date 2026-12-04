// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module voxbridge

import os
import time

#include <poll.h>
#include <signal.h>
#include <unistd.h>

struct C.pollfd {
mut:
	fd      i32
	events  i16
	revents i16
}

fn C.poll(&C.pollfd, uint, i32) i32
fn C.fork() i32
fn C.pipe(&i32) i32
fn C._exit(i32)

// Vox uses the standalone UI2 subset of desktop/app_process.v's VAPP v11.
const magic = u32(0x56415050)
const version = u8(11)
const request_size = 152
const response_size = 144
const state_size = 132
const pointer_size = 28
const pointer_move_phase = u32(0)
// Private to Vox and its relay. The desktop receives the VAPP poll result.
const poll_frame_tag = u8(2)
const quiet_polls_before_delay = u8(3)
const quiet_poll_ms = u8(200)
const max_payload = 16 * 1024 * 1024
const max_queued_requests = 2048
const browser_timeout = 60 * time.second
const transfer_timeout = 5 * time.second

enum Command as u8 {
	build        = 1
	handle
	key_input
	poll
	pointer
	close
	physical_key = 11
}

struct Request {
	header           [request_size]u8
	payload          []u8
	command          Command
	width            u32
	height           u32
	input_generation u64
}

struct Reply {
	header  [response_size]u8
	payload []u8
}

struct Bridge {
	client_in   int
	client_out  int
	browser_in  int
	browser_out int
mut:
	queue                  []Request = []Request{cap: max_queued_requests}
	queued_bytes           int
	waiting                ?Request
	started                u64
	build_pending          bool
	frame                  []u8
	frame_width            u32
	frame_height           u32
	frame_input_generation u64
	frame_ready            bool
	poll_frames            bool
	quiet_polls            u8
	dirty                  bool
	input_generation       u64
}

// Keep the browser in the PID started by the compositor. Its own child
// relays the pipes and exits when either side closes them. Headless invocations
// do not have compositor pipes and continue directly to the browser.
pub fn attach() ! {
	client_in := os.getenv('VINIX_REQUEST_FD').int()
	client_out := os.getenv('VINIX_RESPONSE_FD').int()
	if client_in < 3 || client_out < 3 || client_in == client_out { return }
	mut requests := [2]i32{}
	mut responses := [2]i32{}
	if C.pipe(&requests[0]) != 0 { return error('cannot create Vox request pipe') }
	if C.pipe(&responses[0]) != 0 {
		for fd in requests { os.fd_close(fd) }
		return error('cannot create Vox response pipe')
	}
	pid := C.fork()
	if pid < 0 {
		for fd in requests { os.fd_close(fd) }
		for fd in responses { os.fd_close(fd) }
		return error('cannot start Vox frame bridge')
	}
	if pid == 0 {
		os.fd_close(requests[0])
		os.fd_close(responses[1])
		unsafe { C.signal(C.SIGPIPE, C.SIG_IGN) }
		mut bridge := Bridge{
			client_in:   client_in
			client_out:  client_out
			browser_in:  requests[1]
			browser_out: responses[0]
		}
		bridge.run() or { eprintln('Vox frame bridge: ${err.msg()}') }
		C._exit(0)
	}
	for fd in [client_in, client_out, int(requests[1]), int(responses[0])] { os.fd_close(fd) }
	os.setenv('VINIX_REQUEST_FD', requests[0].str(), true)
	os.setenv('VINIX_RESPONSE_FD', responses[1].str(), true)
}

fn take_u32(bytes []u8, offset int) u32 {
	return u32(bytes[offset]) | u32(bytes[offset + 1]) << 8 | u32(bytes[offset + 2]) << 16 |
		u32(bytes[offset + 3]) << 24
}

fn wait_ready(fd int, events i16, deadline u64) bool {
	mut watched := C.pollfd{ fd: i32(fd), events: events }
	for {
		now := time.sys_mono_now()
		if now >= deadline { return false }
		ready := C.poll(&watched, 1, i32((deadline - now) / 1_000_000) + 1)
		if ready < 0 && C.errno == C.EINTR { continue }
		return ready > 0
	}
	return false
}

fn read_into(fd int, mut bytes []u8, deadline u64) ! {
	mut offset := 0
	for offset < bytes.len {
		if !wait_ready(fd, C.POLLIN, deadline) { return error('pipe read timed out') }
		count := int(C.read(fd, unsafe { &bytes[offset] }, uint(bytes.len - offset)))
		if count < 0 && (C.errno == C.EINTR || C.errno == C.EAGAIN) { continue }
		if count <= 0 { return error('pipe closed') }
		offset += count
	}
}

fn write_bytes(fd int, bytes []u8, deadline u64) ! {
	mut offset := 0
	for offset < bytes.len {
		if !wait_ready(fd, C.POLLOUT, deadline) { return error('pipe write timed out') }
		// The same bound also applies to a blocking browser pipe.
		count := int(C.write(fd, unsafe { &bytes[offset] }, uint(int_min(4096, bytes.len - offset))))
		if count < 0 && (C.errno == C.EINTR || C.errno == C.EAGAIN) { continue }
		if count <= 0 { return error('pipe closed') }
		offset += count
	}
}

fn int_min(first int, second int) int {
	return if first < second { first } else { second }
}

fn read_payload(fd int, length u32, limit u32, deadline u64) ![]u8 {
	if length > limit { return error('oversize protocol payload') }
	mut payload := []u8{len: int(length)}
	read_into(fd, mut payload, deadline) or {
		unsafe { payload.free() }
		return err
	}
	return payload
}

fn read_request(fd int, generation u64) !Request {
	mut header := [request_size]u8{}
	mut bytes := unsafe { (&header[0]).vbytes(request_size) }
	deadline := time.sys_mono_now() + u64(transfer_timeout)
	read_into(fd, mut bytes, deadline)!
	if take_u32(bytes, 0) != magic || header[4] != version {
		return error('invalid request header')
	}
	command := Command.from(header[5]) or { return error('unsupported request') }
	return Request{
		header:           header
		payload:          read_payload(fd, take_u32(bytes, request_size - 4), max_payload, deadline)!
		command:          command
		width:            take_u32(bytes, 8)
		height:           take_u32(bytes, 12)
		input_generation: generation
	}
}

fn read_reply(fd int, limit u32, deadline u64) !Reply {
	mut header := [response_size]u8{}
	mut bytes := unsafe { (&header[0]).vbytes(response_size) }
	read_into(fd, mut bytes, deadline)!
	if take_u32(bytes, 0) != magic || header[4] != version {
		return error('invalid response header')
	}
	return Reply{ header: header, payload: read_payload(fd, take_u32(bytes, response_size - 4), limit, deadline)! }
}

fn (bridge &Bridge) send_client_reply(reply &Reply) ! {
	deadline := time.sys_mono_now() + u64(transfer_timeout)
	write_bytes(bridge.client_out, unsafe { (&reply.header[0]).vbytes(response_size) }, deadline)!
	write_bytes(bridge.client_out, reply.payload, deadline)!
}

fn (bridge &Bridge) acknowledge(request &Request, payload []u8) ! {
	mut header := [response_size]u8{}
	for i in 0 .. 5 { header[i] = request.header[i] }
	for i in 0 .. state_size { header[8 + i] = request.header[16 + i] }
	for i in 0 .. 4 { header[response_size - 4 + i] = u8(u32(payload.len) >> (i * 8)) }
	bridge.send_client_reply(&Reply{ header: header, payload: payload })!
}

fn (request &Request) is_pointer_move() bool {
	return request.command == .pointer && request.payload.len == pointer_size
		&& take_u32(request.payload, 0) == pointer_move_phase
}

fn (mut bridge Bridge) enqueue(request Request) ! {
	// Keep the latest position in a run of pointer moves. Clicks, scrolls,
	// and keys stay in order while a document is rendering.
	if request.is_pointer_move() && bridge.queue.len > 0 {
		previous := bridge.queue.last()
		if previous.is_pointer_move() && take_u32(previous.payload, 4) == take_u32(request.payload, 4) {
			unsafe { previous.payload.free() }
			bridge.queue[bridge.queue.len - 1] = request
			return
		}
	}
	if bridge.queue.len == max_queued_requests || bridge.queued_bytes + request.payload.len > max_payload {
		return error('browser input queue is full')
	}
	bridge.queue << request
	bridge.queued_bytes += request.payload.len
}

fn (mut bridge Bridge) start_next() ! {
	if bridge.waiting != none || bridge.queue.len == 0 { return }
	request := bridge.queue[0]
	bridge.queue.delete(0)
	bridge.queued_bytes -= request.payload.len
	defer { unsafe { request.payload.free() } }
	deadline := time.sys_mono_now() + u64(transfer_timeout)
	write_bytes(bridge.browser_in, unsafe { (&request.header[0]).vbytes(request_size) }, deadline)!
	write_bytes(bridge.browser_in, request.payload, deadline)!
	bridge.waiting = Request{
		command:          request.command
		width:            request.width
		height:           request.height
		input_generation: request.input_generation
	}
	bridge.started = time.sys_mono_now()
}

fn (mut bridge Bridge) finish_request() ! {
	request := bridge.waiting or { return error('unexpected browser reply') }
	bridge.waiting = none
	limit := if request.command == .poll { u32(max_payload + 1) } else { u32(max_payload) }
	reply := read_reply(bridge.browser_out, limit, time.sys_mono_now() + u64(transfer_timeout))!
	if reply.payload.len > max_payload && reply.payload[0] != poll_frame_tag {
		unsafe { reply.payload.free() }
		return error('oversize browser reply')
	}
	if request.command == .build && reply.header[5] == 0 && reply.payload.len > 0 {
		first := bridge.frame.len == 0
		unsafe { bridge.frame.free() }
		bridge.frame = reply.payload
		bridge.frame_width = request.width
		bridge.frame_height = request.height
		bridge.frame_input_generation = request.input_generation
		bridge.frame_ready = !first
		bridge.build_pending = false
		if first { bridge.send_client_reply(&reply)! }
		return
	}
	defer { unsafe { reply.payload.free() } }
	if reply.header[5] != 0 || request.command == .build {
		return error('browser rejected a request')
	}
	if request.command == .poll && reply.payload.len > 0 {
		if reply.payload[0] == poll_frame_tag {
			bridge.poll_frames = true
			if request.input_generation == bridge.input_generation {
				if reply.payload.len > 1 {
					unsafe { bridge.frame.free() }
					bridge.frame = reply.payload[1..].clone()
					bridge.frame_input_generation = request.input_generation
					bridge.frame_ready = true
					bridge.quiet_polls = 0
				} else if bridge.quiet_polls < quiet_polls_before_delay {
					bridge.quiet_polls++
				}
			}
		} else if reply.payload[0] != 0 {
			bridge.dirty = true
		}
	}
}

fn (mut bridge Bridge) handle(request Request) !bool {
	mut queued := false
	defer { if !queued { unsafe { request.payload.free() } } }
	match request.command {
		.build {
			if bridge.frame.len > 0 { bridge.acknowledge(&request, bridge.frame)! }
			if (bridge.frame_ready || bridge.poll_frames) && bridge.frame_width == request.width && bridge.frame_height == request.height
				&& bridge.frame_input_generation == request.input_generation {
				bridge.frame_ready = false
			} else if !bridge.build_pending {
				bridge.enqueue(request)!
				queued = true
				bridge.build_pending = true
				bridge.frame_ready = false
				bridge.quiet_polls = 0
				bridge.dirty = false
			}
		}
		.poll {
			changed := bridge.frame_ready || bridge.dirty
			// Keep processing timers on a quiet page. The compositor can leave
			// more time between probes until a frame or input arrives.
			if !changed && bridge.quiet_polls == quiet_polls_before_delay {
				poll := [u8(0), quiet_poll_ms, 0, 0, 0]!
				bridge.acknowledge(&request, unsafe { (&poll[0]).vbytes(5) })!
			} else {
				poll := [u8(changed)]!
				bridge.acknowledge(&request, unsafe { (&poll[0]).vbytes(1) })!
			}
			if bridge.waiting == none && bridge.queue.len == 0 {
				bridge.enqueue(request)!
				queued = true
			}
		}
		.close {
			bridge.acknowledge(&request, [])!
			return false
		}
		else {
			bridge.enqueue(request)!
			queued = true
			bridge.input_generation++
			bridge.frame_ready = false
			bridge.quiet_polls = 0
			bridge.acknowledge(&request, [])!
		}
	}
	return true
}

fn (mut bridge Bridge) run() ! {
	// The actual browser advertises its window settings in the initial reply.
	hello := read_reply(bridge.browser_out, max_payload, time.sys_mono_now() + u64(browser_timeout))!
	bridge.send_client_reply(&hello)!
	unsafe { hello.payload.free() }
	for {
		bridge.start_next()!
		mut timeout := i32(-1)
		if bridge.waiting != none {
			now := time.sys_mono_now()
			deadline := bridge.started + u64(browser_timeout)
			if now >= deadline { return error('browser stopped responding') }
			timeout = i32((deadline - now) / 1_000_000) + 1
		}
		mut watched := [C.pollfd{ fd: i32(bridge.client_in), events: C.POLLIN }, C.pollfd{
			fd:     i32(bridge.browser_out)
			events: C.POLLIN
		}]!
		ready := C.poll(&watched[0], 2, timeout)
		if ready < 0 && C.errno == C.EINTR { continue }
		if ready < 0 { return error('cannot wait for application pipes') }
		if ready == 0 { return error('browser stopped responding') }
		if watched[1].revents & C.POLLIN != 0 {
			bridge.finish_request()!
		} else if watched[1].revents != 0 {
			return
		}
		if watched[0].revents & C.POLLIN != 0 {
			request := read_request(bridge.client_in, bridge.input_generation)!
			if !bridge.handle(request)! { return }
		} else if watched[0].revents != 0 {
			return
		}
	}
}
