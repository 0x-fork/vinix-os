// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import compress.zlib
import desktop.remoteshare
import desktop.sessionipc
import desktop.windowfb
import encoding.binary
import os
import time

#include <fcntl.h>
#include <poll.h>
#include <sys/reboot.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

fn C.reboot(int) int
fn C.setgid(u32) int
fn C.setuid(u32) int
fn C.shutdown(int, int) int
fn C.waitpid(int, &i32, int) int

const runtime_base = '/tmp/share-test'
const session_uid = 1000
const socket_path = '/tmp/share-test/vinix-session.1000/screen-share'
const audio_path = '/tmp/share-test/vinix-session.1000/screen-share-audio'
const version = 'RFB 003.008\n'

fn report(line string) {
	$if amd64 {
		// The amd64 graphical console need not duplicate stdout to serial.
		fd := C.open(c'/dev/com1', C.O_WRONLY | C.O_CLOEXEC, 0)
		if fd >= 0 {
			text := line + '\n'
			C.write(fd, text.str, usize(text.len))
			C.close(fd)
			return
		}
	}
	println(line)
}

struct Descriptor {
	fd      i32
	events  i16
	revents i16
}

fn poll_ready(fd int, events i16, timeout int) bool {
	mut item := Descriptor{ fd: i32(fd), events: events }
	return C.poll(voidptr(&item), 1, timeout) > 0
}

fn readable(fd int, timeout int) bool {
	return poll_ready(fd, C.POLLIN, timeout)
}

fn read_bytes(fd int, length int) ![]u8 {
	bytes := []u8{len: length}
	sessionipc.session_read_exact(fd, bytes.data, length, 3000)!
	return bytes
}

fn send_bytes(fd int, bytes []u8) ! {
	if C.write(fd, bytes.data, u32(bytes.len)) != bytes.len {
		return error('test viewer could not send RFB request')
	}
}

fn expect_eof(fd int) ! {
	mut byte := u8(0)
	if !readable(fd, 3000) || C.read(fd, &byte, 1) != 0 {
		return error('test viewer did not observe EOF')
	}
}

fn clipboard_test(mut server remoteshare.Server, viewer_fd int, frame remoteshare.Frame) ! {
	offer := [u8(6), 0, 0, 0, 0, 0, 0, 1, 0xe9]
	send_bytes(viewer_fd, offer)!
	server.tick(frame, false, 240)
	if server.clipboard_phase() != .idle || readable(viewer_fd, 0) {
		return error('viewer initiated a clipboard transfer without local consent')
	}
	if !server.arm_clipboard(250) { return error('local clipboard receive was refused') }
	send_bytes(viewer_fd, offer)!
	server.tick(frame, false, 260)
	text := server.take_clipboard(260) or { return error('accepted text is missing') }
	defer { unsafe { text.free() } }
	if text != 'é' || server.take_clipboard(260) != none {
		return error('clipboard decoding or one-shot receive failed')
	}
	if !server.send_clipboard('ü', 270) { return error('local clipboard send was refused') }
	if server.take_clipboard_send_completed() { return error('queued clipboard was reported complete') }
	server.tick(frame, false, 270)
	if read_bytes(viewer_fd, 9)! != [u8(3), 0, 0, 0, 0, 0, 0, 1, 0xfc] {
		return error('server sent incorrect clipboard text')
	}
	if !server.take_clipboard_send_completed() || server.take_clipboard_send_completed() {
		return error('legacy clipboard write did not complete exactly once')
	}
	if !server.send_clipboard('pending', 280) { return error('second local send was refused') }
	server.revoke_clipboard()
	server.tick(frame, false, 290)
	if readable(viewer_fd, 0) || server.take_clipboard_send_completed() {
		return error('clipboard data was sent or reported complete after revocation')
	}
}

fn extended_packet(kind u8, flags u32, body []u8) []u8 {
	mut wire := []u8{len: 12, cap: 12 + body.len}
	wire[0] = kind
	binary.big_endian_put_u32_at(mut wire, u32(-(body.len + 4)), 4)
	binary.big_endian_put_u32_at(mut wire, flags, 8)
	wire << body
	return wire
}

fn expect_extended_text(viewer_fd int, plain []u8) ! {
	header := read_bytes(viewer_fd, 8)!
	length := -int(i32(binary.big_endian_u32_at(header, 4)))
	if header[0] != 3 || length < 4 || length > 10 * 1024 {
		return error('invalid outgoing extended clipboard header')
	}
	message := read_bytes(viewer_fd, length)!
	if binary.big_endian_u32_at(message, 0) != u32(0x10000001)
		|| zlib.decompress(message[4..])! != plain || readable(viewer_fd, 0) {
		return error('outgoing extended clipboard text disagrees with the expected wire form')
	}
}

fn unicode_clipboard_test(mut server remoteshare.Server, viewer_fd int, frame remoteshare.Frame) ! {
	send_bytes(viewer_fd, [u8(2), 0, 0, 1, 0xc0, 0xa1, 0xe5, 0xce])!
	server.tick(frame, false, 300)
	if read_bytes(viewer_fd, 16)! != extended_packet(3, 0x1b000001, [u8(0), 0, 0, 0]) {
		return error('extended clipboard capability negotiation failed')
	}
	text := 'こんにちは Grüß 🌍\r\nΚαλημέρα'
	mut plain := []u8{len: 5 + text.len}
	binary.big_endian_put_u32(mut plain, u32(text.len + 1))
	unsafe { vmemcpy(&plain[4], text.str, text.len) }
	provide := extended_packet(6, 0x10000001, zlib.compress(plain)!)
	notify := extended_packet(6, 0x08000001, [])
	send_bytes(viewer_fd, notify)!
	send_bytes(viewer_fd, provide)!
	server.tick(frame, false, 310)
	if server.clipboard_phase() != .idle || readable(viewer_fd, 0) {
		return error('extended clipboard accepted viewer data without consent')
	}
	if !server.arm_clipboard(320) { return error('could not arm extended clipboard') }
	server.tick(frame, false, 320)
	request := extended_packet(3, 0x02000001, [])
	if read_bytes(viewer_fd, request.len)! != request {
		return error('extended clipboard did not request the announced text')
	}
	if server.take_clipboard_send_completed() { return error('request was reported as sent text') }
	send_bytes(viewer_fd, provide)!
	server.tick(frame, false, 330)
	copy := server.take_clipboard(330) or { return error('extended clipboard did not receive text') }
	defer { unsafe { copy.free() } }
	if copy != 'こんにちは Grüß 🌍\nΚαλημέρα' || server.take_clipboard(331) != none {
		return error('extended clipboard altered Unicode or repeated a transfer')
	}
	if !server.send_clipboard(copy, 340) { return error('could not send the Unicode clipboard') }
	server.tick(frame, false, 340)
	expect_extended_text(viewer_fd, plain)!
	if !server.take_clipboard_send_completed() || server.take_clipboard_send_completed() {
		return error('extended clipboard write did not complete exactly once')
	}
	if !server.send_clipboard('discard π', 350) { return error('could not stage Unicode revocation') }
	server.revoke_control()
	server.tick(frame, false, 360)
	if readable(viewer_fd, 0) { return error('revoked extended clipboard payload was sent') }

	send_bytes(viewer_fd, extended_packet(6, 0x1b000001, [u8(0), 0, 0, 0]))!
	server.tick(frame, false, 370)
	if !server.arm_clipboard(380) || !server.send_clipboard('discard π', 380) {
		return error('could not prepare consent in both directions')
	}
	server.tick(frame, false, 380)
	server.tick(frame, false, 390)
	announcement := extended_packet(3, 0x08000001, [])
	if read_bytes(viewer_fd, request.len)! != request
		|| read_bytes(viewer_fd, announcement.len)! != announcement || !server.clipboard_send_pending() {
		return error('outgoing clipboard did not wait for the viewer')
	}
	server.cancel_clipboard_send()
	send_bytes(viewer_fd, extended_packet(6, 0x02000001, []))!
	send_bytes(viewer_fd, provide)!
	send_bytes(viewer_fd, [u8(3), 0, 0, 0, 0, 0, 0, 1, 0, 1])!
	server.tick(frame, false, 420)
	if server.clipboard_send_pending() || server.take_clipboard_send_completed() || server.phase() != .sharing
		|| read_bytes(viewer_fd, 20)![16..] != [u8(0x56), 0x34, 0x12, 0] || readable(viewer_fd, 0) {
		return error('canceling clipboard send leaked text or ended the picture')
	}
	received := server.take_clipboard(420) or { return error('outgoing cancellation discarded the inbound transfer') }
	defer { unsafe { received.free() } }
	if received != copy { return error('inbound text changed during outgoing cancellation') }

	if !server.arm_clipboard(630) || !server.send_clipboard(copy, 630) {
		return error('could not prepare both transfers before canceling a receive')
	}
	server.tick(frame, false, 630)
	server.tick(frame, false, 640)
	if read_bytes(viewer_fd, request.len)! != request
		|| read_bytes(viewer_fd, announcement.len)! != announcement {
		return error('missing independent request and announcement before receive cancellation')
	}
	if !server.cancel_clipboard_receive(650) || server.cancel_clipboard_receive(650) {
		return error('an active receive did not cancel exactly once')
	}
	send_bytes(viewer_fd, provide)!
	send_bytes(viewer_fd, [u8(3), 0, 0, 0, 0, 0, 0, 1, 0, 1])!
	server.tick(frame, false, 660)
	if server.clipboard_phase() != .idle || !server.clipboard_send_pending()
		|| server.phase() != .sharing || !readable(viewer_fd, 0)
		|| read_bytes(viewer_fd, 20)![16..] != [u8(0x56), 0x34, 0x12, 0] {
		return error('receive cancellation accepted late text, lost the send or ended the picture')
	}
	send_bytes(viewer_fd, extended_packet(6, 0x02000001, []))!
	server.tick(frame, false, 670)
	expect_extended_text(viewer_fd, plain)!
	if !server.take_clipboard_send_completed() || server.take_clipboard_send_completed() {
		return error('independent send did not complete exactly once after receive cancellation')
	}
	if !server.arm_clipboard(680) { return error('could not rearm the canceled receive') }
	server.tick(frame, false, 680)
	if read_bytes(viewer_fd, request.len)! != request {
		return error('a fresh consent did not request clipboard text')
	}
	send_bytes(viewer_fd, provide)!
	server.tick(frame, false, 690)
	if server.clipboard_phase() != .received || !server.cancel_clipboard_receive(691)
		|| server.cancel_clipboard_receive(691) || server.take_clipboard(691) != none {
		return error('discarding the received text did not consume it once')
	}
}

fn transfer_expiry_test(mut server remoteshare.Server, frame remoteshare.Frame) ! {
	source := runtime_base + '/expiry-test-file'
	defer { unsafe { source.free() } }
	os.write_file(source, 'selected expiry test')!
	if !server.offer_file(source, 700) || !server.arm_upload(700) {
		return error('could not approve the file expiry tests')
	}
	if !server.arm_audio(30_700) { return error('could not approve the audio expiry test') }
	mut incomplete := windowfb.connect(audio_path)!
	defer { incomplete.close() }
	send_bytes(incomplete.fd, 'POST /audio HTTP/1.0\r\nContent-Length: 8\r\n\r\n1234'.bytes())!
	// Accept the upload before queuing clipboard text which must expire unsent.
	server.tick(frame, false, 30_700)
	if server.audio_phase() != .waiting || os.exists(audio_path)
		|| server.take_transfer_expirations() != remoteshare.TransferExpirations{} {
		return error('the incomplete audio upload did not wait for its deadline')
	}
	if !server.arm_clipboard(30_700) || !server.send_clipboard('expiry test text', 30_700) {
		return error('could not approve the clipboard expiry tests')
	}
	if server.take_transfer_expirations() != remoteshare.TransferExpirations{} {
		return error('approval was reported as expiry')
	}
	server.tick(frame, false, 60_700)
	expired := server.take_transfer_expirations()
	if !expired.clipboard_send || !expired.clipboard_receive || !expired.file_send || !expired.file_receive
		|| !expired.audio_receive || server.audio_phase() != .failed || server.audio_poll_fd() != -1
		|| server.phase() != .sharing || server.clipboard_phase() != .idle || server.clipboard_send_pending()
		|| server.file_phase() != .failed || server.upload_phase() != .failed
		|| server.take_transfer_expirations() != remoteshare.TransferExpirations{} {
		return error('could not distinguish approved transfer expiry from revocation')
	}
	expect_eof(incomplete.fd) or { return error('expired audio sender did not observe EOF') }
}

fn submit_clip(mut server remoteshare.Server, frame remoteshare.Frame, fd int, frames int, level int) ! {
	mut pcm := []u8{len: frames * 4}
	defer { unsafe { pcm.free() } }
	for index in 0 .. frames {
		value := u16(i16(if index % 100 < 50 { level } else { -level }))
		at := index * 4
		binary.little_endian_put_u16_at(mut pcm, value, at)
		binary.little_endian_put_u16_at(mut pcm, value, at + 2)
	}
	send_bytes(fd, 'POST /audio HTTP/1.0\r\nContent-Length: ${pcm.len}\r\n\r\n'.bytes())!
	for at := 0; at < pcm.len; at += 4000 {
		send_bytes(fd, pcm[at..at + 4000])!
		server.tick(frame, false, sessionipc.monotonic_millis())
	}
}

fn audio_test(mut server remoteshare.Server, ready_pipe int, frame remoteshare.Frame) ! {
	if os.exists(audio_path) { return error('audio endpoint was open without consent') }
	if !server.arm_audio(sessionipc.monotonic_millis()) { return error('audio consent was refused') }
	if C.write(ready_pipe, c'2', 1) != 1 || !readable(server.audio_poll_fd(), 3000) {
		return error('foreign audio sender did not arrive')
	}
	server.tick(frame, false, sessionipc.monotonic_millis())
	if server.audio_phase() != .waiting || !os.exists(audio_path) {
		return error('foreign UID consumed the clip consent')
	}
	mut canceled := windowfb.connect(audio_path)!
	defer { canceled.close() }
	send_bytes(canceled.fd, 'POST /audio HTTP/1.0\r\nContent-Length: 8\r\n\r\n1234'.bytes())!
	server.tick(frame, false, sessionipc.monotonic_millis())
	server.revoke_control()
	if server.audio_phase() != .idle || os.exists(audio_path) {
		return error('audio consent survived revocation')
	}
	expect_eof(canceled.fd)!
	if !server.arm_audio(sessionipc.monotonic_millis()) { return error('second audio consent was refused') }
	mut interrupted := windowfb.connect(audio_path)!
	submit_clip(mut server, frame, interrupted.fd, 48_000, 13000)!
	if server.audio_phase() != .playing { return error('complete clip did not start a playback worker') }
	time.sleep(20 * time.millisecond)
	interrupted.close()
	server.tick(frame, false, sessionipc.monotonic_millis())
	if server.audio_phase() != .failed || os.exists(audio_path) {
		return error('audio upload disconnect left an active playback grant')
	}
	if server.take_audio_playback_completed() { return error('interrupted clip reported completion') }
	cleanup := sessionipc.monotonic_millis() + 3000
	for sessionipc.monotonic_millis() < cleanup && !os.exists(audio_path) {
		server.tick(frame, false, sessionipc.monotonic_millis())
		if server.arm_audio(sessionipc.monotonic_millis()) { break }
		time.sleep(2 * time.millisecond)
	}
	if !os.exists(audio_path) { return error('disconnected sender left an audio worker running') }
	mut sender := windowfb.connect(audio_path)!
	defer { sender.close() }
	submit_clip(mut server, frame, sender.fd, 12_000, 7000)!
	if server.take_audio_playback_completed() { return error('audio upload reported playback before drain') }
	deadline := sessionipc.monotonic_millis() + 8000
	mut completions := 0
	for sessionipc.monotonic_millis() < deadline && server.audio_phase() in [.waiting, .playing]! {
		server.tick(frame, false, sessionipc.monotonic_millis())
		if server.take_audio_playback_completed() { completions++ }
		time.sleep(2 * time.millisecond)
	}
	if server.audio_phase() != .complete || os.exists(audio_path) {
		return error('audio output did not complete (${server.audio_phase()})')
	}
	if read_bytes(sender.fd, 12)!.bytestr() != 'HTTP/1.0 204' {
		return error('sender did not receive playback acknowledgement')
	}
	server.tick(frame, false, sessionipc.monotonic_millis())
	if completions != 1 || server.take_audio_playback_completed() {
		return error('completed clip did not report exactly one playback completion')
	}
}

fn pending_consent_test(mut server remoteshare.Server, frame remoteshare.Frame) ! {
	mut pending := windowfb.connect(socket_path)!
	defer { pending.close() }
	server.tick(frame, false, 120)
	server.tick(remoteshare.Frame{ ...frame, height: 2 }, true, 120)
	if server.phase() != .consent || readable(pending.fd, 0)
		|| poll_ready(server.input_fd(), server.input_events(), 0)
		|| server.take_stop_reason() != .unspecified {
		return error('silent viewer did not wait for consent without waking the poll')
	}
	if C.shutdown(pending.fd, C.SHUT_WR) != 0
		|| !poll_ready(server.input_fd(), server.input_events(), 3000) {
		return error('viewer EOF did not wake the compositor consent poll')
	}
	server.tick(frame, false, 121)
	if server.phase() != .off || server.take_handshake_completed()
		|| server.take_stop_reason() != .unspecified {
		return error('viewer EOF before consent started or preserved the session')
	}
	expect_eof(pending.fd)!

	server.invite(122)!
	mut eager := windowfb.connect(socket_path)!
	defer { eager.close() }
	server.tick(frame, false, 123)
	if server.phase() != .consent { return error('fresh invitation did not reach consent') }
	send_bytes(eager.fd, version.bytes())!
	if C.shutdown(eager.fd, C.SHUT_WR) != 0 || server.approve_with_access(frame, 124, .control)
		|| server.phase() != .off || server.take_handshake_completed()
		|| server.take_stop_reason() != .unspecified {
		return error('a click approved the departed viewer with bytes still queued')
	}
	mut byte := u8(0)
	if !readable(eager.fd, 3000) { return error('departed eager viewer stayed open') }
	count := C.recv(eager.fd, &byte, 1, 0)
	if count > 0 || (count < 0 && C.errno != C.ECONNRESET) {
		return error('departed eager viewer received data before consent')
	}
}

fn desktop_stop_test(mut server remoteshare.Server, frame remoteshare.Frame) ! {
	for reason in [remoteshare.StopReason.session_end, .display_handoff]! {
		for approved in [false, true]! {
			server.invite(12_000)!
			mut viewer := windowfb.connect(socket_path)!
			defer { viewer.close() }
			server.tick(frame, false, 12_001)
			if server.phase() != .consent {
				return error('desktop stop viewer did not reach consent')
			}
			if approved && !server.approve(frame, 12_002) {
				return error('desktop stop viewer was not approved')
			}
			server.stop_for(reason)
			server.stop_for(.local_request)
			expected := if approved { reason } else { remoteshare.StopReason.unspecified }
			if server.phase() != .off || server.take_stop_reason() != expected
				|| server.take_stop_reason() != .unspecified {
				return error('desktop stop reason differed from the approved session')
			}
			expect_eof(viewer.fd)!
		}
	}
}

fn invitation_countdown_test(mut server remoteshare.Server, frame remoteshare.Frame) ! {
	invited := i64(1_000_000)
	server.invite(invited)!
	server.tick(frame, false, invited + 119_999)
	if server.phase() != .waiting || server.remaining_ms(invited) != 120_000
		|| server.remaining_ms(invited + 119_999) != 1 || server.remaining_ms(invited + 120_000) != 0 {
		return error('invitation countdown did not reach the listener deadline')
	}
	server.tick(frame, false, invited + 120_000)
	if server.phase() != .off || os.exists(socket_path) || server.take_stop_reason() != .unspecified {
		return error('expired invitation kept its listener or reported an approved stop')
	}
	fresh := invited + 120_001
	server.invite(fresh)!
	mut viewer := windowfb.connect(socket_path)!
	defer { viewer.close() }
	connected := fresh + 119_999
	server.tick(frame, false, connected)
	server.tick(frame, false, connected + 29_999)
	if server.phase() != .consent || server.remaining_ms(connected) != 30_000
		|| server.remaining_ms(connected + 29_999) != 1
		|| server.remaining_ms(connected + 30_000) != 0 || readable(viewer.fd, 0) {
		return error('viewer countdown did not start a fresh private consent window')
	}
	server.tick(frame, false, connected + 30_000)
	if server.phase() != .off || server.take_handshake_completed()
		|| server.take_stop_reason() != .unspecified {
		return error('consent expiry started or preserved a sharing session')
	}
	expect_eof(viewer.fd)!
}

fn finish_test_handshake(mut server remoteshare.Server, frame remoteshare.Frame, now i64, access remoteshare.Access) !&windowfb.Connection {
	server.invite(now)!
	mut peer := windowfb.connect(socket_path)!
	mut connected := false
	defer { if !connected { peer.close() } }
	server.tick(frame, false, now)
	if !server.approve_with_access(frame, now, access) { return error('local sharing approval failed') }
	server.tick(frame, false, now)
	if read_bytes(peer.fd, version.len)!.bytestr() != version {
		return error('locally approved peer did not receive RFB version')
	}
	send_bytes(peer.fd, version.bytes())!
	for size in [2, 4, 44] {
		server.tick(frame, false, now)
		server.tick(frame, false, now)
		read_bytes(peer.fd, size)!
		if size < 44 { send_bytes(peer.fd, [u8(1)])! }
	}
	if !server.take_handshake_completed() { return error('peer did not complete its handshake') }
	connected = true
	return peer
}

fn control_expiry_test(mut server remoteshare.Server, frame remoteshare.Frame) ! {
	now := i64(40_000)
	mut peer := finish_test_handshake(mut server, frame, now, .control)!
	defer { peer.close() }
	if server.remaining_ms(now) != 300_000 || server.remaining_ms(now + 299_999) != 1
		|| server.remaining_ms(now + 300_000) != 0 {
		return error('control countdown did not reflect the active local grant')
	}
	key := [u8(4), 1, 0, 0, 0, 0, 0, 98]
	send_bytes(peer.fd, key)!
	server.tick(frame, false, now + 299_999)
	if !server.controlling() || !server.input_pending() || server.take_control_expired() {
		return error('control expired before the five-minute deadline')
	}
	send_bytes(peer.fd, key)!
	send_bytes(peer.fd, [u8(3), 0, 0, 0, 0, 0, 0, 1, 0, 1])!
	server.tick(frame, true, now + 300_000)
	if !server.control_revoked() || server.take_input() != none || server.input_pending()
		|| !server.take_control_expired() || server.take_control_expired() {
		return error('control deadline failed to clear input and report one expiry')
	}
	if read_bytes(peer.fd, 20)![16..] != [u8(0x56), 0x34, 0x12, 0] {
		return error('control expiry interrupted the original RFB connection')
	}
	server.stop()
}

enum ViewExpiry {
	approved
	limited
	shortened
}

fn timed_view_expiry_test(mut server remoteshare.Server, frame remoteshare.Frame, method ViewExpiry) ! {
	now := i64(50_000)
	access := if method == .limited { remoteshare.Access.view_only } else { remoteshare.Access.timed_view_only }
	mut peer := finish_test_handshake(mut server, frame, now, access)!
	defer { peer.close() }
	granted := if method == .approved { now } else { now + 1000 }
	if method == .limited {
		if server.timed_viewing() || server.remaining_ms(granted) != 0 || !server.limit_view(granted) {
			return error('the active view-only share could not be limited')
		}
	}
	if method == .shortened {
		if server.remaining_ms(granted) != 899_000 || !server.shorten_view(granted) {
			return error('the longer view-only share could not be shortened to five minutes')
		}
	}
	duration := if method == .shortened { 300_000 } else { 900_000 }
	deadline := granted + duration
	if server.remaining_ms(granted) != duration || server.limit_view(granted + 1)
		|| server.shorten_view(deadline - 300_000) || server.shorten_view(deadline - 1)
		|| server.remaining_ms(deadline - 1) != 1
		|| server.remaining_ms(deadline) != 0 {
		return error('view countdown did not reflect the active local grant')
	}
	if !server.arm_audio(deadline - 2) || !server.arm_upload(deadline - 2) {
		return error('timed view-only session did not arm local transfers')
	}
	mut audio := windowfb.connect(audio_path)!
	defer { audio.close() }
	mut upload := windowfb.connect(runtime_base + '/vinix-session.1000/screen-share-upload')!
	defer { upload.close() }
	send_bytes(peer.fd, [u8(4), 1, 0, 0, 0, 0, 0, 98])!
	send_bytes(peer.fd, [u8(3), 0, 0, 0, 0, 0, 0, 1, 0, 1])!
	server.tick(frame, true, deadline - 1)
	if !server.timed_viewing() || server.input_pending()
		|| read_bytes(peer.fd, 20)![16..] != [u8(0x56), 0x34, 0x12, 0] {
		return error('timed share did not deliver a view-only frame immediately before its deadline')
	}
	if !server.send_clipboard('unsent fixture text', deadline - 1) {
		return error('timed share did not queue the last clipboard transfer')
	}
	server.tick(frame, false, deadline)
	if server.phase() != .off || server.take_stop_reason() != .view_expired
		|| server.take_stop_reason() != .unspecified || server.take_clipboard_send_completed()
		|| server.audio_phase() != .idle || server.upload_phase() != .idle {
		return error('timed view expiry did not stop the share and revoke its transfers exactly once')
	}
	expect_eof(peer.fd)!
	expect_eof(audio.fd)!
	expect_eof(upload.fd)!
}

fn video_pause_test(mut server remoteshare.Server, frame remoteshare.Frame) ! {
	now := i64(60_000)
	mut peer := finish_test_handshake(mut server, frame, now, .timed_view_only)!
	defer { peer.close() }
	request := [u8(3), 0, 0, 0, 0, 0, 0, 1, 0, 1]
	send_bytes(peer.fd, request)!
	server.tick(frame, true, now)
	if read_bytes(peer.fd, 20)![16..] != [u8(0x56), 0x34, 0x12, 0] {
		return error('viewer did not receive the last active frame')
	}
	if !server.set_video_paused(true, now + 1) || !server.video_paused() {
		return error('local video pause failed')
	}
	pixels := [u32(0xabcdef), 0, 0, 0]!
	changed := remoteshare.Frame{...frame, pixels: unsafe { &pixels[0] }}
	send_bytes(peer.fd, request)!
	server.tick(changed, true, now + 300)
	server.tick(changed, true, now + 600)
	if readable(peer.fd, 0) || !server.video_paused() || server.pending_frame() {
		return error('a changed desktop frame leaked while video was paused')
	}
	if !server.send_clipboard('a', now + 601) {
		return error('video pause blocked an independent clipboard approval')
	}
	server.tick(changed, false, now + 601)
	if read_bytes(peer.fd, 9)! != [u8(3), 0, 0, 0, 0, 0, 0, 1, `a`] || readable(peer.fd, 0) {
		return error('video pause did not isolate independently approved clipboard bytes')
	}
	if !server.take_clipboard_send_completed() {
		return error('paused video did not report the completed clipboard send')
	}
	if !server.set_video_paused(false, now + 602) || !server.pending_frame() {
		return error('local resume lost the pending viewer request')
	}
	server.tick(changed, false, now + 602)
	if read_bytes(peer.fd, 20)![16..] != [u8(0xef), 0xcd, 0xab, 0] {
		return error('confirmed resume did not deliver the changed frame')
	}
	deadline := now + 900_000
	if !server.set_video_paused(true, deadline - 1) || server.remaining_ms(deadline - 1) != 1
		|| server.set_video_paused(false, deadline) || server.take_stop_reason() != .view_expired {
		return error('video pause or resume changed the original share deadline')
	}
	expect_eof(peer.fd)!
}

fn private_picker_frame_test(mut server remoteshare.Server, frame remoteshare.Frame) ! {
	now := i64(62_000)
	mut peer := finish_test_handshake(mut server, frame, now, .timed_view_only)!
	defer {
		peer.close()
		server.stop()
	}
	private_pixels := [u32(0xabcdef), 0, 0, 0]!
	private_frame := remoteshare.Frame{...frame, pixels: unsafe { &private_pixels[0] }, withheld: true}
	request := [u8(3), 0, 0, 0, 0, 0, 0, 1, 0, 1]
	send_bytes(peer.fd, request)!
	server.tick(private_frame, true, now + 300)
	server.tick(private_frame, false, now + 600)
	if readable(peer.fd, 0) {
		return error('the transport disclosed pixels from a private frame')
	}
	server.tick(frame, true, now + 900)
	if read_bytes(peer.fd, 20)![16..] != [u8(0x56), 0x34, 0x12, 0] {
		return error('the first public frame did not satisfy the pending viewer request')
	}
	if !server.set_video_paused(true, now + 910) {
		return error('could not pause video for the private-frame test')
	}
	send_bytes(peer.fd, request)!
	server.tick(private_frame, true, now + 1200)
	server.tick(frame, true, now + 1500)
	if readable(peer.fd, 0) || !server.video_paused() || !server.timed_viewing() {
		return error('ending frame privacy changed manual video pause or the viewing grant')
	}
	if !server.set_video_paused(false, now + 1600) {
		return error('could not resume manually paused video')
	}
	server.tick(frame, false, now + 1601)
	if read_bytes(peer.fd, 20)![16..] != [u8(0x56), 0x34, 0x12, 0] {
		return error('manual resume did not deliver only the public frame')
	}
}

fn cancel_all_transfers_test(mut server remoteshare.Server, frame remoteshare.Frame) ! {
	now := i64(63_000)
	mut viewer := finish_test_handshake(mut server, frame, now, .timed_view_only)!
	defer { viewer.close() }
	path := runtime_base + '/offered.bin'
	os.write_file(path, 'file awaiting transmission')!
	defer { os.rm(path) or {} }
	if !server.offer_file(path, now + 1) || !server.arm_upload(now + 1) || !server.arm_audio(now + 1) {
		return error('could not prepare the independent file and audio transfers')
	}
	file_path := runtime_base + '/vinix-session.1000/screen-share-file'
	upload_path := runtime_base + '/vinix-session.1000/screen-share-upload'
	mut file := windowfb.connect(file_path)!
	defer { file.close() }
	mut upload := windowfb.connect(upload_path)!
	defer { upload.close() }
	mut audio := windowfb.connect(audio_path)!
	defer { audio.close() }
	server.tick(frame, false, now + 2)
	if !server.arm_clipboard(now + 3) || !server.send_clipboard('clipboard awaiting transmission', now + 3)
		|| !server.transfers_pending() || !server.cancel_transfers(now + 4) {
		return error('local cancellation did not revoke the prepared transfers')
	}
	if server.transfers_pending() || server.cancel_transfers(now + 5) {
		return error('transfer cancellation left a grant active or repeated the action')
	}
	if server.take_clipboard_send_completed() {
		return error('transfer cancellation reported an undelivered clipboard send as complete')
	}
	if os.exists(file_path) || os.exists(upload_path) || os.exists(audio_path) {
		return error('transfer cancellation left a listener socket on disk')
	}
	expect_eof(file.fd)!
	expect_eof(upload.fd)!
	expect_eof(audio.fd)!
	send_bytes(viewer.fd, [u8(6), 0, 0, 0, 0, 0, 0, 1, `x`])!
	send_bytes(viewer.fd, [u8(3), 0, 0, 0, 0, 0, 0, 1, 0, 1])!
	server.tick(frame, true, now + 6)
	if read_bytes(viewer.fd, 20)![16..] != [u8(0x56), 0x34, 0x12, 0]
		|| server.take_clipboard(now + 6) != none || server.remaining_ms(now + 6) != 899_994 {
		return error('transfer cancellation changed the timed view or accepted late clipboard bytes')
	}
	server.stop()
}

fn partial_video_pause_test(mut server remoteshare.Server) ! {
	pixels := []u32{len: 640 * 480}
	defer { unsafe { pixels.free() } }
	frame := remoteshare.Frame{pixels: pixels.data, width: 640, height: 480, stride: 640}
	now := i64(70_000)
	mut peer := finish_test_handshake(mut server, frame, now, .view_only)!
	defer { peer.close() }
	send_bytes(peer.fd, [u8(3), 0, 0, 0, 0, 0, 2, 128, 1, 224])!
	server.tick(frame, false, now)
	header := read_bytes(peer.fd, 16)!
	if header[0] != 0 || server.input_events() != C.POLLOUT {
		return error('fixture did not start writing a full-size framebuffer')
	}
	if server.set_video_paused(true, now + 1) || server.phase() != .off
		|| server.take_stop_reason() != .local_request {
		return error('pause kept a connection with a partly transmitted frame')
	}
	mut received := header.len
	mut buffer := [4096]u8{}
	for readable(peer.fd, 3000) {
		count := C.read(peer.fd, &buffer[0], buffer.len)
		if count == 0 { return }
		if count < 0 || received + count > 128 * 1024 { break }
		received += count
	}
	return error('paused transport did not close after sending only its first write')
}

fn write_stall_test(mut server remoteshare.Server) ! {
	pixels := []u32{len: 640 * 480}
	defer { unsafe { pixels.free() } }
	frame := remoteshare.Frame{ pixels: pixels.data, width: 640, height: 480, stride: 640 }
	now := i64(20_000)
	mut stalled := finish_test_handshake(mut server, frame, now, .view_only)!
	defer { stalled.close() }
	send_bytes(stalled.fd, [u8(3), 0, 0, 0, 0, 0, 2, 128, 1, 224])!
	// Without a reader, a full-size frame fills Vinix's Unix socket buffer.
	for _ in 0 .. 12 { server.tick(frame, false, now) }
	if server.phase() != .sharing || server.input_events() != C.POLLOUT {
		return error('write-stall peer did not block a pending frame')
	}
	server.tick(frame, false, now + 9999)
	if server.phase() != .sharing { return error('write-stall deadline fired early') }
	server.tick(frame, false, now + 10_000)
	if server.phase() != .off || server.input_fd() != -1 || server.take_stop_reason() != .write_stalled
		|| server.take_stop_reason() != .unspecified {
		return error('expired outgoing write did not report exactly one stall stop')
	}
	server.invite(now + 10_001)!
	mut fresh := windowfb.connect(socket_path)!
	defer { fresh.close() }
	server.tick(frame, false, now + 10_002)
	if server.phase() != .consent || readable(fresh.fd, 0) || !server.approve(frame, now + 10_003) {
		return error('write stall did not allow a fresh locally approved viewer')
	}
	server.tick(frame, false, now + 10_004)
	if read_bytes(fresh.fd, version.len)!.bytestr() != version {
		return error('fresh viewer after write stall did not receive RFB version')
	}
	server.stop()
}

fn session_test(ready_pipe int) ! {
	os.write_file('/proc/self/loginuid', '${session_uid}\n')!
	os.write_file('/proc/sys/kernel/seat_session', os.read_file('/proc/self/sessionid')!)!
	if C.setgid(session_uid) != 0 || C.setuid(session_uid) != 0 || C.geteuid() != session_uid {
		return error('fixture could not enter the ordinary desktop account')
	}
	os.setenv('VINIX_SESSION_RUNTIME', runtime_base, true)
	mut server := remoteshare.Server{}
	defer { server.stop() }
	server.invite(100)!
	if C.write(ready_pipe, c'1', 1) != 1 { return error('cannot signal ready') }
	if !readable(server.input_fd(), 3000) { return error('foreign viewer did not arrive') }
	server.tick(remoteshare.Frame{}, false, 110)
	if server.phase() != .waiting || server.take_handshake_completed() {
		return error('foreign UID reached the consent prompt or completed a handshake')
	}
	pixels := [u32(0x123456), 0]!
	frame := remoteshare.Frame{ pixels: unsafe { &pixels[0] }, width: 1, height: 1, stride: 1 }
	pending_consent_test(mut server, frame)!
	server.invite(125)!

	mut viewer := windowfb.connect(socket_path)!
	defer { viewer.close() }
	server.tick(frame, false, 126)
	if server.phase() != .consent || os.exists(socket_path) {
		return error('same-account viewer did not receive its one-shot consent prompt')
	}
	if readable(viewer.fd, 0) { return error('viewer received data before consent') }
	if !server.approve_with_access(frame, 130, .control) || server.control_revoked() {
		return error('local control approval failed')
	}
	server.tick(frame, true, 140)
	if read_bytes(viewer.fd, version.len)!.bytestr() != version {
		return error('server version mismatch')
	}
	send_bytes(viewer.fd, version.bytes())!
	server.tick(frame, false, 150)
	server.tick(frame, false, 160)
	if read_bytes(viewer.fd, 2)! != [u8(1), 1] { return error('RFB security offer mismatch') }
	send_bytes(viewer.fd, [u8(1)])!
	server.tick(frame, false, 170)
	server.tick(frame, false, 180)
	if read_bytes(viewer.fd, 4)! != [u8(0), 0, 0, 0] { return error('RFB authorization failed') }
	send_bytes(viewer.fd, [u8(1)])!
	server.tick(frame, false, 190)
	if server.take_handshake_completed() { return error('queued ServerInit was reported complete') }
	server.tick(frame, false, 200)
	init := read_bytes(viewer.fd, 44)!
	if init[..4] != [u8(0), 1, 0, 1] || init[24..].bytestr() != 'Vinix Screen Sharing' {
		return error('RFB initialization failed')
	}
	if !server.take_handshake_completed() || server.take_handshake_completed() {
		return error('ServerInit did not report one completed handshake')
	}
	send_bytes(viewer.fd, [u8(3), 0, 0, 0, 0, 0, 0, 1, 0, 1])!
	server.tick(frame, true, 210)
	if read_bytes(viewer.fd, 20)![16..] != [u8(0x56), 0x34, 0x12, 0] {
		return error('shared pixels differ from the composed frame')
	}
	send_bytes(viewer.fd, [u8(4), 1, 0, 0, 0, 0, 0, 97, 5, 1, 0, 0, 0, 0])!
	server.tick(frame, false, 220)
	key := server.take_input() or { return error('approved keyboard input was dropped') }
	click := server.take_input() or { return error('approved pointer input was dropped') }
	if key != remoteshare.InputEvent{ kind: .key, key: 97, down: true }
		|| click != remoteshare.InputEvent{ kind: .pointer, buttons: 1 } {
		return error('approved input differs from the RFB messages')
	}
	server.revoke_control()
	send_bytes(viewer.fd, [u8(4), 1, 0, 0, 0, 0, 0, 98])!
	server.tick(frame, false, 230)
	if server.input_pending() || server.controlling() || !server.control_revoked() {
		return error('revoking control failed to preserve view-only sharing')
	}
	clipboard_test(mut server, viewer.fd, frame)!
	unicode_clipboard_test(mut server, viewer.fd, frame)!
	transfer_expiry_test(mut server, frame)!
	audio_test(mut server, ready_pipe, frame)!
	resized := remoteshare.Frame{ ...frame, height: 2 }
	server.tick(resized, true, sessionipc.monotonic_millis())
	if server.phase() != .off || server.take_stop_reason() != .framebuffer_resized
		|| server.take_stop_reason() != .unspecified {
		return error('approved resize did not report exactly one stop')
	}
	expect_eof(viewer.fd)!
	server.invite(1000)!
	mut partial := windowfb.connect(socket_path)!
	defer { partial.close() }
	server.tick(resized, false, 1001)
	if !server.approve(resized, 1002) || server.control_revoked() {
		return error('view-only approval failed or retained revocation from the previous share')
	}
	server.tick(resized, false, 1003)
	if read_bytes(partial.fd, version.len)!.bytestr() != version {
		return error('partial handshake server version mismatch')
	}
	send_bytes(partial.fd, 'RFB 0'.bytes())!
	server.tick(resized, false, 1004)
	server.tick(resized, false, 11_002)
	if server.phase() != .off || server.take_handshake_completed()
		|| server.take_stop_reason() != .handshake_timed_out || server.take_stop_reason() != .unspecified {
		return error('expired partial handshake did not report exactly one timeout stop')
	}
	expect_eof(partial.fd)!
	server.invite(11_003)!
	mut invalid := windowfb.connect(socket_path)!
	defer { invalid.close() }
	server.tick(resized, false, 11_004)
	if !server.approve(resized, 11_005) { return error('fresh approval failed') }
	server.tick(remoteshare.Frame{ ...frame, stride: 0 }, true, 11_006)
	if server.phase() != .off || server.take_stop_reason() != .unspecified {
		return error('invalid framebuffer was attributed to a resize')
	}
	expect_eof(invalid.fd)!
	server.invite(11_007)!
	mut incompatible := windowfb.connect(socket_path)!
	defer { incompatible.close() }
	server.tick(resized, false, 11_008)
	if !server.approve(resized, 11_009) { return error('fresh approval failed') }
	server.tick(resized, false, 11_010)
	if read_bytes(incompatible.fd, version.len)!.bytestr() != version {
		return error('incompatible viewer did not receive the approved handshake')
	}
	send_bytes(incompatible.fd, 'RFB 003.007\n'.bytes())!
	server.tick(resized, false, 11_011)
	if server.phase() != .off || server.take_handshake_completed()
		|| server.take_stop_reason() != .protocol_rejected || server.take_stop_reason() != .unspecified {
		return error('incompatible protocol did not report exactly one approved rejection')
	}
	expect_eof(incompatible.fd)!
	desktop_stop_test(mut server, resized)!
	write_stall_test(mut server)!
	control_expiry_test(mut server, frame)!
	timed_view_expiry_test(mut server, frame, .approved)!
	timed_view_expiry_test(mut server, frame, .limited)!
	timed_view_expiry_test(mut server, frame, .shortened)!
	invitation_countdown_test(mut server, frame)!
	video_pause_test(mut server, frame)!
	private_picker_frame_test(mut server, frame)!
	cancel_all_transfers_test(mut server, frame)!
	partial_video_pause_test(mut server)!
}

fn guest() ! {
	os.mkdir(runtime_base)!
	os.chown(runtime_base, session_uid, session_uid)!
	os.chmod(runtime_base, 0o700)!
	mut pipe := os.pipe()!
	defer { pipe.close() }
	child := C.fork()
	if child < 0 { return error('cannot fork ordinary account fixture') }
	if child == 0 {
		session_test(pipe.write_fd) or {
			report('HWTEST FAIL screen-sharing ${err.msg()}')
			C._exit(1)
		}
		C._exit(0)
	}
	if !readable(pipe.read_fd, 3000) {
		return error('ordinary account listener did not become ready')
	}
	// UID 0 can reach the test socket despite its pathname mode. The Unix
	// credential gate must still refuse this different account.
	mut foreign := windowfb.connect(socket_path)!
	defer { foreign.close() }
	expect_eof(foreign.fd)!
	// Consume the invitation signal and wait for the separately armed clip.
	mut stage := u8(0)
	if C.read(pipe.read_fd, &stage, 1) != 1 || stage != `1` || !readable(pipe.read_fd, 3000)
		|| C.read(pipe.read_fd, &stage, 1) != 1 || stage != `2` {
		return error('ordinary account did not arm the audio endpoint')
	}
	mut foreign_audio := windowfb.connect(audio_path)!
	defer { foreign_audio.close() }
	expect_eof(foreign_audio.fd)!
	mut status := i32(0)
	if C.waitpid(child, &status, 0) != child || status != 0 {
		return error('ordinary-account sharing test failed')
	}
	report('HWTEST STEP screen-sharing pending viewer EOF woke consent')
	report('HWTEST STEP screen-sharing handshake completed once after ServerInit')
	report('HWTEST STEP screen-sharing approved framebuffer resize closed one grant and allowed a fresh viewer')
	report('HWTEST STEP screen-sharing recorded distinct approved handshake and write deadlines')
	report('HWTEST STEP screen-sharing recorded one approved protocol rejection')
	report('HWTEST STEP screen-sharing retained approved session end and display handoff stops')
	report('HWTEST STEP screen-sharing control expired with video still active')
	report('HWTEST STEP screen-sharing timed view expired and revoked transfers')
	report('HWTEST STEP screen-sharing limited an active view once and expired the same connection')
	report('HWTEST STEP screen-sharing shortened a timed view to five minutes and revoked transfers at the new deadline')
	report('HWTEST STEP screen-sharing local countdown matched both grant deadlines')
	report('HWTEST STEP screen-sharing countdown matched invitation and consent deadlines')
	report('HWTEST STEP screen-sharing paused video, preserved independent consent, and closed a partial frame')
	report('HWTEST STEP screen-sharing withheld private pixels and preserved manual video pause')
	report('HWTEST STEP screen-sharing canceled all transfers and kept the timed viewer')
	report('HWTEST STEP screen-sharing clipboard send canceled')
	report('HWTEST STEP screen-sharing clipboard receive canceled and discarded')
	report('HWTEST STEP screen-sharing clipboard writes completed once')
	report('HWTEST STEP screen-sharing approved clipboard and file transfers expired')
	report('HWTEST STEP screen-sharing approved incomplete audio expired')
	report('HWTEST STEP screen-sharing audio played and revoked')
}

fn main() {
	report('HWTEST START screen-sharing')
	guest() or {
		report('HWTEST FAIL screen-sharing ${err.msg()}')
		C.reboot(0x4321fedc)
		return
	}
	report('HWTEST PASS screen-sharing')
	C.reboot(0x4321fedc)
}
