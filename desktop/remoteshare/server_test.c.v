// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module remoteshare

import compress.zlib
import desktop.sessionipc
import desktop.windowfb
import os
import time
import tools.packages.audiopcm

#include <poll.h>

struct C.pollfd {
mut:
	fd      i32
	events  i16
	revents i16
}

fn C.poll(&C.pollfd, uint, int) int
fn C.shutdown(int, int) int

fn screen_share_test_root() string {
	return os.getenv_opt('VINIX_SCREEN_SHARE_TEST_ROOT') or { os.temp_dir() }
}

fn connect_test_peer(mut server Server, now i64) !&windowfb.Connection {
	base := os.join_path(screen_share_test_root(), 'vinix-share-${os.getpid()}')
	old_base := os.getenv_opt('VINIX_SESSION_RUNTIME')
	os.mkdir(base)!
	defer {
		if previous := old_base {
			os.setenv('VINIX_SESSION_RUNTIME', previous, true)
		} else {
			os.unsetenv('VINIX_SESSION_RUNTIME')
		}
	}
	os.setenv('VINIX_SESSION_RUNTIME', base, true)
	server.invite(now)!
	path := sessionipc.session_runtime_directory() + '/screen-share'
	assert os.lstat(path)!.mode & 0o777 == 0o600
	peer := windowfb.connect(path)!
	server.tick(Frame{}, false, now)
	assert server.phase() == .consent
	assert !os.exists(path)
	// This test retires the listening endpoint immediately, including the lock.
	os.rmdir_all(base)!
	return peer
}

fn send_bytes(fd int, data []u8) {
	assert C.write(fd, data.data, u32(data.len)) == data.len
}

fn read_bytes(fd int, length int) ![]u8 {
	out := []u8{len: length}
	sessionipc.session_read_exact(fd, out.data, length, 100)!
	return out
}

fn no_bytes_available(fd int) bool {
	mut byte := u8(0)
	return C.recv(fd, &byte, 1, C.MSG_PEEK) < 0 && C.errno in [C.EAGAIN, C.EWOULDBLOCK]!
}

fn queue_server_init(mut server Server, peer_fd int, frame Frame, now i64, access Access) ! {
	if access == .view_only { assert server.approve(frame, now) }
	else { assert server.approve_with_access(frame, now, access) }
	server.tick(frame, true, now)
	assert read_bytes(peer_fd, version.len)! == version.bytes()
	send_bytes(peer_fd, 'RFB 0'.bytes())
	server.tick(frame, false, now)
	assert no_bytes_available(peer_fd)
	send_bytes(peer_fd, '03.008\n'.bytes())
	server.tick(frame, false, now)
	server.tick(frame, false, now)
	assert read_bytes(peer_fd, 2)! == [u8(1), 1]
	send_bytes(peer_fd, [u8(1)])
	server.tick(frame, false, now)
	server.tick(frame, false, now)
	assert read_bytes(peer_fd, 4)! == [u8(0), 0, 0, 0]
	send_bytes(peer_fd, [u8(1)])
	server.tick(frame, false, now)
	assert !server.take_handshake_completed()
}

fn finish_handshake(mut server Server, peer_fd int, frame Frame, now i64, access Access) ! {
	queue_server_init(mut server, peer_fd, frame, now, access)!
	server.tick(frame, false, now)
	init := read_bytes(peer_fd, 24 + desktop_name.len)!
	width, height := output_size(frame)
	assert get_u16(init.data, 0) == width
	assert get_u16(init.data, 2) == height
	assert init[4..8] == [u8(32), 24, 0, 1]
	assert get_u32(init.data, 20) == u32(desktop_name.len)
	assert init[24..].bytestr() == desktop_name
	assert server.take_handshake_completed()
	assert !server.take_handshake_completed()
}

fn test_consent_and_view_only_rfb() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := [u32(0xffffff), 0x123456, 0xff0000, 0, 0xffffffff, 0x00ff00, 0x0000ff, 0, 0xffffff,
		0xffffffff]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 4, height: 2, stride: 5 }
	server.tick(frame, true, 200)
	assert no_bytes_available(peer.fd)
	finish_handshake(mut server, peer.fd, frame, 300, .view_only)!

	// A key, pointer click and split clipboard message have no side effects.
	send_bytes(peer.fd, [u8(4), 1, 0, 0, 0, 0, 0, 97, 5, 1, 0, 1, 0, 0, 6, 0, 0, 0, 0, 0, 0, 3,
		97])
	server.tick(frame, false, 310)
	assert no_bytes_available(peer.fd)
	assert !server.input_pending()
	assert !server.approve_with_access(frame, 311, .control)
	send_bytes(peer.fd, [u8(98), 99, 3, 0, 0, 1, 0, 0, 0, 2, 0, 1])
	server.tick(frame, false, 320)
	update := read_bytes(peer.fd, 24)!
	assert update == [u8(0), 0, 0, 1, 0, 1, 0, 0, 0, 2, 0, 1, 0, 0, 0, 0, 0x56, 0x34, 0x12, 0,
		0, 0, 0xff, 0]

	// The viewer can request a big-endian RGB565 update and block for redraws.
	send_bytes(peer.fd, [u8(0), 0, 0, 0, 16, 16, 1, 1, 0, 31, 0, 63, 0, 31, 11, 5, 0, 0, 0, 0,
		3, 1, 0, 0, 0, 1, 0, 2, 0, 1])
	server.tick(frame, false, 530)
	assert no_bytes_available(peer.fd)
	server.tick(frame, true, 540)
	assert read_bytes(peer.fd, 20)! == [u8(0), 0, 0, 1, 0, 0, 0, 1, 0, 2, 0, 1, 0, 0, 0, 0, 0x07,
		0xe0, 0x00, 0x1f]
	send_bytes(peer.fd, [u8(3), 0, 0, 4, 0, 0, 0, 2, 0, 1])
	server.tick(frame, false, 750)
	assert read_bytes(peer.fd, 4)! == [u8(0), 0, 0, 0]
	server.stop()
	assert server.phase() == .off
	assert server.input_fd() == -1
	mut byte := u8(0)
	assert C.recv(peer.fd, &byte, 1, 0) == 0
}

fn test_video_pause_keeps_pending_frame_requests_and_clipboard_consent() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	mut pixels := [u32(0x123456)]!
	frame := Frame{pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1}
	finish_handshake(mut server, peer.fd, frame, 200, .timed_view_only)!
	request := [u8(3), 0, 0, 0, 0, 0, 0, 1, 0, 1]
	send_bytes(peer.fd, request)
	server.tick(frame, true, 300)
	assert read_bytes(peer.fd, 20)![16..] == [u8(0x56), 0x34, 0x12, 0]

	// Defer the first write so the fully encoded frame is still unsent.
	send_bytes(peer.fd, request)
	assert server.read_client(500)
	server.queue_frame(frame, 500)
	assert server.queued_frame && server.sent == 0
	assert server.set_video_paused(true, 501)
	assert server.video_paused() && server.requested && server.length == 0
	assert !server.pending_frame() && server.input_events() == C.POLLIN
	pixels[0] = 0xabcdef
	server.tick(frame, true, 800)
	assert no_bytes_available(peer.fd)
	assert server.send_clipboard('separately approved', 801)
	server.tick(frame, false, 801)
	assert read_bytes(peer.fd, 27)![8..].bytestr() == 'separately approved'
	assert server.take_clipboard_send_completed()
	assert no_bytes_available(peer.fd)
	assert server.set_video_paused(false, 900)
	assert !server.video_paused() && server.pending_frame()
	server.tick(frame, false, 900)
	assert read_bytes(peer.fd, 20)![16..] == [u8(0xef), 0xcd, 0xab, 0]

	deadline := 200 + timed_view_ms
	assert server.set_video_paused(true, deadline - 1)
	assert server.remaining_ms(deadline - 1) == 1
	send_bytes(peer.fd, request)
	assert !server.set_video_paused(false, deadline)
	assert server.phase() == .off && !server.video_paused()
	assert server.take_stop_reason() == .view_expired
	mut byte := u8(0)
	assert C.recv(peer.fd, &byte, 1, 0) == 0
}

fn test_video_pause_closes_a_transport_with_a_partly_written_frame() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := []u32{len: max_width * max_height}
	defer { unsafe { pixels.free() } }
	frame := Frame{pixels: pixels.data, width: max_width, height: max_height, stride: max_width}
	finish_handshake(mut server, peer.fd, frame, 200, .view_only)!
	send_bytes(peer.fd, [u8(3), 0, 0, 0, 0, 0, 2, 128, 1, 224])
	server.tick(frame, false, 300)
	sent := server.sent
	assert server.queued_frame && sent > 0 && sent < server.length
	assert !server.set_video_paused(true, 301)
	assert server.phase() == .off && server.take_stop_reason() == .local_request
	assert !server.video_paused() && !server.set_video_paused(false, 302)
	assert read_bytes(peer.fd, sent)!.len == sent
	mut byte := u8(0)
	assert C.recv(peer.fd, &byte, 1, 0) == 0
}

fn test_video_pause_allows_only_view_only_grants_and_preserves_resize_checks() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := [u32(0), 0]!
	frame := Frame{pixels: unsafe { &pixels[0] }, width: 2, height: 1, stride: 2}
	assert !server.set_video_paused(true, 101)
	finish_handshake(mut server, peer.fd, frame, 200, .control)!
	assert !server.set_video_paused(true, 201)
	assert !server.video_paused() && server.controlling()
	server.revoke_control()
	assert server.set_video_paused(true, 202)
	server.tick(Frame{...frame, width: 1}, true, 203)
	assert server.phase() == .off && server.take_stop_reason() == .framebuffer_resized
	assert !server.video_paused()
}

fn test_deny_and_eager_peer_never_receive_pixels() ! {
	mut server := Server{}
	defer { server.stop() }
	mut first := connect_test_peer(mut server, 100)!
	defer { first.close() }
	server.stop()
	assert !server.take_handshake_completed()
	mut byte := u8(0)
	assert C.recv(first.fd, &byte, 1, 0) == 0
	mut second := connect_test_peer(mut server, 200)!
	defer { second.close() }
	send_bytes(second.fd, [u8(1)])
	server.tick(Frame{}, false, 210)
	assert server.phase() == .off
	assert !server.take_handshake_completed()
	assert C.recv(second.fd, &byte, 1, 0) <= 0
}

fn test_expired_consent_disconnects_without_a_handshake() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	server.tick(Frame{}, false, 100 + consent_ms)
	assert server.phase() == .off
	assert !server.take_handshake_completed()
	assert server.take_stop_reason() == .unspecified
	mut byte := u8(0)
	assert C.recv(peer.fd, &byte, 1, 0) == 0
}

fn test_countdown_follows_invitation_and_consent_deadlines() ! {
	base := os.join_path(screen_share_test_root(), 'vinix-invite-${os.getpid()}')
	old_base := os.getenv_opt('VINIX_SESSION_RUNTIME')
	os.mkdir(base)!
	os.setenv('VINIX_SESSION_RUNTIME', base, true)
	defer {
		if previous := old_base {
			os.setenv('VINIX_SESSION_RUNTIME', previous, true)
		} else {
			os.unsetenv('VINIX_SESSION_RUNTIME')
		}
		os.rmdir_all(base) or { panic(err) }
	}
	mut server := Server{}
	defer { server.stop() }
	path := sessionipc.session_runtime_directory() + '/screen-share'
	invited := i64(100)
	server.invite(invited)!
	assert server.remaining_ms(invited) == invitation_ms
	server.tick(Frame{}, false, invited + invitation_ms - 1)
	assert server.phase() == .waiting && server.remaining_ms(invited + invitation_ms - 1) == 1
	assert server.remaining_ms(invited + invitation_ms) == 0
	server.tick(Frame{}, false, invited + invitation_ms)
	assert server.phase() == .off && !os.exists(path)
	assert server.take_stop_reason() == .unspecified

	fresh := invited + invitation_ms + 1
	server.invite(fresh)!
	mut peer := windowfb.connect(path)!
	defer { peer.close() }
	connected := fresh + invitation_ms - 1
	server.tick(Frame{}, false, connected)
	assert server.phase() == .consent && server.remaining_ms(connected) == consent_ms
	deadline := connected + consent_ms
	server.tick(Frame{}, false, deadline - 1)
	assert server.phase() == .consent && server.remaining_ms(deadline - 1) == 1
	assert no_bytes_available(peer.fd)
	assert server.remaining_ms(deadline) == 0
	pixels := [u32(0)]!
	frame := Frame{pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1}
	assert !server.approve(frame, deadline)
	assert server.phase() == .off && server.remaining_ms(deadline) == 0
	assert server.take_stop_reason() == .unspecified && !server.take_handshake_completed()
	mut byte := u8(0)
	assert C.recv(peer.fd, &byte, 1, 0) == 0
}

fn test_pending_peer_readiness_retires_half_closed_viewer_and_allows_fresh_invitation() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	mut descriptor := C.pollfd{fd: i32(server.input_fd()), events: server.input_events()}
	assert C.poll(&descriptor, 1, 0) == 0
	assert no_bytes_available(peer.fd)
	assert C.shutdown(peer.fd, C.SHUT_WR) == 0
	assert C.poll(&descriptor, 1, 1000) == 1
	assert descriptor.revents & C.POLLIN != 0
	server.tick(Frame{}, false, 101)
	assert server.phase() == .off && server.input_fd() == -1
	assert server.take_stop_reason() == .unspecified && !server.take_handshake_completed()
	mut byte := u8(0)
	assert C.recv(peer.fd, &byte, 1, 0) == 0

	mut fresh := connect_test_peer(mut server, 102)!
	defer { fresh.close() }
	assert no_bytes_available(fresh.fd)
	pixels := [u32(0)]!
	frame := Frame{pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1}
	finish_handshake(mut server, fresh.fd, frame, 103, .view_only)!
}

fn test_consent_refuses_a_peer_that_closed_or_sent_early_data_before_the_approval_click() ! {
	mut server := Server{}
	defer { server.stop() }
	pixels := [u32(0)]!
	frame := Frame{pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1}
	for early_data in [false, true] {
		mut peer := connect_test_peer(mut server, 100)!
		defer { peer.close() }
		if early_data {
			send_bytes(peer.fd, version.bytes())
		} else {
			assert C.shutdown(peer.fd, C.SHUT_WR) == 0
		}
		assert !server.approve_with_access(frame, 101, .control)
		assert server.phase() == .off && !server.take_handshake_completed()
		assert server.take_stop_reason() == .unspecified
		mut byte := u8(0)
		count := C.recv(peer.fd, &byte, 1, 0)
		assert count == 0 || (count < 0 && C.errno == C.ECONNRESET)
	}
}

fn test_handshake_completion_requires_the_final_write_and_survives_same_tick_eof() ! {
	mut server := Server{}
	defer { server.stop() }
	pixels := [u32(0)]!
	frame := Frame{pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1}
	mut partial := connect_test_peer(mut server, 100)!
	defer { partial.close() }
	assert server.approve(frame, 200)
	server.tick(frame, false, 200)
	assert read_bytes(partial.fd, version.len)! == version.bytes()
	send_bytes(partial.fd, 'RFB 0'.bytes())
	server.tick(frame, false, 201)
	server.tick(frame, false, 199 + handshake_ms)
	assert server.phase() == .sharing && !server.take_handshake_completed()
	server.tick(frame, false, 200 + handshake_ms)
	assert server.phase() == .off && !server.take_handshake_completed()
	assert server.take_stop_reason() == .handshake_timed_out
	assert server.take_stop_reason() == .unspecified
	mut byte := u8(0)
	assert C.recv(partial.fd, &byte, 1, 0) == 0

	mut departed := connect_test_peer(mut server, 12_000)!
	assert server.approve(frame, 12_001)
	departed.close()
	server.tick(frame, false, 12_001 + handshake_ms)
	assert server.phase() == .off && !server.take_handshake_completed()
	assert server.take_stop_reason() == .viewer_disconnected
	assert server.take_stop_reason() == .unspecified

	mut abandoned := connect_test_peer(mut server, 20_000)!
	queue_server_init(mut server, abandoned.fd, frame, 20_001, .view_only)!
	abandoned.close()
	server.tick(frame, false, 20_002)
	assert server.phase() == .off && !server.take_handshake_completed()
	assert server.take_stop_reason() == .viewer_disconnected

	mut viewer := connect_test_peer(mut server, 30_000)!
	defer { viewer.close() }
	queue_server_init(mut server, viewer.fd, frame, 30_001, .view_only)!
	assert C.shutdown(viewer.fd, C.SHUT_WR) == 0
	server.tick(frame, false, 30_002)
	assert server.phase() == .off
	assert read_bytes(viewer.fd, 24 + desktop_name.len)![24..].bytestr() == desktop_name
	assert server.take_handshake_completed()
	assert !server.take_handshake_completed()
	server.stop()
	assert server.take_stop_reason() == .viewer_disconnected
	assert server.take_stop_reason() == .unspecified
}

fn test_bounded_backpressure_reports_a_stall_since_the_last_successful_write() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := []u32{len: max_width * max_height}
	frame := Frame{ pixels: pixels.data, width: max_width, height: max_height, stride: max_width }
	finish_handshake(mut server, peer.fd, frame, 200, .view_only)!
	buffer_size := 4096
	assert C.setsockopt(server.input_fd(), C.SOL_SOCKET, C.SO_SNDBUF, &buffer_size, u32(sizeof(int))) == 0
	send_bytes(peer.fd, [u8(3), 0, 0, 0, 0, 0, 2, 128, 1, 224])
	server.tick(frame, false, 300)
	assert server.state == .sharing && server.sent < server.length
	server.tick(frame, false, 299 + write_timeout_ms)
	assert server.state == .sharing
	assert read_bytes(peer.fd, server.sent)!.len > 0
	server.tick(frame, false, 300 + write_timeout_ms)
	assert server.state == .sharing && server.last_write == 300 + write_timeout_ms
	server.tick(frame, false, 300 + 2 * write_timeout_ms)
	assert server.state == .off && server.output.cap == 0
	assert server.take_stop_reason() == .write_stalled
	assert server.take_stop_reason() == .unspecified
	mut fresh := connect_test_peer(mut server, 30_000)!
	defer { fresh.close() }
	finish_handshake(mut server, fresh.fd, frame, 30_001, .view_only)!
	assert C.setsockopt(server.input_fd(), C.SOL_SOCKET, C.SO_SNDBUF, &buffer_size, u32(sizeof(int))) == 0
	send_bytes(fresh.fd, [u8(3), 0, 0, 0, 0, 0, 2, 128, 1, 224])
	server.tick(frame, false, 30_002)
	assert server.state == .sharing && server.sent < server.length
	fresh.close()
	server.tick(frame, false, 30_002 + write_timeout_ms)
	assert server.phase() == .off && server.take_stop_reason() == .viewer_disconnected
	assert server.take_stop_reason() == .unspecified
}

fn test_approved_protocol_rejection_closes_the_current_share() ! {
	mut server := Server{}
	defer { server.stop() }
	pixels := [u32(0)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	mut legacy := connect_test_peer(mut server, 100)!
	defer { legacy.close() }
	assert server.approve(frame, 101)
	server.tick(frame, false, 102)
	assert read_bytes(legacy.fd, version.len)! == version.bytes()
	send_bytes(legacy.fd, 'RFB 003.007\n'.bytes())
	server.tick(frame, false, 103)
	assert server.phase() == .off && server.input_fd() == -1
	assert !server.take_handshake_completed()
	assert server.take_stop_reason() == .protocol_rejected
	assert server.take_stop_reason() == .unspecified
	mut byte := u8(0)
	assert C.recv(legacy.fd, &byte, 1, 0) == 0

	mut indexed := connect_test_peer(mut server, 200)!
	defer { indexed.close() }
	finish_handshake(mut server, indexed.fd, frame, 201, .view_only)!
	// This server supports true color formats only.
	mut indexed_format := []u8{len: 20}
	indexed_format[4] = 8
	indexed_format[5] = 8
	send_bytes(indexed.fd, indexed_format)
	server.tick(frame, false, 202)
	assert server.phase() == .off && server.input_fd() == -1
	assert server.take_stop_reason() == .protocol_rejected
	assert server.take_stop_reason() == .unspecified
	assert C.recv(indexed.fd, &byte, 1, 0) == 0
}

fn test_framebuffer_resize_ends_only_an_approved_grant_and_allows_a_fresh_viewer() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := [u32(0), 0]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 2, height: 1, stride: 2 }
	resized := Frame{ ...frame, width: 1 }
	server.tick(frame, true, 125)
	server.tick(resized, true, 150)
	assert server.phase() == .consent && no_bytes_available(peer.fd)
	assert server.take_stop_reason() == .unspecified
	finish_handshake(mut server, peer.fd, frame, 200, .view_only)!
	server.tick(resized, true, 300)
	assert server.phase() == .off
	assert server.take_stop_reason() == .framebuffer_resized
	assert server.take_stop_reason() == .unspecified
	mut byte := u8(0)
	assert C.recv(peer.fd, &byte, 1, 0) == 0
	mut fresh := connect_test_peer(mut server, 400)!
	defer { fresh.close() }
	finish_handshake(mut server, fresh.fd, resized, 500, .view_only)!
	server.tick(Frame{ ...frame, stride: 0 }, true, 600)
	assert server.phase() == .off
	assert server.take_stop_reason() == .unspecified
	assert C.recv(fresh.fd, &byte, 1, 0) == 0
}

fn test_control_delivers_ordered_input_and_can_be_revoked() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := []u32{len: 1280 * 960}
	frame := Frame{ pixels: pixels.data, width: 1280, height: 960, stride: 1280 }
	finish_handshake(mut server, peer.fd, frame, 200, .control)!
	assert server.controlling()
	assert !server.clipboard_available()
	assert !server.arm_clipboard(200)
	assert !server.send_clipboard('local text', 200)
	send_bytes(peer.fd, [u8(4), 1, 0])
	server.tick(frame, false, 210)
	assert !server.input_pending()
	send_bytes(peer.fd, [u8(0), 0, 0, 0, 97, 5, 1, 2, 127, 1, 223, 4, 0, 0, 0, 0, 0, 0, 97])
	server.tick(frame, false, 220)
	assert server.take_input()? == InputEvent{ kind: .key, key: 97, down: true }
	assert server.take_input()? == InputEvent{ kind: .pointer, x: 1279, y: 959, buttons: 1 }
	assert server.take_input()? == InputEvent{ kind: .key, key: 97 }
	assert !server.input_pending()

	for key in 0 .. input_capacity + 2 {
		send_bytes(peer.fd, [u8(4), 1, 0, 0, 0, 0, 0, u8(key)])
	}
	server.tick(frame, false, 230)
	assert server.input_count == input_capacity
	assert server.take_input()?.key == 0
	server.tick(frame, false, 240)
	assert server.input_count == input_capacity
	assert server.take_input()?.key == 1
	server.revoke_control()
	assert server.phase() == .sharing && !server.controlling() && !server.input_pending()
	server.tick(frame, false, 250)
	assert !server.input_pending()
	assert !server.approve_with_access(frame, 260, .control)
}

fn test_control_expiry_clears_queued_input_and_keeps_video_on_the_same_socket() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := [u32(0x123456)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	finish_handshake(mut server, peer.fd, frame, 200, .control)!
	deadline := i64(300_200)
	assert server.remaining_ms(200) == 300_000
	assert server.remaining_ms(deadline - 1) == 1
	assert server.remaining_ms(deadline) == 0
	key := [u8(4), 1, 0, 0, 0, 0, 0, 97]
	send_bytes(peer.fd, key)
	server.tick(frame, false, deadline - 2)
	assert server.take_input()?.key == 97
	send_bytes(peer.fd, key)
	server.tick(frame, false, deadline - 1)
	assert server.controlling() && server.input_pending() && !server.take_control_expired()
	share_fd := server.input_fd()
	send_bytes(peer.fd, key)
	send_bytes(peer.fd, [u8(3), 0, 0, 0, 0, 0, 0, 1, 0, 1])
	server.tick(frame, true, deadline)
	assert server.input_fd() == share_fd && server.control_revoked()
	assert !server.input_pending() && server.take_input() == none
	assert server.take_control_expired() && !server.take_control_expired()
	assert server.take_stop_reason() == .unspecified
	assert read_bytes(peer.fd, 20)![16..] == [u8(0x56), 0x34, 0x12, 0]
	assert !server.approve_with_access(frame, deadline + 1, .control)

	server.stop_for(.local_request)
	mut fresh := connect_test_peer(mut server, deadline + 2)!
	defer { fresh.close() }
	finish_handshake(mut server, fresh.fd, frame, deadline + 3, .control)!
	server.tick(frame, false, deadline + 300_002)
	assert server.controlling() && !server.take_control_expired()
	server.revoke_control()
	assert server.remaining_ms(deadline + 300_002) == 0
	server.tick(frame, false, deadline + 300_003)
	assert server.control_revoked() && !server.take_control_expired()
}

fn test_control_deadline_does_not_replace_a_connection_stop() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	pixels := [u32(0)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	finish_handshake(mut server, peer.fd, frame, 200, .control)!
	peer.close()
	server.tick(frame, false, 300_200)
	assert server.phase() == .off && server.take_stop_reason() == .viewer_disconnected
	assert !server.take_control_expired()
}

fn test_timed_view_expires_despite_viewer_activity_and_revokes_pending_transfers() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := [u32(0x123456)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	finish_handshake(mut server, peer.fd, frame, 200, .timed_view_only)!
	assert server.timed_viewing() && !server.controlling()
	deadline := i64(900_200)
	assert server.remaining_ms(200) == 900_000
	assert server.remaining_ms(deadline - 1) == 1
	assert server.remaining_ms(deadline) == 0
	send_bytes(peer.fd, [u8(4), 1, 0, 0, 0, 0, 0, 97])
	send_bytes(peer.fd, [u8(3), 0, 0, 0, 0, 0, 0, 1, 0, 1])
	server.tick(frame, true, deadline - 1)
	assert !server.input_pending() && server.timed_viewing()
	assert read_bytes(peer.fd, 20)![16..] == [u8(0x56), 0x34, 0x12, 0]
	assert server.send_clipboard('expired clipboard', deadline - 1)
	server.upload = FileUpload{
		phase: .ready
		body: [u8(42)]
		deadline: deadline + 1000
	}
	server.tick(frame, false, deadline)
	assert server.phase() == .off && !server.timed_viewing()
	assert !server.clipboard_send_pending() && !server.take_clipboard_send_completed()
	assert server.upload_phase() == .idle && server.upload.body.cap == 0
	assert server.take_transfer_expirations() == TransferExpirations{}
	assert server.take_stop_reason() == .view_expired
	assert server.take_stop_reason() == .unspecified
	mut byte := u8(0)
	assert C.recv(peer.fd, &byte, 1, 0) == 0
	assert !server.approve_with_access(frame, deadline + 1, .timed_view_only)

	mut fresh := connect_test_peer(mut server, deadline + 2)!
	defer { fresh.close() }
	finish_handshake(mut server, fresh.fd, frame, deadline + 3, .view_only)!
	assert server.remaining_ms(deadline + 3) == 0
	server.tick(frame, false, deadline + 900_003)
	assert server.phase() == .sharing && !server.timed_viewing()
}

fn test_an_approved_view_can_be_limited_once_while_paused() ! {
	mut server := Server{}
	defer { server.stop() }
	assert !server.limit_view(100)
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	assert !server.limit_view(101)
	pixels := [u32(0x123456)]!
	frame := Frame{pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1}
	finish_handshake(mut server, peer.fd, frame, 110, .view_only)!
	assert server.can_limit_view() && server.remaining_ms(120) == 0
	assert server.set_video_paused(true, 130)
	assert server.send_clipboard('approved locally', 131)
	assert server.limit_view(140)
	assert server.video_paused() && server.clipboard_send_pending()
	assert !server.can_limit_view() && server.remaining_ms(140) == 900_000
	assert !server.limit_view(150) && server.remaining_ms(150) == 899_990
	assert server.remaining_ms(900_139) == 1
	assert !server.limit_view(900_140)
	assert server.phase() == .off && server.take_stop_reason() == .view_expired
	mut byte := u8(0)
	assert C.recv(peer.fd, &byte, 1, 0) == 0
}

fn test_limiting_view_refuses_control_and_an_observably_closed_viewer() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	pixels := [u32(0)]!
	frame := Frame{pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1}
	finish_handshake(mut server, peer.fd, frame, 110, .control)!
	assert !server.can_limit_view() && !server.limit_view(120)
	assert !server.shorten_view(120)
	assert server.controlling() && server.remaining_ms(120) == 299_990
	server.revoke_control()
	assert server.can_limit_view()
	peer.close()
	assert !server.limit_view(130)
	assert server.phase() == .off && server.take_stop_reason() == .viewer_disconnected
}

fn test_five_minute_limit_can_start_on_an_untimed_view() ! {
	mut server := Server{}
	defer { server.stop() }
	assert !server.shorten_view(100)
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	assert !server.shorten_view(101)
	pixels := [u32(0)]!
	frame := Frame{pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1}
	finish_handshake(mut server, peer.fd, frame, 110, .view_only)!
	assert server.shorten_view(120)
	assert server.remaining_ms(120) == 300_000
	assert !server.shorten_view(120) && !server.limit_view(121)
	assert !server.shorten_view(300_119) && server.remaining_ms(300_119) == 1
	assert !server.shorten_view(300_120)
	assert server.phase() == .off && server.take_stop_reason() == .view_expired
}

fn test_timed_view_preserves_an_observable_peer_disconnect_at_the_deadline() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	pixels := [u32(0)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	finish_handshake(mut server, peer.fd, frame, 200, .timed_view_only)!
	peer.close()
	server.tick(frame, false, 900_200)
	assert server.phase() == .off && server.take_stop_reason() == .viewer_disconnected
}

fn test_clipboard_requires_one_local_send_or_receive_per_transfer() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := [u32(0)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	assert !server.arm_clipboard(100)
	assert !server.send_clipboard('local text', 100)
	finish_handshake(mut server, peer.fd, frame, 200, .view_only)!

	// Arming cannot reclassify a message that has already started.
	send_bytes(peer.fd, [u8(6), 0, 0, 0, 0, 0, 0, 2, `a`])
	server.tick(frame, false, 250)
	assert !server.arm_clipboard(250)
	send_bytes(peer.fd, [u8(`b`)])
	server.tick(frame, false, 251)
	assert server.clipboard_phase() == .idle
	assert no_bytes_available(peer.fd)

	assert server.arm_clipboard(260)
	send_bytes(peer.fd, [u8(6), 0, 0, 0, 0, 0, 0, 3, `M`])
	server.tick(frame, false, 270)
	assert server.clipboard_phase() == .waiting
	assert server.take_clipboard(270) == none
	send_bytes(peer.fd, [u8(0xfc), `\n`, 6, 0, 0, 0, 0, 0, 0, 1, `x`])
	server.tick(frame, false, 280)
	assert server.clipboard_phase() == .received
	assert !server.arm_clipboard(280)
	text := server.take_clipboard(280)?
	assert text == 'Mü\n'
	unsafe { text.free() }
	assert server.take_clipboard(281) == none
	assert no_bytes_available(peer.fd)

	assert !server.send_clipboard('unsupported €', 290)
	assert !server.send_clipboard('unsafe \x1b', 290)
	assert !server.send_clipboard('', 290)
	assert server.send_clipboard('Café\r\n\t', 290)
	assert !server.send_clipboard('second send', 290)
	assert no_bytes_available(peer.fd)
	assert !server.take_clipboard_send_completed()
	server.tick(frame, false, 290)
	assert read_bytes(peer.fd, 14)! == [u8(3), 0, 0, 0, 0, 0, 0, 6, `C`, `a`, `f`, 0xe9, `\n`, `\t`]
	server.tick(frame, false, 291)
	assert no_bytes_available(peer.fd)
	assert server.output[..14] == []u8{len: 14}
	assert server.take_clipboard_send_completed()
	assert !server.take_clipboard_send_completed()
}

fn test_clipboard_enforces_bounds_and_expires_or_revokes_transfers() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := [u32(0)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	finish_handshake(mut server, peer.fd, frame, 200, .view_only)!

	assert server.arm_clipboard(300)
	send_bytes(peer.fd, [u8(6), 0, 0, 0, 0, 0, 0, 3, `a`, 0, `b`])
	server.tick(frame, false, 301)
	assert server.clipboard_phase() == .idle
	assert server.clipboard.input[0] == 0
	assert server.take_clipboard(301) == none
	assert server.take_transfer_expirations() == TransferExpirations{}

	assert server.arm_clipboard(310)
	mut wire := []u8{len: cut_text_header + max_clipboard, init: 0xe9}
	wire[0] = 6
	for index in 1 .. cut_text_header { wire[index] = 0 }
	wire[6] = u8(max_clipboard >> 8)
	send_bytes(peer.fd, wire)
	for _ in 0 .. 4 { server.tick(frame, false, 320) }
	assert server.clipboard_phase() == .received
	text := server.take_clipboard(320)?
	assert text == 'é'.repeat(max_clipboard)
	assert server.send_clipboard(text, 320)
	server.tick(frame, false, 320)
	wire[0] = 3
	assert read_bytes(peer.fd, wire.len)! == wire
	assert server.take_clipboard_send_completed()
	unsafe { text.free() }
	assert !server.send_clipboard('a'.repeat(max_clipboard + 1), 320)
	assert no_bytes_available(peer.fd)

	assert server.arm_clipboard(400)
	send_bytes(peer.fd, [u8(6), 0, 0, 0, 0, 0, 0, 1, `a`])
	server.tick(frame, false, 401)
	assert server.clipboard_phase() == .received
	assert server.take_clipboard(400 + clipboard_consent_ms) == none
	assert server.clipboard_phase() == .idle
	assert server.take_transfer_expirations() == TransferExpirations{clipboard_receive: true}
	assert server.take_transfer_expirations() == TransferExpirations{}

	assert server.arm_clipboard(40_000)
	send_bytes(peer.fd, [u8(6), 0, 0, 0, 0, 0, 0, 2, `a`])
	server.tick(frame, false, 40_001)
	assert server.input[0] == `a`
	server.tick(frame, false, 40_000 + clipboard_consent_ms)
	assert server.clipboard_phase() == .idle
	assert server.input[0] == 0
	assert server.take_transfer_expirations() == TransferExpirations{clipboard_receive: true}
	assert !server.arm_clipboard(70_000)
	send_bytes(peer.fd, [u8(`b`)])
	server.tick(frame, false, 70_001)
	assert server.take_clipboard(70_001) == none

	assert server.arm_clipboard(80_000)
	send_bytes(peer.fd, [u8(6), 0, 0, 0, 0, 0, 0, 1, `b`])
	server.tick(frame, false, 80_001)
	assert server.send_clipboard('expiry', 80_001)
	server.tick(frame, false, 80_001 + clipboard_consent_ms)
	assert server.clipboard_phase() == .idle
	assert no_bytes_available(peer.fd)
	assert !server.take_clipboard_send_completed()
	assert server.take_transfer_expirations() == TransferExpirations{clipboard_send: true, clipboard_receive: true}
	assert server.take_transfer_expirations() == TransferExpirations{}

	assert server.arm_clipboard(120_000)
	send_bytes(peer.fd, [u8(6), 0, 0, 0, 0, 0, 0, 1, `c`])
	server.tick(frame, false, 120_001)
	assert server.send_clipboard('revocation', 120_001)
	server.revoke_control()
	assert server.clipboard_phase() == .idle
	server.tick(frame, false, 120_002)
	assert no_bytes_available(peer.fd)
	assert server.phase() == .sharing
	assert !server.take_clipboard_send_completed()
	assert server.take_transfer_expirations() == TransferExpirations{}

	assert server.send_clipboard('stop', 120_003)
	server.stop()
	assert server.clipboard_phase() == .idle
	assert !server.take_clipboard_send_completed()
	mut byte := u8(0)
	assert C.recv(peer.fd, &byte, 1, 0) == 0
}

fn test_file_deadlines_distinguish_expiry_from_a_closed_peer() ! {
	mut pair := [2]i32{}
	assert C.socketpair(C.AF_UNIX, C.SOCK_STREAM, 0, &pair[0]) == 0
	assert sessionipc.desktop_set_nonblocking(pair[0], true)
	mut server := Server{peer_fd: pair[0], state: .sharing, protocol: .ready, access: .view_only,
		source_width: 1, source_height: 1, file: FileOffer{source: -1, peer: -1},
		upload: FileUpload{peer: -1}}
	defer { server.stop() }
	mut viewer := windowfb.adopt(pair[1])!
	defer { viewer.close() }
	pixels := [u32(0x123456)]!
	frame := Frame{pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1}
	base := os.join_path(screen_share_test_root(), 'vexp-${os.getpid()}')
	os.mkdir(base, mode: 0o700)!
	previous := os.getenv_opt('VINIX_SESSION_RUNTIME')
	os.setenv('VINIX_SESSION_RUNTIME', base, true)
	defer {
		if root := previous { os.setenv('VINIX_SESSION_RUNTIME', root, true) }
		else { os.unsetenv('VINIX_SESSION_RUNTIME') }
		os.rmdir_all(base) or { panic(err) }
	}
	source := base + '/private-file'
	os.write_file(source, 'selected body')!
	assert server.file_available()
	assert sessionipc.session_private_directory(sessionipc.session_runtime_directory())
	assert server.offer_file(source, 300)
	assert server.arm_upload(300)
	server.tick(frame, false, 299 + file_offer_ms)
	assert server.file_phase() == .offered && server.upload_phase() == .waiting
	assert server.take_transfer_expirations() == TransferExpirations{}
	server.tick(frame, false, 300 + file_offer_ms)
	assert server.file_phase() == .failed && server.upload_phase() == .failed
	assert server.take_transfer_expirations() == TransferExpirations{file_send: true, file_receive: true}
	assert server.take_transfer_expirations() == TransferExpirations{}

	now := i64(301 + file_offer_ms)
	assert server.offer_file(source, now)
	assert server.arm_upload(now)
	endpoint := sessionipc.session_runtime_directory()
	mut download := windowfb.connect(endpoint + '/' + file_socket_name)!
	mut upload := windowfb.connect(endpoint + '/' + upload_socket_name)!
	server.tick(frame, false, now)
	download.close()
	upload.close()
	server.tick(frame, false, now + file_offer_ms)
	assert server.file_phase() == .failed && server.upload_phase() == .failed
	assert server.phase() == .sharing && server.take_transfer_expirations() == TransferExpirations{}

	ready_at := now + file_offer_ms + 2
	assert server.arm_upload(ready_at - 1)
	mut complete := windowfb.connect(endpoint + '/' + upload_socket_name)!
	send_bytes(complete.fd, (upload_request_line + 'Content-Length: 3\r\n\r\nabc').bytes())
	server.tick(frame, false, ready_at - 1)
	server.tick(frame, false, ready_at)
	assert read_bytes(complete.fd, upload_response.len)!.bytestr() == upload_response
	complete.close()
	assert server.upload_phase() == .ready
	destination := base + '/past-deadline'
	assert !server.save_upload(destination, ready_at + file_offer_ms)
	assert !os.exists(destination) && server.upload.body.cap == 0
	assert server.take_transfer_expirations() == TransferExpirations{file_receive: true}

	next := ready_at + file_offer_ms + 1
	assert server.arm_clipboard(next)
	assert server.send_clipboard('pending', next)
	viewer.close()
	server.tick(frame, false, next + clipboard_consent_ms)
	assert server.phase() == .off && server.take_transfer_expirations() == TransferExpirations{}
}

fn test_cancel_clipboard_send_closes_a_partially_written_transport_message() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := [u32(0)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	finish_handshake(mut server, peer.fd, frame, 200, .view_only)!

	assert server.send_clipboard('pending', 300)
	server.queue_clipboard(300)
	assert server.clipboard_send_pending()
	send_bytes(server.input_fd(), server.output[..cut_text_header])
	server.sent = cut_text_header
	server.cancel_clipboard_send()
	assert server.phase() == .off
	assert !server.clipboard_send_pending()
	assert !server.take_clipboard_send_completed()
	assert read_bytes(peer.fd, cut_text_header)! == [u8(3), 0, 0, 0, 0, 0, 0, 7]
	mut byte := u8(0)
	assert C.recv(peer.fd, &byte, 1, 0) == 0
}

fn test_cancel_transfers_keeps_timed_and_paused_sharing() ! {
	mut server := Server{}
	defer { server.stop() }
	assert !server.transfers_pending() && !server.cancel_transfers(100)
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	assert !server.cancel_transfers(100)
	pixels := [u32(0x123456)]!
	frame := Frame{pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1}
	finish_handshake(mut server, peer.fd, frame, 200, .timed_view_only)!
	assert server.set_video_paused(true, 300)
	assert server.arm_clipboard(301)
	assert server.send_clipboard('private text', 301)
	server.file = FileOffer{phase: .complete}
	server.upload = FileUpload{phase: .ready, body: [u8(42)], deadline: 1000}
	assert server.transfers_pending() && server.cancel_transfers(302)
	assert !server.transfers_pending() && !server.cancel_transfers(303)
	assert server.clipboard_phase() == .idle && !server.clipboard_send_pending()
	assert server.upload_phase() == .idle && server.upload.body.cap == 0
	assert server.file_phase() == .complete
	assert server.timed_viewing() && server.remaining_ms(304) == 899_896
	assert server.video_paused() && no_bytes_available(peer.fd)

	// A late clipboard reply cannot rearm the canceled receive.
	send_bytes(peer.fd, [u8(6), 0, 0, 0, 0, 0, 0, 1, `x`])
	server.tick(frame, false, 305)
	assert server.take_clipboard(305) == none
	assert server.set_video_paused(false, 306)
	send_bytes(peer.fd, [u8(3), 0, 0, 0, 0, 0, 0, 1, 0, 1])
	server.tick(frame, true, 307)
	assert read_bytes(peer.fd, 20)![16..] == [u8(0x56), 0x34, 0x12, 0]
	assert server.send_clipboard('new approval', 308)
	peer.close()
	assert !server.cancel_transfers(309) && server.phase() == .off
	assert server.take_stop_reason() == .viewer_disconnected
}

fn test_cancel_transfers_attributes_partial_clipboard_disconnect_to_local_action() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := [u32(0)]!
	frame := Frame{pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1}
	finish_handshake(mut server, peer.fd, frame, 200, .view_only)!
	assert server.send_clipboard('pending', 300)
	server.queue_clipboard(300)
	send_bytes(server.input_fd(), server.output[..cut_text_header])
	server.sent = cut_text_header
	assert server.cancel_transfers(301)
	assert server.phase() == .off && server.take_stop_reason() == .local_request
	assert !server.cancel_transfers(302) && !server.take_clipboard_send_completed()
	assert read_bytes(peer.fd, cut_text_header)! == [u8(3), 0, 0, 0, 0, 0, 0, 7]
	mut byte := u8(0)
	assert C.recv(peer.fd, &byte, 1, 0) == 0
}

fn test_cancel_clipboard_receive_drains_late_bytes_and_preserves_outgoing_text() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := [u32(0x123456)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	finish_handshake(mut server, peer.fd, frame, 200, .view_only)!

	assert server.arm_clipboard(300)
	send_bytes(peer.fd, [u8(6), 0, 0, 0, 0, 0, 0, 2, `a`])
	server.tick(frame, false, 301)
	assert server.clipboard_phase() == .waiting && server.input[0] == `a`
	assert server.send_clipboard('z', 302)
	assert server.cancel_clipboard_receive(302)
	assert !server.cancel_clipboard_receive(302)
	assert server.clipboard_phase() == .idle && server.input[0] == 0
	assert server.clipboard_send_pending()
	assert !server.arm_clipboard(303)
	server.tick(frame, false, 303)
	assert read_bytes(peer.fd, 9)! == [u8(3), 0, 0, 0, 0, 0, 0, 1, `z`]
	assert server.take_clipboard_send_completed()
	send_bytes(peer.fd, [u8(`b`), 3, 0, 0, 0, 0, 0, 0, 1, 0, 1])
	server.tick(frame, false, 304)
	assert read_bytes(peer.fd, 20)![16..] == [u8(0x56), 0x34, 0x12, 0]
	assert server.take_clipboard(304) == none && server.phase() == .sharing

	assert server.arm_clipboard(310)
	send_bytes(peer.fd, [u8(6), 0, 0, 0, 0, 0, 0, 1, `c`])
	server.tick(frame, false, 311)
	assert server.clipboard_phase() == .received
	assert server.cancel_clipboard_receive(312)
	assert server.clipboard.input[0] == 0 && server.take_clipboard(312) == none
	assert server.arm_clipboard(320)
	assert !server.cancel_clipboard_receive(320 + clipboard_consent_ms)
	assert server.clipboard_phase() == .idle && server.phase() == .sharing
}

fn test_cancel_clipboard_receive_closes_a_partially_written_request() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := [u32(0)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	finish_handshake(mut server, peer.fd, frame, 200, .view_only)!
	assert server.arm_clipboard(300)
	server.queue_clipboard_control(.request, clipboard_request | clipboard_utf8, 300)
	send_bytes(server.input_fd(), server.output[..cut_text_header])
	server.sent = cut_text_header
	assert server.cancel_clipboard_receive(301)
	assert server.phase() == .off && !server.cancel_clipboard_receive(301)
	assert read_bytes(peer.fd, cut_text_header)! == [u8(3), 0, 0, 0, 0xff, 0xff, 0xff, 0xfc]
	mut byte := u8(0)
	assert C.recv(peer.fd, &byte, 1, 0) == 0
}

fn test_clipboard_write_completes_once_after_a_partial_write() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := [u32(0)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	finish_handshake(mut server, peer.fd, frame, 200, .view_only)!
	assert server.send_clipboard('pending', 300)
	server.queue_clipboard(300)
	send_bytes(server.peer_fd, server.output[..cut_text_header])
	server.sent = cut_text_header
	// Artificially exhaust the socket's capacity after the first write.
	padding := [4096]u8{}
	mut buffered := 0
	for count := C.write(server.peer_fd, &padding[0], u32(padding.len)); count > 0;
		count = C.write(server.peer_fd, &padding[0], u32(padding.len)) {
		buffered += count
	}
	for C.write(server.peer_fd, &padding[0], 1) > 0 { buffered++ }
	assert C.errno in [C.EAGAIN, C.EWOULDBLOCK]!
	server.tick(frame, false, 301)
	assert server.sent == cut_text_header && !server.take_clipboard_send_completed()
	assert read_bytes(peer.fd, cut_text_header + buffered)![..cut_text_header] == [u8(3), 0, 0, 0, 0, 0, 0, 7]
	// A bad message closes the share in the same tick as the final write.
	send_bytes(peer.fd, [u8(0xff)])
	server.tick(frame, false, 302)
	assert server.phase() == .off
	assert read_bytes(peer.fd, 7)!.bytestr() == 'pending'
	assert server.take_clipboard_send_completed()
	assert !server.take_clipboard_send_completed()
}

fn test_closed_viewer_does_not_complete_clipboard_send() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := [u32(0)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	finish_handshake(mut server, peer.fd, frame, 200, .view_only)!
	assert server.send_clipboard('pending', 300)
	peer.close()
	server.tick(frame, false, 300)
	assert server.phase() == .off
	assert !server.take_clipboard_send_completed()
}

fn viewer_extended(flags u32, body []u8) []u8 {
	mut wire := []u8{len: cut_text_header + 4 + body.len}
	wire[0] = 6
	put_u32(wire.data, 4, u32(-(4 + body.len)))
	put_u32(wire.data, cut_text_header, flags)
	if body.len > 0 { unsafe { vmemcpy(&wire[cut_text_header + 4], body.data, body.len) } }
	return wire
}

fn viewer_utf8_payload(text string, sync_flush bool) ![]u8 {
	mut plain := []u8{len: 5 + text.len}
	put_u32(plain.data, 0, u32(text.len + 1))
	unsafe { vmemcpy(&plain[4], text.str, text.len) }
	if !sync_flush { return zlib.compress(plain) }
	// A zlib header, a nonfinal stored block, then the empty sync block.
	mut encoded := [u8(0x78), 0x01, 0, u8(plain.len), u8(plain.len >> 8),
		u8(~u16(plain.len)), u8(~u16(plain.len) >> 8)]
	encoded << plain
	encoded << [u8(0), 0, 0, 0xff, 0xff]
	return encoded
}

fn read_extended_packet(fd int, flags u32) ![]u8 {
	header := read_bytes(fd, cut_text_header)!
	assert header[0] == 3
	length := -int(i32(get_u32(header.data, 4)))
	assert length >= 4 && length <= extended_wire_limit
	message := read_bytes(fd, length)!
	assert get_u32(message.data, 0) == flags
	return message[4..].clone()
}

fn negotiate_extended(mut server Server, fd int, frame Frame, now i64) ! {
	send_bytes(fd, [u8(2), 0, 0, 2, 0, 0, 0, 0, 0xc0, 0xa1, 0xe5, 0xce])
	server.tick(frame, false, now)
	assert read_extended_packet(fd, clipboard_caps | clipboard_default_flags)! == [u8(0), 0, 0, 0]
}

fn test_extended_clipboard_unicode_round_trip_is_single_use() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := [u32(0)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	finish_handshake(mut server, peer.fd, frame, 200, .view_only)!
	negotiate_extended(mut server, peer.fd, frame, 240)!
	notify := viewer_extended(clipboard_notify | clipboard_utf8, [])
	request := viewer_extended(clipboard_request | clipboard_utf8, [])
	text := '日本語 🇻🇮\nПривет\tمرحبا'
	wire_text := '日本語 🇻🇮\r\nПривет\tمرحبا'
	wire := viewer_extended(clipboard_provide | clipboard_utf8, viewer_utf8_payload(wire_text, true)!)
	send_bytes(peer.fd, notify)
	send_bytes(peer.fd, request)
	send_bytes(peer.fd, wire)
	server.tick(frame, false, 250)
	assert server.clipboard_phase() == .idle
	assert no_bytes_available(peer.fd)
	assert server.arm_clipboard(260)
	server.tick(frame, false, 260)
	assert read_extended_packet(peer.fd, clipboard_request | clipboard_utf8)!.len == 0
	assert !server.take_clipboard_send_completed()
	send_bytes(peer.fd, wire[..cut_text_header + 5])
	server.tick(frame, false, 261)
	assert server.take_clipboard(261) == none
	send_bytes(peer.fd, wire[cut_text_header + 5..])
	send_bytes(peer.fd, wire)
	server.tick(frame, false, 262)
	assert server.take_clipboard(262)? == text
	assert server.take_clipboard(263) == none
	assert no_bytes_available(peer.fd)

	// Extension without client Caps uses the protocol's default size.
	assert server.send_clipboard(text, 270)
	server.tick(frame, false, 270)
	plaintext := zlib.decompress(read_extended_packet(peer.fd, clipboard_provide | clipboard_utf8)!)!
	assert get_u32(plaintext.data, 0) == u32(wire_text.len + 1)
	assert plaintext[4..plaintext.len - 1].bytestr() == wire_text
	assert plaintext.last() == 0
	assert server.take_clipboard_send_completed()
	assert !server.take_clipboard_send_completed()

	// A viewer that advertises zero asks for an announcement first.
	send_bytes(peer.fd, viewer_extended(clipboard_caps | clipboard_default_flags, [u8(0), 0, 0, 0]))
	server.tick(frame, false, 280)
	assert server.send_clipboard(text, 281)
	server.tick(frame, false, 281)
	assert read_extended_packet(peer.fd, clipboard_notify | clipboard_utf8)!.len == 0
	assert !server.take_clipboard_send_completed()
	server.tick(frame, false, 282)
	assert no_bytes_available(peer.fd)
	send_bytes(peer.fd, request)
	send_bytes(peer.fd, request)
	server.tick(frame, false, 283)
	assert zlib.decompress(read_extended_packet(peer.fd, clipboard_provide | clipboard_utf8)!)! == plaintext
	assert server.take_clipboard_send_completed()
	server.tick(frame, false, 284)
	assert !server.take_clipboard_send_completed()
	assert no_bytes_available(peer.fd)
}

fn test_extended_clipboard_rejects_invalid_text_and_revokes_pending_packets() ! {
	mut server := Server{}
	defer { server.stop() }
	mut peer := connect_test_peer(mut server, 100)!
	defer { peer.close() }
	pixels := [u32(0)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	finish_handshake(mut server, peer.fd, frame, 200, .view_only)!
	negotiate_extended(mut server, peer.fd, frame, 240)!

	for invalid in ['bad\x00text', 'bad\x1btext', 'bad\xc2\x85text', 'bad\xc0\xa0text',
		'€'.repeat(max_clipboard / 3 + 1), '界'.repeat(25_000)] {
		assert !server.send_clipboard(invalid, 250)
		assert server.arm_clipboard(250)
		wire := viewer_extended(clipboard_provide | clipboard_utf8, viewer_utf8_payload(invalid, false)!)
		send_bytes(peer.fd, wire)
		server.tick(frame, false, 251)
		assert server.clipboard_phase() == .idle
		assert server.clipboard.input[0] == 0
		assert server.take_clipboard(252) == none
	}
	line_breaks := '\n'.repeat(max_clipboard)
	assert server.send_clipboard(line_breaks, 260)
	server.tick(frame, false, 260)
	plaintext := zlib.decompress(read_extended_packet(peer.fd, clipboard_provide | clipboard_utf8)!)!
	assert plaintext[4..plaintext.len - 1].bytestr() == '\r\n'.repeat(max_clipboard)

	assert server.arm_clipboard(270)
	wire := viewer_extended(clipboard_provide | clipboard_utf8, viewer_utf8_payload('秘密', false)!)
	send_bytes(peer.fd, wire[..cut_text_header + 5])
	server.tick(frame, false, 270)
	server.tick(frame, false, 270 + clipboard_consent_ms)
	assert !server.arm_clipboard(270 + clipboard_consent_ms)
	send_bytes(peer.fd, wire[cut_text_header + 5..])
	server.tick(frame, false, 271 + clipboard_consent_ms)
	assert server.take_clipboard(271 + clipboard_consent_ms) == none

	send_bytes(peer.fd, viewer_extended(clipboard_caps | clipboard_default_flags, [u8(0), 0, 0, 0]))
	server.tick(frame, false, 40_000)
	assert server.send_clipboard('秘密', 40_001)
	server.tick(frame, false, 40_001)
	assert read_extended_packet(peer.fd, clipboard_notify | clipboard_utf8)!.len == 0
	server.revoke_control()
	send_bytes(peer.fd, viewer_extended(clipboard_request | clipboard_utf8, []))
	server.tick(frame, false, 40_002)
	assert no_bytes_available(peer.fd)

	// Signed INT32_MIN must be rejected without attempting to buffer it.
	send_bytes(peer.fd, [u8(6), 0, 0, 0, 0x80, 0, 0, 0])
	server.tick(frame, false, 40_003)
	assert server.phase() == .off
}

fn test_local_file_offer_is_bounded_and_one_shot() ! {
	mut server := Server{}
	defer { server.stop() }
	mut rfb := connect_test_peer(mut server, 100)!
	defer { rfb.close() }
	pixels := [u32(0), 0, 0, 0]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 2, height: 2, stride: 2 }
	base := os.join_path(screen_share_test_root(), 'vinix-file-${os.getpid()}')
	old_base := os.getenv_opt('VINIX_SESSION_RUNTIME')
	os.mkdir(base)!
	os.setenv('VINIX_SESSION_RUNTIME', base, true)
	defer {
		if previous := old_base { os.setenv('VINIX_SESSION_RUNTIME', previous, true) }
		else { os.unsetenv('VINIX_SESSION_RUNTIME') }
		os.rmdir_all(base) or { panic(err) }
	}
	source := base + '/selected-test-file'
	payload := '0123456789abcdef'.repeat(file_chunk_size / 8) + '\x00end'
	os.write_file(source, payload)!
	assert !server.offer_file(source, 101)
	finish_handshake(mut server, rfb.fd, frame, 200, .view_only)!
	assert !server.offer_file(base, 201)
	os.symlink(source, base + '/alias')!
	assert !server.offer_file(base + '/alias', 201)
	os.write_file(base + '/oversized', '')!
	os.truncate(base + '/oversized', u64(file_size_limit + 1))!
	assert !server.offer_file(base + '/oversized', 201)

	assert server.offer_file(source, 210)
	assert !server.offer_file(source, 211)
	endpoint := sessionipc.session_runtime_directory() + '/' + file_socket_name
	assert os.lstat(endpoint)!.mode & 0o777 == 0o600
	mut bad := windowfb.connect(endpoint)!
	send_bytes(bad.fd, 'GET /etc/passwd HTTP/1.0\r\n\r\n'.bytes())
	server.tick(frame, false, 212)
	assert server.file_phase() == .failed
	mut byte := u8(0)
	assert C.recv(bad.fd, &byte, 1, 0) == 0
	bad.close()
	assert server.phase() == .sharing

	assert server.offer_file(source, 220)
	os.mv(source, base + '/previous')!
	os.write_file(source, 'replacement')!
	output := base + '/received'
	curl := os.find_abs_path_of_executable('curl')!
	mut receiver := os.new_process(curl)
	defer { receiver.close() }
	receiver.set_args(['-q', '--fail', '--silent', '--show-error', '--http1.0', '--max-time', '5',
		'--noproxy', '*', '--unix-socket', endpoint, '--output', output, 'http://localhost/file'])
	receiver.run()
	for tick in 0 .. 3500 {
		server.tick(frame, false, 220 + tick)
		if !receiver.is_alive() { break }
		time.sleep(time.millisecond)
	}
	receiver.wait()
	assert receiver.code == 0
	assert os.read_file(output)! == payload
	assert server.file_phase() == .complete
	assert server.file_poll_fd() < 0
	assert !os.exists(endpoint)

	assert server.offer_file(source, 4000)
	server.tick(frame, false, 4000 + file_offer_ms)
	assert server.file_phase() == .failed
	assert !os.exists(endpoint)
	assert server.offer_file(base + '/previous', 65_000)
	mut sending := windowfb.connect(endpoint)!
	defer { sending.close() }
	send_bytes(sending.fd, 'GET /file HTTP/1.0\r\n\r\n'.bytes())
	server.tick(frame, false, 65_001)
	assert server.file_phase() == .sending
	header := 'HTTP/1.0 200 OK\r\nConnection: close\r\nContent-Type: application/octet-stream\r\nCache-Control: no-store\r\nContent-Length: ${payload.len}\r\n\r\n'
	assert read_bytes(sending.fd, header.len)!.bytestr() == header
	server.cancel_file()
	assert server.file_phase() == .idle
	assert !os.exists(endpoint)
	assert C.recv(sending.fd, &byte, 1, 0) == 0

	assert server.offer_file(source, 66_000)
	mut pending := windowfb.connect(endpoint)!
	defer { pending.close() }
	send_bytes(pending.fd, 'GET /file HTTP/1.0\r\n'.bytes())
	server.tick(frame, false, 66_001)
	assert no_bytes_available(pending.fd)
	send_bytes(pending.fd, '\r\n'.bytes())
	rfb.close()
	server.tick(frame, false, 66_002)
	assert server.phase() == .off
	count := C.recv(pending.fd, &byte, 1, 0)
	assert count == 0 || (count < 0 && C.errno == C.ECONNRESET)
}

fn test_incoming_file_curl_requires_explicit_no_replace_save() ! {
	mut server := Server{}
	defer { server.stop() }
	mut rfb := connect_test_peer(mut server, 100)!
	defer { rfb.close() }
	pixels := [u32(0), 0, 0, 0]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 2, height: 2, stride: 2 }
	finish_handshake(mut server, rfb.fd, frame, 200, .view_only)!
	base := os.join_path(os.real_path(screen_share_test_root()), 'vinix-upload-${os.getpid()}')
	previous := os.getenv_opt('VINIX_SESSION_RUNTIME')
	os.mkdir(base, mode: 0o700)!
	os.setenv('VINIX_SESSION_RUNTIME', base, true)
	defer {
		server.stop()
		if value := previous { os.setenv('VINIX_SESSION_RUNTIME', value, true) }
		else { os.unsetenv('VINIX_SESSION_RUNTIME') }
		os.rmdir_all(base) or { panic(err) }
	}
	endpoint := sessionipc.session_runtime_directory() + '/' + upload_socket_name
	assert !os.exists(endpoint)
	assert server.arm_upload(210)
	assert !server.arm_upload(211)
	assert os.lstat(endpoint)!.mode & 0o777 == 0o600
	payload := '0123456789abcdef'.repeat(file_chunk_size / 8) + '\x00end'
	source := base + '/from-viewer'
	os.write_file(source, payload)!
	mut sender := os.new_process(os.find_abs_path_of_executable('curl')!)
	defer { sender.close() }
	sender.set_args(['-q', '--fail', '--silent', '--show-error', '--http1.0', '--max-time', '5',
		'--noproxy', '*', '--unix-socket', endpoint, '--header', 'Content-Type: application/octet-stream',
		'--header', 'Expect:', '--data-binary', '@' + source, 'http://localhost/file'])
	output := base + '/saved-by-owner'
	assert !server.save_upload(output, 211)
	sender.run()
	for tick in 0 .. 3500 {
		server.tick(frame, false, 212 + tick)
		if !sender.is_alive() { break }
		time.sleep(time.millisecond)
	}
	sender.wait()
	assert sender.code == 0
	assert server.upload_phase() == .ready
	assert server.upload_poll_fd() < 0
	assert !os.exists(endpoint)
	assert !os.exists(output)
	assert !server.save_upload(source, 3800)
	assert os.read_file(source)! == payload
	os.symlink(source, base + '/link')!
	assert !server.save_upload(base + '/link', 3801)
	os.mkdir(base + '/public')!
	os.chmod(base + '/public', 0o777)!
	assert !server.save_upload(base + '/public/target', 3802)
	assert !os.exists(base + '/public/target')
	assert !server.save_upload(base + '/public/../escape', 3803)
	assert server.save_upload(output, 3804)
	assert os.read_file(output)! == payload
	assert os.lstat(output)!.mode & 0o777 == 0o600
	assert server.upload_phase() == .saved
	assert server.upload.body.cap == 0
	assert !server.save_upload(base + '/second', 3805)
	assert !os.exists(base + '/second')

	assert server.arm_upload(3806)
	mut pending := windowfb.connect(endpoint)!
	send_bytes(pending.fd, (upload_request_line + 'Content-Length: 1\r\n\r\nx').bytes())
	server.tick(frame, false, 3807)
	server.tick(frame, false, 3808)
	assert read_bytes(pending.fd, upload_response.len)!.bytestr() == upload_response
	pending.close()
	assert server.upload_phase() == .ready
	send_bytes(rfb.fd, [u8(3), 0, 0, 0, 0, 0, 0, 2, 0, 2])
	rfb.close()
	assert !server.save_upload(base + '/disconnected', 3809)
	assert !os.exists(base + '/disconnected')
	assert server.upload_phase() == .failed
	assert server.upload.body.cap == 0
}

fn test_incoming_file_rejects_ambiguous_requests_and_revokes_pending_bytes() ! {
	mut server := Server{}
	defer { server.stop() }
	mut rfb := connect_test_peer(mut server, 100)!
	defer { rfb.close() }
	pixels := [u32(0)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	base := os.join_path(os.real_path(screen_share_test_root()), 'vinix-upload-gate-${os.getpid()}')
	previous := os.getenv_opt('VINIX_SESSION_RUNTIME')
	os.mkdir(base, mode: 0o700)!
	os.setenv('VINIX_SESSION_RUNTIME', base, true)
	defer {
		server.stop()
		if value := previous { os.setenv('VINIX_SESSION_RUNTIME', value, true) }
		else { os.unsetenv('VINIX_SESSION_RUNTIME') }
		os.rmdir_all(base) or { panic(err) }
	}
	assert !server.arm_upload(100)
	finish_handshake(mut server, rfb.fd, frame, 200, .view_only)!
	endpoint := sessionipc.session_runtime_directory() + '/' + upload_socket_name
	for headers in ['Content-Length: 9999999999\r\n', 'Content-Length: -1\r\n',
		'Content-Length: 0\r\nContent-length: 0\r\n', 'Transfer-Encoding: chunked\r\n',
		'Content-Length: 0\r\nContent-Encoding: gzip\r\n', 'Content-Length: 0\r\nExpect: 100-continue\r\n',
		'Content-Length: 0\r\n\r\na', 'Accept: ' + 'x'.repeat(2048)] {
		assert server.arm_upload(210)
		mut peer := windowfb.connect(endpoint)!
		send_bytes(peer.fd, (upload_request_line + headers + '\r\n').bytes())
		server.tick(frame, false, 211)
		assert server.upload_phase() == .failed
		assert server.upload.body.cap == 0
		assert !os.exists(endpoint)
		peer.close()
		assert server.phase() == .sharing
	}
	assert server.arm_upload(220)
	mut partial := windowfb.connect(endpoint)!
	send_bytes(partial.fd, 'POST /fi'.bytes())
	server.tick(frame, false, 221)
	assert server.upload_phase() == .waiting
	send_bytes(partial.fd, 'le HTTP/1.0\r\nContent-Length: 5\r\n\r\nab'.bytes())
	server.tick(frame, false, 222)
	assert server.upload_phase() == .receiving
	assert server.upload.received == 2
	server.tick(frame, false, 220 + file_offer_ms)
	assert server.upload_phase() == .failed
	assert server.upload.body.cap == 0
	partial.close()
	assert server.arm_upload(62_000)
	mut complete := windowfb.connect(endpoint)!
	send_bytes(complete.fd, (upload_request_line + 'Content-Length: 0\r\n\r\n').bytes())
	server.tick(frame, false, 62_001)
	server.tick(frame, false, 62_002)
	assert read_bytes(complete.fd, upload_response.len)!.bytestr() == upload_response
	complete.close()
	assert server.upload_phase() == .ready
	server.revoke_control()
	assert server.upload_phase() == .idle
	assert !server.save_upload(base + '/revoked', 62_003)
	assert server.arm_upload(62_004)
	mut abandoned := windowfb.connect(endpoint)!
	send_bytes(abandoned.fd, (upload_request_line + 'Content-Length: 4\r\n\r\nhad').bytes())
	server.tick(frame, false, 62_005)
	assert server.upload.received == 3
	rfb.close()
	server.tick(frame, false, 62_006)
	assert server.phase() == .off
	assert server.upload_phase() == .idle
	assert server.upload.body.cap == 0
	mut byte := u8(0)
	assert C.recv(abandoned.fd, &byte, 1, 0) == 0
	abandoned.close()
}

fn test_audio_clip_consent_bounds_and_revoke() ! {
	mut server := Server{}
	mut rfb := connect_test_peer(mut server, 100)!
	pixels := [u32(0)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	base := os.join_path(os.real_path(screen_share_test_root()), 'vinix-audio-gate-${os.getpid()}')
	previous := os.getenv_opt('VINIX_SESSION_RUNTIME')
	os.mkdir(base, mode: 0o700)!
	os.setenv('VINIX_SESSION_RUNTIME', base, true)
	defer {
		server.stop()
		rfb.close()
		if value := previous { os.setenv('VINIX_SESSION_RUNTIME', value, true) }
		else { os.unsetenv('VINIX_SESSION_RUNTIME') }
		os.rmdir_all(base) or { panic(err) }
	}
	assert !server.arm_audio(110)
	finish_handshake(mut server, rfb.fd, frame, 200, .control)!
	endpoint := sessionipc.session_runtime_directory() + '/' + audio_socket_name
	assert !server.arm_audio(201)
	assert !os.exists(endpoint)
	server.revoke_control()
	assert sessionipc.session_private_directory(sessionipc.session_runtime_directory())
	mut occupied := windowfb.listen(endpoint)!
	assert !server.arm_audio(202)
	assert server.audio_phase() == .failed && !server.take_audio_playback_failed()
	occupied.close()
	for request in ['POST /file HTTP/1.0\r\nContent-Length: 4\r\n\r\n1234',
		'POST /audio HTTP/1.0\r\nContent-Length: 0\r\n\r\n',
		'POST /audio HTTP/1.0\r\nContent-Length: 3\r\n\r\n123',
		'POST /audio HTTP/1.0\r\nContent-Length: 4\r\n\r\n12345',
		'POST /audio HTTP/1.0\r\nContent-Length: ${audiopcm.clip_limit + 4}\r\n\r\n',
		'POST /audio HTTP/1.0\r\nContent-Length: 4\r\nContent-Encoding: gzip\r\n\r\n1234']! {
		assert server.arm_audio(210)
		assert !server.arm_audio(211)
		assert os.lstat(endpoint)!.mode & 0o777 == 0o600
		mut peer := windowfb.connect(endpoint)!
		send_bytes(peer.fd, request.bytes())
		server.tick(frame, false, 212)
		assert server.audio_phase() == .failed
		assert !server.take_audio_playback_failed()
		assert server.audio.worker == 0
		assert server.audio.transfer.body.cap == 0
		assert !os.exists(endpoint)
		peer.close()
	}
	assert server.arm_audio(220)
	mut pending := windowfb.connect(endpoint)!
	send_bytes(pending.fd, 'POST /au'.bytes())
	server.tick(frame, false, 221)
	assert !os.exists(endpoint)
	send_bytes(pending.fd, 'dio HTTP/1.0\r\nContent-Length: 8\r\n\r\n1234'.bytes())
	server.tick(frame, false, 222)
	assert server.audio.transfer.received == 4
	assert server.audio.worker == 0
	server.revoke_control()
	assert server.audio_phase() == .idle
	assert server.audio.transfer.body.cap == 0
	assert server.audio_poll_fd() == -1
	pending.close()
	assert server.take_transfer_expirations() == TransferExpirations{}

	assert server.arm_audio(230)
	server.tick(frame, false, 229 + audio_receive_ms)
	assert server.audio_phase() == .waiting && os.exists(endpoint)
	assert server.take_transfer_expirations() == TransferExpirations{}
	server.tick(frame, false, 230 + audio_receive_ms)
	assert server.audio_phase() == .failed
	assert !os.exists(endpoint)
	assert server.take_transfer_expirations() == TransferExpirations{audio_receive: true}
	assert server.take_transfer_expirations() == TransferExpirations{}
	assert !server.take_audio_playback_failed()

	assert server.arm_audio(31_000)
	mut incomplete := windowfb.connect(endpoint)!
	defer { incomplete.close() }
	send_bytes(incomplete.fd, 'POST /audio HTTP/1.0\r\nContent-Length: 8\r\n\r\n1234'.bytes())
	server.tick(frame, false, 31_001)
	assert server.audio.transfer.received == 4
	server.tick(frame, false, 31_000 + audio_receive_ms)
	assert server.audio_phase() == .failed && server.audio.transfer.body.cap == 0
	assert server.audio_poll_fd() == -1
	mut byte := u8(0)
	assert C.recv(incomplete.fd, &byte, 1, 0) == 0
	assert server.take_transfer_expirations() == TransferExpirations{audio_receive: true}
	server.tick(frame, false, 31_001 + audio_receive_ms)
	assert server.take_transfer_expirations() == TransferExpirations{}
	assert server.phase() == .sharing

	assert server.arm_audio(62_000)
	mut abandoned := windowfb.connect(endpoint)!
	send_bytes(abandoned.fd, 'POST /audio HTTP/1.0\r\nContent-Length: 4\r\n\r\n'.bytes())
	server.tick(frame, false, 62_001)
	abandoned.close()
	server.tick(frame, false, 62_000 + audio_receive_ms)
	assert server.audio_phase() == .failed
	assert server.audio.transfer.body.cap == 0
	assert server.take_transfer_expirations() == TransferExpirations{}
	assert !server.take_audio_playback_failed()
	assert server.arm_audio(93_000)
	rfb.close()
	server.tick(frame, false, 93_000 + audio_receive_ms)
	assert server.phase() == .off
	assert server.audio_phase() == .idle
	assert !os.exists(endpoint)
	assert server.take_transfer_expirations() == TransferExpirations{}
	assert !server.take_audio_playback_failed()
}

fn test_audio_playback_result_does_not_wait_for_the_upload_reply() ! {
	mut server := Server{}
	mut rfb := connect_test_peer(mut server, 100)!
	defer {
		server.stop()
		rfb.close()
	}
	pixels := [u32(0)]!
	frame := Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	finish_handshake(mut server, rfb.fd, frame, 200, .view_only)!
	for status in [1, 0] {
		mut pair := [2]i32{}
		assert C.socketpair(C.AF_UNIX, C.SOCK_STREAM, 0, &pair[0]) == 0
		assert sessionipc.desktop_set_nonblocking(pair[0], true)
		// Leave the uploader connected while exhausting its response queue.
		padding := [4096]u8{}
		for C.write(pair[0], &padding[0], u32(padding.len)) > 0 {}
		for C.write(pair[0], &padding[0], 1) > 0 {}
		assert C.errno in [C.EAGAIN, C.EWOULDBLOCK]!
		worker := C.fork()
		assert worker >= 0
		if worker == 0 { C._exit(status) }
		server.audio = AudioPlayback{
			phase: .playing
			worker: worker
			transfer: FileUpload{ peer: pair[0], phase: .acknowledging, deadline: 1000 }
		}
		deadline := sessionipc.monotonic_millis() + 1000
		for server.audio.worker > 0 && sessionipc.monotonic_millis() < deadline {
			server.tick(frame, false, 210)
			time.sleep(time.millisecond)
		}
		assert server.audio.worker == 0
		if status == 0 {
			assert server.audio.phase == .playing && server.audio.transfer.acknowledged == 0
			assert server.take_audio_playback_completed()
		} else {
			assert server.audio.phase == .failed
			assert server.take_audio_playback_failed()
		}
		assert !server.take_audio_playback_completed()
		assert !server.take_audio_playback_failed()
		server.tick(frame, false, 1000)
		assert server.audio.phase == .failed
		assert server.take_transfer_expirations() == TransferExpirations{}
		sessionipc.desktop_close(pair[1])
		server.tick(frame, false, 1001)
		assert server.audio.phase == .failed && !server.take_audio_playback_completed()
		assert !server.take_audio_playback_failed()
	}
}
