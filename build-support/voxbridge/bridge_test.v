// SPDX-License-Identifier: GPL-2.0-or-later
module voxbridge

import os
import time

fn send_fixture_request(fd int, command Command, payload string) {
	mut header := []u8{len: request_size}
	for index, byte in [u8(0x50), 0x50, 0x41, 0x56, version, u8(command)] {
		header[index] = byte
	}
	header[8] = 80
	header[12] = 60
	header[16] = 31
	header[request_size - 4] = u8(payload.len)
	deadline := time.sys_mono_now() + u64(transfer_timeout)
	write_bytes(fd, header, deadline) or { panic(err) }
	write_bytes(fd, payload.bytes(), deadline) or { panic(err) }
}

fn send_fixture_reply(fd int, payload string) {
	mut header := []u8{len: response_size}
	for index, byte in [u8(0x50), 0x50, 0x41, 0x56, version] {
		header[index] = byte
	}
	header[response_size - 4] = u8(payload.len)
	deadline := time.sys_mono_now() + u64(transfer_timeout)
	write_bytes(fd, header, deadline) or { panic(err) }
	write_bytes(fd, payload.bytes(), deadline) or { panic(err) }
}

fn expect_client_reply(fd int, expected string, check_state bool) {
	reply := read_reply(fd, time.sys_mono_now() + u64(transfer_timeout)) or { panic(err) }
	assert reply.payload.bytestr() == expected
	if check_state {
		assert reply.header[8] == 31
	}
}

fn test_pending_frame_serves_cached_frame_and_keeps_input_order() {
	mut client_requests := os.pipe() or { panic(err) }
	mut client_replies := os.pipe() or { panic(err) }
	mut browser_requests := os.pipe() or { panic(err) }
	mut browser_replies := os.pipe() or { panic(err) }
	defer {
		client_requests.close()
		client_replies.close()
		browser_requests.close()
		browser_replies.close()
	}
	mut bridge := &Bridge{
		client_in:   client_requests.read_fd
		client_out:  client_replies.write_fd
		browser_in:  browser_requests.write_fd
		browser_out: browser_replies.read_fd
	}
	worker := spawn bridge.run()
	send_fixture_reply(browser_replies.write_fd, 'VEXT')
	expect_client_reply(client_replies.read_fd, 'VEXT', false)
	send_fixture_request(client_requests.write_fd, .build, '')
	first := read_request(browser_requests.read_fd, 0) or { panic(err) }
	assert first.command == .build
	send_fixture_reply(browser_replies.write_fd, 'old frame')
	expect_client_reply(client_replies.read_fd, 'old frame', false)

	send_fixture_request(client_requests.write_fd, .build, '')
	expect_client_reply(client_replies.read_fd, 'old frame', true)
	pending := read_request(browser_requests.read_fd, 0) or { panic(err) }
	assert pending.command == .build
	// The browser still owes that frame. The compositor can poll and send
	// input without waiting for it, and the browser receives input in order.
	send_fixture_request(client_requests.write_fd, .poll, '')
	expect_client_reply(client_replies.read_fd, '\x00', true)
	send_fixture_request(client_requests.write_fd, .key_input, 'first')
	expect_client_reply(client_replies.read_fd, '', true)
	for position in 0 .. 160 {
		mut move := []u8{len: pointer_size}
		move[12] = u8(position)
		send_fixture_request(client_requests.write_fd, .pointer, move.bytestr())
		expect_client_reply(client_replies.read_fd, '', true)
	}
	send_fixture_request(client_requests.write_fd, .key_input, 'second')
	expect_client_reply(client_replies.read_fd, '', true)
	send_fixture_reply(browser_replies.write_fd, 'new frame')
	first_key := read_request(browser_requests.read_fd, 0) or { panic(err) }
	assert first_key.command == .key_input && first_key.payload.bytestr() == 'first'
	send_fixture_reply(browser_replies.write_fd, '')
	move := read_request(browser_requests.read_fd, 0) or { panic(err) }
	assert move.is_pointer_move() && take_u32(move.payload, 12) == 159
	send_fixture_reply(browser_replies.write_fd, '')
	second_key := read_request(browser_requests.read_fd, 0) or { panic(err) }
	assert second_key.command == .key_input && second_key.payload.bytestr() == 'second'
	send_fixture_reply(browser_replies.write_fd, '')
	send_fixture_request(client_requests.write_fd, .build, '')
	expect_client_reply(client_replies.read_fd, 'new frame', true)
	updated := read_request(browser_requests.read_fd, 0) or { panic(err) }
	assert updated.command == .build
	send_fixture_reply(browser_replies.write_fd, 'frame after input')
	send_fixture_request(client_requests.write_fd, .poll, '')
	expect_client_reply(client_replies.read_fd, '\x01', true)
	send_fixture_request(client_requests.write_fd, .build, '')
	expect_client_reply(client_replies.read_fd, 'frame after input', true)
	send_fixture_request(client_requests.write_fd, .close, '')
	expect_client_reply(client_replies.read_fd, '', true)
	worker.wait() or { panic(err) }
}
