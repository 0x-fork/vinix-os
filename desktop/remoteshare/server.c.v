// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module remoteshare

import desktop.sessionipc
import desktop.windowfb
import math { max, min }

#include <errno.h>
#include <sys/socket.h>

const invitation_ms = 120_000
const consent_ms = 30_000
const handshake_ms = 10_000
const control_grant_ms = 5 * 60_000
const timed_view_ms = 15 * 60_000
pub const short_view_seconds = 5 * 60
const write_timeout_ms = 10_000
const write_budget = 128 * 1024
const input_capacity = 8

pub enum Phase {
	off
	waiting
	consent
	sharing
}

pub enum Access {
	view_only
	control
	timed_view_only
}

pub enum StopReason {
	unspecified
	local_request
	viewer_disconnected
	session_switch
	display_privacy
	framebuffer_resized
	handshake_timed_out
	write_stalled
	protocol_rejected
	session_end
	display_handoff
	view_expired
}

pub enum InputKind {
	key
	pointer
}

// Pointer coordinates refer to the original framebuffer, before downsampling.
pub struct InputEvent {
pub:
	kind InputKind
	key u32
	down bool
	x int
	y int
	buttons u8
}

enum Protocol {
	version
	security
	init
	ready
}

enum HandshakeWrite {
	idle
	pending
	completed
}

enum PeerInput {
	quiet
	data
	closed
	failed
}

pub struct TransferExpirations {
pub mut:
	clipboard_send    bool
	clipboard_receive bool
	file_send         bool
	file_receive      bool
	audio_receive     bool
}

pub struct Server {
mut:
	listener      windowfb.Listener
	peer_fd       int = -1
	state         Phase
	access        Access
	control_granted bool
	control_deadline i64
	control_expired bool
	view_deadline i64
	deadline      i64
	protocol      Protocol
	handshake_write HandshakeWrite
	stop_reason   StopReason
	expirations   TransferExpirations
	width         int
	height        int
	source_width  int
	source_height int
	format        PixelFormat
	input         [extended_wire_limit]u8
	used          int
	cut_remaining int
	cut_extended  bool
	clipboard     ClipboardTransfer
	file          FileOffer
	upload        FileUpload
	audio         AudioPlayback
	output        []u8
	length        int
	sent          int
	queued_frame  bool
	video_pause   bool
	last_write    i64
	requested     bool
	force_frame   bool
	region        Rect
	changed       bool
	next_frame    i64
	inputs        [input_capacity]InputEvent
	input_head    int
	input_count   int
}

pub fn (s &Server) phase() Phase { return s.state }

pub fn (s &Server) controlling() bool { return s.state == .sharing && s.access == .control }

pub fn (s &Server) timed_viewing() bool { return s.state == .sharing && s.view_deadline != 0 }

pub fn (s &Server) can_limit_view() bool {
	return s.state == .sharing && s.access == .view_only && s.view_deadline == 0
}

// A read-only countdown for the current invitation, consent or grant deadline.
pub fn (s &Server) remaining_ms(now i64) i64 {
	deadline := if s.state in [.waiting, .consent]! { s.deadline }
	else if s.controlling() { s.control_deadline }
	else if s.timed_viewing() { s.view_deadline } else { return 0 }
	return if now < deadline { deadline - now } else { 0 }
}

pub fn (s &Server) control_revoked() bool {
	return s.state == .sharing && s.control_granted && s.access == .view_only
}

pub fn (s &Server) input_pending() bool { return s.input_count != 0 }

// Consume a complete ServerInit write. ClientInit alone is insufficient.
pub fn (mut s Server) take_handshake_completed() bool {
	if s.handshake_write != .completed { return false }
	s.handshake_write = .idle
	return true
}

// Consume an observed cause after the approved connection has closed.
pub fn (mut s Server) take_stop_reason() StopReason {
	if s.state != .off { return .unspecified }
	reason := s.stop_reason
	s.stop_reason = .unspecified
	return reason
}

pub fn (mut s Server) take_transfer_expirations() TransferExpirations {
	expirations := s.expirations
	s.expirations = TransferExpirations{}
	return expirations
}

pub fn (mut s Server) take_control_expired() bool {
	expired := s.control_expired
	s.control_expired = false
	return expired
}

pub fn (mut s Server) revoke_control() {
	s.revoke_clipboard()
	s.cancel_file()
	s.cancel_upload()
	s.cancel_audio()
	s.access = .view_only
	s.control_deadline = 0
	s.inputs = [input_capacity]InputEvent{}
	s.input_head = 0
	s.input_count = 0
}

struct PendingTransfers {
	clipboard bool
	file      bool
	upload    bool
	audio     bool
}

fn (pending PendingTransfers) any() bool {
	return pending.clipboard || pending.file || pending.upload || pending.audio
}

fn (s &Server) pending_transfers() PendingTransfers {
	return PendingTransfers{
		clipboard: s.clipboard_send_pending() || s.clipboard.phase != .idle
		file:      s.file.phase in [.offered, .sending]!
		upload:    s.upload.phase in [.waiting, .receiving, .acknowledging, .ready]!
		audio:     s.audio.phase in [.waiting, .playing]!
	}
}

pub fn (s &Server) transfers_pending() bool {
	return s.file_available() && s.pending_transfers().any()
}

pub fn (mut s Server) cancel_transfers(now i64) bool {
	if s.expire_view(now) || !s.file_available() { return false }
	pending := s.pending_transfers()
	if !pending.any() { return false }
	match s.peek_peer_input() {
		.closed {
			s.stop_for(.viewer_disconnected)
			return false
		}
		.failed { return false }
		.quiet, .data {}
	}
	if pending.file { s.cancel_file() }
	if pending.upload { s.cancel_upload() }
	if pending.audio { s.cancel_audio() }
	if pending.clipboard {
		// A partial clipboard packet forces a disconnect to preserve RFB framing.
		s.revoke_clipboard()
		if s.state == .off { s.stop_reason = .local_request }
	}
	return true
}

pub fn (mut s Server) take_input() ?InputEvent {
	if !s.controlling() || s.input_count == 0 { return none }
	position := s.input_head
	event := s.inputs[position]
	s.inputs[position] = InputEvent{}
	s.input_head = (position + 1) % input_capacity
	s.input_count--
	return event
}

fn (mut s Server) enqueue_input(event InputEvent) {
	position := (s.input_head + s.input_count) % input_capacity
	s.inputs[position] = event
	s.input_count++
}

pub fn (s &Server) input_fd() int {
	return if s.state == .waiting { s.listener.fd } else { s.peer_fd }
}

pub fn (s &Server) input_events() i16 {
	if s.state in [.waiting, .consent]! { return C.POLLIN }
	if s.state != .sharing { return 0 }
	return if s.sent < s.length || s.clipboard.ready_to_write() { C.POLLOUT } else { C.POLLIN }
}

pub fn (s &Server) pending_frame() bool {
	return !s.video_pause && s.requested && (s.force_frame || s.changed)
}

pub fn (s &Server) video_paused() bool { return s.video_pause }

// Local view-only approval stays in force while video is paused. A frame
// that has started writing cannot be removed from an open RFB stream.
pub fn (mut s Server) set_video_paused(paused bool, now i64) bool {
	if s.expire_view(now) || s.state != .sharing || s.controlling() || s.video_pause == paused {
		return false
	}
	if paused && s.queued_frame {
		if s.sent > 0 {
			s.stop_for(.local_request)
			return false
		}
		s.length = 0
		s.queued_frame = false
		s.requested = true
	}
	s.video_pause = paused
	if !paused { s.changed = true }
	return true
}

pub fn (mut s Server) invite(now i64) ! {
	if s.state != .off { return error('screen sharing is already open') }
	directory := sessionipc.session_runtime_directory()
	defer { unsafe { directory.free() } }
	if !sessionipc.session_private_directory(directory) {
		return error('unsafe screen sharing directory')
	}
	path := directory + '/screen-share'
	defer { unsafe { path.free() } }
	s.listener = windowfb.listen(path)!
	s.deadline = now + invitation_ms
	s.state = .waiting
	s.stop_reason = .unspecified
}

pub fn (mut s Server) stop() {
	s.stop_for(.unspecified)
}

pub fn (mut s Server) stop_for(reason StopReason) {
	if s.state == .sharing && reason != .unspecified { s.stop_reason = reason }
	s.listener.close()
	if s.peer_fd >= 0 { sessionipc.desktop_close(s.peer_fd) }
	s.cancel_file()
	s.cancel_upload()
	s.cancel_audio()
	s.reap_canceled_audio()
	s.clear_clipboard_packet()
	if s.output.cap > 0 { unsafe { s.output.free() } }
	// A read can detect a disconnected viewer after the final write in this tick.
	s = Server{
		handshake_write: if s.handshake_write == .completed { HandshakeWrite.completed } else { .idle }
		stop_reason: s.stop_reason
		expirations: s.expirations
		clipboard: ClipboardTransfer{ send_completed: s.clipboard.send_completed }
		audio: AudioPlayback{ worker: s.audio.worker }
	}
}

fn accept_owner(listener int) int {
	fd := C.accept(listener, unsafe { nil }, unsafe { nil })
	if fd < 0 { return -1 }
	if !sessionipc.desktop_set_cloexec(fd, true) || !sessionipc.desktop_set_nonblocking(fd, true) {
		sessionipc.desktop_close(fd)
		return -1
	}
	// session_peer requires the kernel-reported UID to match our real UID.
	peer := sessionipc.session_peer(fd) or {
		sessionipc.desktop_close(fd)
		return -1
	}
	if peer.pid <= 0 {
		sessionipc.desktop_close(fd)
		return -1
	}
	$if macos {
		option := 1
		if C.setsockopt(fd, C.SOL_SOCKET, C.SO_NOSIGPIPE, unsafe { &option }, u32(sizeof(int))) != 0 {
			sessionipc.desktop_close(fd)
			return -1
		}
	}
	return fd
}

fn (mut s Server) accept(now i64) {
	fd := accept_owner(s.listener.fd)
	if fd < 0 { return }
	s.listener.close()
	s.peer_fd = fd
	s.state = .consent
	s.deadline = now + consent_ms
}

pub fn (mut s Server) approve(frame Frame, now i64) bool {
	return s.approve_with_access(frame, now, .view_only)
}

// Check whether the peer is still waiting or already left without consuming
// any bytes. The accepted descriptor is nonblocking.
fn (s &Server) peek_peer_input() PeerInput {
	mut byte := u8(0)
	for {
		n := C.recv(s.peer_fd, &byte, 1, C.MSG_PEEK)
		if n > 0 { return .data }
		if n == 0 { return .closed }
		code := C.errno
		if code == C.EINTR { continue }
		if peer_closed(code) { return .closed }
		if code in [C.EAGAIN, C.EWOULDBLOCK]! { return .quiet }
		return .failed
	}
	return .failed
}

pub fn (mut s Server) approve_with_access(frame Frame, now i64, access Access) bool {
	if s.state != .consent { return false }
	if now >= s.deadline || !frame.valid() || s.peek_peer_input() != .quiet {
		s.stop()
		return false
	}
	s.width, s.height = output_size(frame)
	s.source_width = frame.width
	s.source_height = frame.height
	s.format = default_format()
	s.output = []u8{len: max(cut_text_header + extended_wire_limit, 16 + s.width * s.height * 4)}
	s.access = if access == .control { Access.control } else { .view_only }
	s.control_granted = access == .control
	if s.control_granted { s.control_deadline = now + control_grant_ms }
	if access == .timed_view_only { s.view_deadline = now + timed_view_ms }
	s.state = .sharing
	s.deadline = now + handshake_ms
	for i, byte in version { s.output[i] = byte }
	s.queue(version.len, now)
	return true
}

fn (mut s Server) queue(length int, now i64) {
	s.length = length
	s.sent = 0
	s.queued_frame = false
	s.last_write = now
}

fn (mut s Server) queue_frame(frame Frame, now i64) {
	length := encode_frame(mut s.output, frame, s.width, s.height, s.region, s.format)
	s.queue(length, now)
	s.queued_frame = true
	s.requested = false
	s.force_frame = false
	s.changed = false
	s.next_frame = now + frame_interval
}

fn peer_closed(socket_error int) bool {
	return socket_error in [C.EPIPE, C.ECONNRESET, C.ENOTCONN]!
}

fn (mut s Server) flush(now i64) bool {
	if s.sent == s.length { return true }
	flags := $if macos { 0 } $else { C.MSG_NOSIGNAL }
	n := unsafe { C.send(s.peer_fd, &s.output[s.sent], u32(min(write_budget, s.length - s.sent)), flags) }
	if n < 0 {
		code := C.errno
		would_block := code in [C.EAGAIN, C.EWOULDBLOCK]!
		if would_block || code == C.EINTR {
			if now - s.last_write < write_timeout_ms { return true }
			if would_block { s.stop_reason = .write_stalled }
		} else if peer_closed(code) {
			s.stop_reason = .viewer_disconnected
		}
		return false
	}
	if n == 0 { return false }
	s.sent += n
	s.last_write = now
	if s.sent == s.length {
		s.queued_frame = false
		if s.handshake_write == .pending { s.handshake_write = .completed }
		if s.clipboard.packet == .text { s.clipboard.send_completed = true }
	}
	return true
}

fn (mut s Server) receive(length int) int {
	if s.used < length {
		n := unsafe { C.recv(s.peer_fd, &s.input[s.used], u32(length - s.used), 0) }
		if n < 0 && C.errno in [C.EINTR, C.EAGAIN, C.EWOULDBLOCK]! { return 0 }
		if n <= 0 {
			if n == 0 || peer_closed(C.errno) { s.stop_reason = .viewer_disconnected }
			return -1
		}
		s.used += n
	}
	return if s.used == length { 1 } else { 0 }
}

fn (mut s Server) initialize(now i64) {
	mut out := unsafe { s.output }
	put_u16(mut out, 0, s.width)
	put_u16(mut out, 2, s.height)
	for pos in 4 .. 24 { out[pos] = 0 }
	out[4] = 32
	out[5] = 24
	out[7] = 1
	out[9] = 255
	out[11] = 255
	out[13] = 255
	out[14] = 16
	out[15] = 8
	out[23] = u8(desktop_name.len)
	for i, byte in desktop_name { out[24 + i] = byte }
	s.handshake_write = .pending
	s.queue(24 + desktop_name.len, now)
}

fn (mut s Server) reject_protocol() bool {
	s.stop_reason = .protocol_rejected
	return false
}

fn (mut s Server) handshake(now i64) bool {
	length := if s.protocol == .version { version.len } else { 1 }
	result := s.receive(length)
	if result <= 0 { return result == 0 }
	match s.protocol {
		.version {
			for i, byte in version {
				if s.input[i] != byte { return s.reject_protocol() }
			}
			// Unix peer credentials and the compositor's consent gate already
			// control admission. SSH authenticates and encrypts the remote leg.
			s.output[0] = 1
			s.output[1] = 1
			s.queue(2, now)
			s.protocol = .security
		}
		.security {
			if s.input[0] != 1 { return s.reject_protocol() }
			for pos in 0 .. 4 { s.output[pos] = 0 }
			s.queue(4, now)
			s.protocol = .init
		}
		.init {
			if s.input[0] > 1 { return s.reject_protocol() }
			s.initialize(now)
			s.protocol = .ready
			s.deadline = 0
		}
		else { return false }
	}
	s.used = 0
	return true
}

fn (mut s Server) read_client(now i64) bool {
	// A bounded number of messages is processed per compositor pass. Giving
	// precedence to a queued frame also preserves pixel-format ordering.
	for _ in 0 .. input_capacity {
		if s.input_count == input_capacity { break }
		if s.cut_remaining > 0 {
			chunk := min(s.cut_remaining, s.input.len)
			result := s.receive(chunk)
			if result <= 0 { return result == 0 }
			if s.cut_extended {
				s.clipboard.read_extended(unsafe { &s.input[0] }, chunk)
				s.clipboard.reading = false
				s.cut_extended = false
			} else if s.clipboard.reading {
				s.clipboard.read_chunk(unsafe { &s.input[0] }, chunk)
			}
			for index in 0 .. chunk { s.input[index] = 0 }
			s.cut_remaining -= chunk
			if s.cut_remaining == 0 && s.clipboard.reading {
				s.clipboard.reading = false
				s.clipboard.phase = .received
			}
			s.used = 0
			if s.clipboard.ready_to_write() { return true }
			continue
		}
		if s.used == 0 {
			result := s.receive(1)
			if result <= 0 { return result == 0 }
		}
		kind := s.input[0]
		mut length := match kind {
			0 { 20 } // SetPixelFormat
			2 { 4 } // SetEncodings header
			3 { 10 } // FramebufferUpdateRequest
			4 { 8 } // KeyEvent
			5 { 6 } // PointerEvent
			6 { 8 } // ClientCutText header
			else { return s.reject_protocol() }
		}
		// A partial SetEncodings payload already passed the header boundary.
		if s.used < length {
			result := s.receive(length)
			if result <= 0 { return result == 0 }
		}
		data := unsafe { &s.input[0] }
		match kind {
			0 { s.format = choose_format(data) or { return s.reject_protocol() } }
			2 {
				count := get_u16(data, 2)
				if count > max_encodings { return s.reject_protocol() }
				length += count * 4
				result := s.receive(length)
				if result <= 0 { return result == 0 }
				mut extended := false
				for i in 0 .. count {
					if get_u32(data, 4 + i * 4) == clipboard_encoding {
						extended = true
						break
					}
				}
				if extended != s.clipboard.extended.enabled {
					s.revoke_clipboard()
					s.clipboard.extended = ExtendedClipboard{ enabled: extended }
				}
				if extended {
					s.queue_clipboard_control(.capabilities, clipboard_caps | clipboard_default_flags, now)
				}
			}
			3 {
				if s.input[1] > 1 { return s.reject_protocol() }
				rect := requested_rect(data, s.width, s.height)
				s.region = if s.requested { combine_rects(s.region, rect) } else { rect }
				s.requested = true
				s.force_frame = s.force_frame || s.input[1] == 0
			}
			4 {
				if s.controlling() {
					if s.input[1] > 1 { return s.reject_protocol() }
					s.enqueue_input(InputEvent{ kind: .key, key: get_u32(data, 4), down: s.input[1] == 1 })
				}
				for i in 1 .. length { s.input[i] = 0 }
			}
			5 {
				if s.controlling() {
					x := get_u16(data, 2)
					y := get_u16(data, 4)
					if x >= s.width || y >= s.height { return s.reject_protocol() }
					s.enqueue_input(InputEvent{
						kind: .pointer
						x: x * (s.source_width - 1) / max(1, s.width - 1)
						y: y * (s.source_height - 1) / max(1, s.height - 1)
						buttons: s.input[1]
					})
				}
			}
			6 {
				wire_length := get_u32(data, 4)
				s.cut_extended = wire_length >> 31 != 0
				text_length := if s.cut_extended { u32(0) - wire_length } else { wire_length }
				if s.cut_extended {
					if !s.clipboard.extended.enabled || text_length < 4 || text_length > extended_wire_limit {
						return s.reject_protocol()
					}
				} else if text_length > max_clipboard { return s.reject_protocol() }
				s.cut_remaining = int(text_length)
				s.clipboard.reading = text_length > 0 && s.clipboard.phase == .waiting
			}
			else {}
		}
		s.used = 0
		if s.sent < s.length { return true }
	}
	return true
}

// A local decision can put a deadline on an existing view-only grant once.
pub fn (mut s Server) limit_view(now i64) bool {
	if s.expire_view(now) || !s.can_limit_view() { return false }
	return s.set_view_deadline(now, now + timed_view_ms)
}

// Apply a five-minute limit to an untimed view or shorten its existing grant.
pub fn (mut s Server) shorten_view(now i64) bool {
	if s.expire_view(now) || s.state != .sharing || s.access != .view_only { return false }
	return s.set_view_deadline(now, now + short_view_seconds * 1000)
}

fn (mut s Server) set_view_deadline(now i64, deadline i64) bool {
	if (s.view_deadline != 0 && deadline >= s.view_deadline) || (s.deadline != 0 && now >= s.deadline) {
		return false
	}
	match s.peek_peer_input() {
		.closed {
			s.stop_for(.viewer_disconnected)
			return false
		}
		.failed { return false }
		.quiet, .data {}
	}
	s.view_deadline = deadline
	return true
}

// End the share before the next socket operation or local transfer action.
pub fn (mut s Server) expire_view(now i64) bool {
	if !s.timed_viewing() || now < s.view_deadline { return false }
	if s.peek_peer_input() == .closed {
		s.stop_for(.viewer_disconnected)
	} else {
		s.stop_for(.view_expired)
	}
	return true
}

pub fn (mut s Server) tick(frame Frame, presented bool, now i64) {
	s.reap_canceled_audio()
	if s.expire_view(now) { return }
	if s.deadline != 0 && now >= s.deadline {
		reason := if s.state == .sharing {
			match s.peek_peer_input() {
				.closed { StopReason.viewer_disconnected }
				.quiet, .data { StopReason.handshake_timed_out }
				.failed { StopReason.unspecified }
			}
		} else {
			StopReason.unspecified
		}
		s.stop_for(reason)
		return
	}
	match s.state {
		.off { return }
		.waiting {
			s.accept(now)
			return
		}
		.consent {
			if s.peek_peer_input() != .quiet { s.stop() }
			return
		}
		.sharing {
			if !frame.valid() {
				s.stop()
				return
			}
			if frame.width != s.source_width || frame.height != s.source_height {
				s.stop_for(.framebuffer_resized)
				return
			}
		}
	}
	// Enforce local consent before processing or delivering viewer input.
	if s.controlling() && now >= s.control_deadline {
		s.revoke_control()
		if s.state == .off { return }
		s.control_expired = true
	}
	defer {
		if s.file_available() {
			s.tick_file(now)
			if !s.expire_upload(now) { s.upload.tick(now) }
			if s.audio.tick(s.peer_fd, now) { s.expirations.audio_receive = true }
		}
	}
	s.expire_received_clipboard(now)
	if s.state == .off { return }
	s.expire_sent_clipboard(now)
	if s.state == .off { return }
	s.changed = s.changed || presented
	if !s.flush(now) {
		s.stop()
		return
	}
	if s.sent < s.length { return }
	s.clear_clipboard_packet()
	if s.protocol != .ready {
		if !s.handshake(now) { s.stop() }
		return
	}
	if s.write_clipboard(now) { return }
	if !s.read_client(now) {
		s.stop()
		return
	}
	if s.write_clipboard(now) { return }
	if frame.withheld || !s.pending_frame() || now < s.next_frame { return }
	s.queue_frame(frame, now)
	if !s.flush(now) { s.stop() }
}
