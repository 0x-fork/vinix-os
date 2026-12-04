// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import compress.zlib
import encoding.binary
import hwhost
import io
import net
import os
import qmpclient
import time
import x.json2

const screen_width = 1024
const screen_height = 768
const guest_ssh_port = 22242
const audio_frames = 12_000
const lock_clip_frames = 96_000
const lock_prefix_frames = 72_000
const approved_level = 7_000
const denied_level = 13_000
const lock_prefix_level = 9_000
const lock_tail_level = 16_000
const login_marker = 'GRAPHICAL SSH wait for login'
const outgoing_payload = '\x00graphical outgoing file\xff\r\n'
const outgoing_picker_marker = 'GRAPHICAL SSH outgoing picker ready at row '
const five_minute_view = 5 * time.minute

enum ViewerCheck {
	none_
	audio
	audio_failure
	clipboard
	clipboard_send
	control_takeback
	file
	file_send
	reinvite
	pause
	pause_clipboard
	limit_view
	expire_view
}

fn wait_marker(mut child os.Process, state string, marker string) ! {
	// UEFI, initramfs decompression and both SSH logins can take minutes on
	// an emulated x86-64 CPU before the guest starts its greeter.
	timeout := if marker == login_marker { 240 * time.second } else { 55 * time.second }
	deadline := time.sys_mono_now() + timeout
	for child.is_alive() && !hwhost.interrupted() && time.sys_mono_now() < deadline {
		serial := os.read_file(state + '/boot/serial.log') or { '' }
		if serial.contains('HWTEST FAIL ') {
			return error(serial.all_after_last('HWTEST FAIL ').trim_space())
		}
		if serial.contains(marker) { return }
		time.sleep(75 * time.millisecond)
	}
	return error('guest did not report ${marker}; see ${state}/boot/serial.log')
}

fn key(mut monitor qmpclient.Monitor, names []string) ! {
	codes := names.map(json2.Any({
		'type': json2.Any('qcode')
		'data': json2.Any(it)
	}))
	monitor.command('send-key', {
		'keys':      json2.Any(codes)
		'hold-time': json2.Any(90)
	})!
	time.sleep(200 * time.millisecond)
}

fn move_pointer(mut monitor qmpclient.Monitor, x int, y int) ! {
	monitor.command('input-send-event', {
		'events': json2.Any([
			json2.Any({
				'type': json2.Any('abs')
				'data': json2.Any({
					'axis':  json2.Any('x')
					'value': json2.Any(x * 32767 / screen_width)
				})
			}),
			json2.Any({
				'type': json2.Any('abs')
				'data': json2.Any({
					'axis':  json2.Any('y')
					'value': json2.Any(y * 32767 / screen_height)
				})
			}),
		])
	})!
	time.sleep(350 * time.millisecond)
}

fn set_pointer_button(mut monitor qmpclient.Monitor, down bool) ! {
	monitor.command('input-send-event', {
		'events': json2.Any([json2.Any({
			'type': json2.Any('btn')
			'data': json2.Any({
				'down':   json2.Any(down)
				'button': json2.Any('left')
			})
		})])
	})!
	time.sleep(350 * time.millisecond)
}

fn click(mut monitor qmpclient.Monitor, x int, y int) ! {
	move_pointer(mut monitor, x, y)!
	set_pointer_button(mut monitor, true)!
	set_pointer_button(mut monitor, false)!
}

fn shot(mut monitor qmpclient.Monitor, state string, name string) !hwhost.Picture {
	path := state + '/' + name + '.ppm'
	monitor.command('screendump', {
		'filename': json2.Any(path)
	})!
	return hwhost.read_picture(os.read_bytes(path)!)!
}

enum Greeter {
	manual
	picker
}

fn greeter(mut monitor qmpclient.Monitor, state string, name string) !Greeter {
	deadline := time.sys_mono_now() + 12 * time.second
	for !hwhost.interrupted() && time.sys_mono_now() < deadline {
		picture := shot(mut monitor, state, name)!
		if picture.width == screen_width && picture.height == screen_height {
			offset := (300 * picture.width + 100) * 3
			// The login panel's blue backdrop is outside any window or text.
			if picture.pixels[offset..offset + 3] == [u8(0x17), 0x22, 0x35] { return .manual }
			if picture.pixels[300..303] == [u8(0x29), 0x3d, 0x5a] { return .picker }
		}
		time.sleep(350 * time.millisecond)
	}
	return error('greeter did not paint at ${name}')
}

fn invite_graphical_viewer(mut monitor qmpclient.Monitor, state string, picture string) ! {
	// Default 1024×768 desktop: the hidden icons arrow, Capture, Screen
	// sharing, then Invite. Only the local tablet touches these buttons.
	click(mut monitor, 842, 752)!
	click(mut monitor, 832, 687)!
	click(mut monitor, 842, 706)!
	shot(mut monitor, state, picture)!
	click(mut monitor, 842, 702)!
}

fn drive(mut monitor qmpclient.Monitor, mut child os.Process, state string, viewer string, ssh_port u16, check ViewerCheck) ! {
	wait_marker(mut child, state, login_marker)!
	login := greeter(mut monitor, state, '01-greeter')!
	// The test creates the session owner first. The picker focuses that
	// account's password field, while the older greeter starts with its name.
	credentials := if login == .picker { ['localtestpass'] } else { ['share-owner', 'localtestpass'] }
	for credential in credentials {
		for letter in credential.bytes() {
			key(mut monitor, [if letter == `-` { 'minus' } else { [letter].bytestr() }])!
		}
		key(mut monitor, [if credential == 'share-owner' { 'tab' } else { 'ret' }])!
	}
	wait_marker(mut child, state, 'GRAPHICAL SSH ordinary desktop ready')!
	time.sleep(700 * time.millisecond)
	if check == .control_takeback { prepare_control_calculator(mut monitor, state)! }
	invite_graphical_viewer(mut monitor, state, '02-invitation')!
	if viewer != '' || check != .none_ {
		external_viewer(mut monitor, mut child, state, viewer, ssh_port, check)!
		greeter(mut monitor, state, '05-locked')!
		return
	}
	wait_marker(mut child, state, 'GRAPHICAL SSH viewer waiting for local consent')!
	time.sleep(600 * time.millisecond)
	shot(mut monitor, state, '03-local-consent')!
	click(mut monitor, 792, 630)!
	wait_marker(mut child, state, 'GRAPHICAL SSH real framebuffer received')!
	shot(mut monitor, state, '04-live-sharing')!
	key(mut monitor, ['meta_l', 'l'])!
	wait_marker(mut child, state, 'GRAPHICAL SSH lock retired the active seat and viewer')!
	wait_marker(mut child, state, 'HWTEST PASS screen-sharing-ssh')!
	greeter(mut monitor, state, '05-locked')!
}

fn local_port() !u16 {
	mut listener := net.listen_tcp(.ip, '127.0.0.1:0', net.ListenOptions{})!
	defer { listener.close() or {} }
	address := listener.addr()!
	return address.port()
}

fn stage_viewer_credentials(state string, stage string, port u16, second_account bool) ! {
	mut names := ['host', 'viewer']
	if second_account { names << 'other' }
	for name in names {
		hwhost.run_tool(['ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-f',
			state + '/fixture-' + name], {}, state + '/keygen.log', 10)!
	}
	os.cp(state + '/fixture-host', stage + '/root/graphical-host-key')!
	os.cp(state + '/fixture-host.pub', stage + '/root/graphical-host-key.pub')!
	os.cp(state + '/fixture-viewer.pub', stage + '/root/graphical-viewer-key.pub')!
	if second_account {
		os.cp(state + '/fixture-other.pub', stage + '/root/graphical-other-key.pub')!
	}
	os.chmod(stage + '/root/graphical-host-key', 0o600)!
	public_key := os.read_file(state + '/fixture-host.pub')!.trim_space()
	os.write_file(state + '/known_hosts', '[127.0.0.1]:${port} ${public_key}\n')!
}

fn start_viewer(executable string, port u16, state string) !hwhost.Child {
	previous := os.getwd()
	os.chdir(state)!
	defer { os.chdir(previous) or {} }
	return hwhost.start_child([executable, '-encodings', 'raw', '127.0.0.1:${port}'], {},
		state + '/viewer.log')
}

fn viewer_frame(mut viewer hwhost.Child, state string) !hwhost.Picture {
	deadline := time.sys_mono_now() + 3 * time.second
	for !viewer.poll() && !hwhost.interrupted() && time.sys_mono_now() < deadline {
		if data := os.read_bytes(state + '/framebuffer.ppm') {
			picture := hwhost.read_picture(data) or {
				time.sleep(30 * time.millisecond)
				continue
			}
			return picture
		}
		time.sleep(30 * time.millisecond)
	}
	return error('third-party viewer did not capture the desktop; see ${state}/viewer.log')
}

fn count_matching_pixels(remote hwhost.Picture, local hwhost.Picture) !int {
	if remote.width != 640 || remote.height != 480 || remote.lit == 0
		|| local.width != screen_width || local.height != screen_height {
		return error('unexpected framebuffer geometry or blank output')
	}
	mut matches := 0
	for y in 0 .. remote.height {
		source_y := y * local.height / remote.height
		for x in 0 .. remote.width {
			local_at := (source_y * local.width + x * local.width / remote.width) * 3
			remote_at := (y * remote.width + x) * 3
			if remote.pixels[remote_at..remote_at + 3] == local.pixels[local_at..local_at + 3] {
				matches++
			}
		}
	}
	if matches * 100 < remote.width * remote.height * 95 {
		return error('only ${matches} viewer pixels matched the local desktop')
	}
	return matches
}

fn start_ssh_forward(state string, port u16, key_name string, user string, forward string, ready string, log_path string) !hwhost.Child {
	mut tunnel := hwhost.start_child(['ssh', '-F', '/dev/null', '-n', '-v', '-N',
		'-o', 'BatchMode=yes', '-o', 'ConnectTimeout=15', '-o', 'ExitOnForwardFailure=yes',
		'-o', 'StrictHostKeyChecking=yes', '-o', 'GlobalKnownHostsFile=/dev/null',
		'-o', 'UserKnownHostsFile=${state}/known_hosts', '-o', 'IdentitiesOnly=yes',
		'-o', 'IdentityAgent=none', '-p', port.str(), '-i', '${state}/fixture-${key_name}',
		'-L', forward, '${user}@127.0.0.1'], {}, log_path)!
	// Give the guest's authenticated forwarding setup time to finish under TCG.
	deadline := time.sys_mono_now() + 25 * time.second
	for !tunnel.poll() && !hwhost.interrupted() && time.sys_mono_now() < deadline {
		log := os.read_file(log_path) or { '' }
		if log.contains('Authenticated to ') && log.contains(ready) { return tunnel }
		time.sleep(20 * time.millisecond)
	}
	tunnel.stop()
	return error('host SSH did not establish forwarding; see ${log_path}')
}

fn write_audio_clip(path string, frames int, prefix int, prefix_level int, tail_level int) ! {
	mut pcm := []u8{len: frames * 4}
	for frame in 0 .. frames {
		level := if frame < prefix { prefix_level } else { tail_level }
		sample := u16(if frame / 60 % 2 == 0 { level } else { -level })
		for channel in 0 .. 2 {
			offset := frame * 4 + channel * 2
			pcm[offset] = u8(sample)
			pcm[offset + 1] = u8(sample >> 8)
		}
	}
	os.write_file_array(path, pcm)!
}

fn transfer_command(socket string, endpoint string, source string) []string {
	return ['curl', '-q', '--fail', '--silent', '--http1.0', '--max-time', '5',
		'--noproxy', '*', '--unix-socket', socket, '--header', 'Expect:', '--data-binary',
		'@' + source, '--output', '/dev/null', '--write-out', '%{http_code}\n',
		'http://localhost/' + endpoint]
}

fn post_transfer(socket string, endpoint string, source string, log string) ! {
	hwhost.run_tool(transfer_command(socket, endpoint, source), {}, log, 7)!
}

fn download_file_command(socket string, output string) []string {
	return ['curl', '-q', '--fail', '--silent', '--http1.0', '--max-time', '5',
		'--remove-on-error', '--noproxy', '*', '--unix-socket', socket, '--output', output,
		'--write-out', '%{http_code} %{size_download}\n', 'http://localhost/file']
}

fn wait_audio_before_lock(mut upload hwhost.Child, state string) !int {
	deadline := time.sys_mono_now() + 3 * time.second
	for !upload.poll() && !hwhost.interrupted() && time.sys_mono_now() < deadline {
		data := os.read_bytes(state + '/viewer.wav') or { return err }
		if recording := hwhost.read_recording(data) {
			audible := recording.frames_at(lock_prefix_level)
			if audible >= 256 {
				if audible > lock_prefix_frames / 2 || recording.frames_at(lock_tail_level) != 0 {
					return error('too much of the clip played before the local lock')
				}
				if !upload.poll() { return audible }
				break
			}
		}
		time.sleep(10 * time.millisecond)
	}
	return error('did not observe the new clip playing before the upload ended')
}

fn transfer_refused(state string, name string, endpoint string, source string, socket string, remote_socket string, ssh_log string, reason string) ! {
	expect_transfer_refusal(state, name, transfer_command(socket, endpoint, source), remote_socket,
		ssh_log, reason, '000')!
}

fn expect_transfer_refusal(state string, name string, command []string, remote_socket string, ssh_log string, reason string, response string) ! {
	serial := '${state}/boot/serial.log'
	serial_before := os.read_file(serial)!.len
	ssh_before := os.read_file(ssh_log)!.len
	log := '${state}/${name}.log'
	hwhost.run_tool(command, {}, log, 7) or {
		ssh := os.read_file(ssh_log)!
		guest := os.read_file(serial)!
		// OpenSSH reports only a generic stream-local connect failure to the
		// client. Its guest log identifies the actual socket and errno.
		if os.read_file(log)!.trim_space() == response
			&& ssh[ssh_before..].contains('open failed: connect failed:')
			&& guest[serial_before..].contains('connect to ${remote_socket} port -2 failed: ${reason}') {
			return
		}
		return error('${name}: expected SSH to reject the channel with ${reason}; see ${ssh_log} and ${log}')
	}
	return error('${name}: denied transfer reached ${remote_socket}')
}

fn external_audio(mut monitor qmpclient.Monitor, mut child os.Process, state string, port u16, remote_socket string) ! {
	owner_socket := '${state}/audio-owner.sock'
	other_socket := '${state}/audio-other.sock'
	owner_log := '${state}/audio-owner-ssh.log'
	other_log := '${state}/audio-other-ssh.log'
	audio_socket := remote_socket + '-audio'
	mut owner := start_ssh_forward(state, port, 'viewer', 'share-owner', '${owner_socket}:${audio_socket}',
		'Local forwarding listening on path ${owner_socket}', owner_log)!
	defer { owner.stop() }
	mut other := start_ssh_forward(state, port, 'other', 'share-other', '${other_socket}:${audio_socket}',
		'Local forwarding listening on path ${other_socket}', other_log)!
	defer { other.stop() }
	approved_clip := '${state}/approved.pcm'
	denied_clip := '${state}/denied.pcm'
	write_audio_clip(approved_clip, audio_frames, audio_frames, approved_level, approved_level)!
	write_audio_clip(denied_clip, audio_frames, audio_frames, denied_level, denied_level)!
	transfer_refused(state, 'audio-before-consent', 'audio', denied_clip, owner_socket, audio_socket, owner_log, 'No such file or directory')!
	// Open the red share badge and click the audio button above Stop sharing.
	click(mut monitor, 792, 752)!
	shot(mut monitor, state, '04a-audio-panel')!
	click(mut monitor, 792, 666)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local audio consent opened')!
	shot(mut monitor, state, '04b-audio-consent')!
	transfer_refused(state, 'audio-wrong-uid', 'audio', denied_clip, other_socket, audio_socket, other_log, 'Permission denied')!
	approved_log := '${state}/audio-approved.log'
	post_transfer(owner_socket, 'audio', approved_clip, approved_log)!
	if os.read_file(approved_log)!.trim_space() != '204' {
		return error('audio upload did not return HTTP 204 after playback')
	}
	wait_marker(mut child, state, 'GRAPHICAL SSH one-shot audio socket consumed')!
	transfer_refused(state, 'audio-replayed', 'audio', denied_clip, owner_socket, audio_socket, owner_log, 'No such file or directory')!
	click(mut monitor, 792, 666)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local audio consent opened again')!
	lock_clip := '${state}/lock-canceled.pcm'
	write_audio_clip(lock_clip, lock_clip_frames, lock_prefix_frames, lock_prefix_level, lock_tail_level)!
	interrupted_log := '${state}/audio-interrupted.log'
	mut interrupted := hwhost.start_child(transfer_command(owner_socket, 'audio', lock_clip),
		{}, interrupted_log)!
	defer { interrupted.stop() }
	audible := wait_audio_before_lock(mut interrupted, state)!
	key(mut monitor, ['meta_l', 'l'])!
	wait_marker(mut child, state, 'GRAPHICAL SSH lock retired outstanding audio consent')!
	wait_marker(mut child, state, 'GRAPHICAL SSH completed clip recorded once and locked clip omitted')!
	deadline := time.sys_mono_now() + 2 * time.second
	for !interrupted.poll() && !hwhost.interrupted() && time.sys_mono_now() < deadline {
		time.sleep(10 * time.millisecond)
	}
	// Curl code 52 means EOF without a response. Its five-second deadline
	// cannot substitute for revocation, and HTTP 204 means playback completed.
	if !interrupted.poll() || interrupted.exit_code() != 52
		|| os.read_file(interrupted_log)!.trim_space() != '000' {
		return error('locking did not close the in-flight audio upload without success')
	}
	transfer_refused(state, 'audio-after-lock', 'audio', denied_clip, owner_socket, audio_socket, owner_log, 'No such file or directory')!
	if owner.poll() || other.poll() {
		return error('SSH audio forwarding disconnected during the lock check')
	}
	os.write_file('${state}/host-audio-check.log', 'Owner upload rejected before local consent\nWrong UID rejected while consent was active\nOwner received HTTP 204 after playback\nReplay rejected after one-shot consent\nLocal lock interrupted an active clip after observing ${audible} of its frames, returned EOF without success, and kept SSH connected\n')!
}

fn drive_audio_failure(mut monitor qmpclient.Monitor, mut child os.Process, mut viewer net.TcpConn, state string, port u16, remote_socket string) !string {
	wait_marker(mut child, state, 'GRAPHICAL SSH OSS playback device busy')!
	request_desktop_picture(mut viewer)!
	before := read_desktop_picture(mut viewer, state + '/audio-rfb-before.ppm')!
	local_before := shot(mut monitor, state, '04-live-sharing')!
	first_matches := count_matching_pixels(before, local_before)!
	socket := '${state}/audio-owner.sock'
	ssh_log := '${state}/audio-owner-ssh.log'
	audio_socket := remote_socket + '-audio'
	mut tunnel := start_ssh_forward(state, port, 'viewer', 'share-owner', '${socket}:${audio_socket}',
		'Local forwarding listening on path ${socket}', ssh_log)!
	defer { tunnel.stop() }
	clip := '${state}/unplayable.pcm'
	write_audio_clip(clip, audio_frames, audio_frames, approved_level, approved_level)!
	transfer_refused(state, 'audio-before-consent', 'audio', clip, socket, audio_socket, ssh_log, 'No such file or directory')!
	click(mut monitor, 792, 752)!
	shot(mut monitor, state, '04a-audio-panel')!
	// The viewing limit button sits between the audio control and the bottom row.
	click(mut monitor, 792, 630)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local audio consent opened')!
	shot(mut monitor, state, '04b-audio-consent')!
	upload_log := '${state}/audio-failed.log'
	mut upload := hwhost.start_child(transfer_command(socket, 'audio', clip), {}, upload_log)!
	defer { upload.stop() }
	deadline := time.sys_mono_now() + 6 * time.second
	for !upload.poll() && !hwhost.interrupted() && time.sys_mono_now() < deadline {
		time.sleep(10 * time.millisecond)
	}
	// Curl code 52 means the endpoint closed the accepted request without a response.
	if !upload.poll() || upload.exit_code() != 52 || os.read_file(upload_log)!.trim_space() != '000' {
		return error('the approved clip did not receive EOF without HTTP success')
	}
	wait_marker(mut child, state, 'GRAPHICAL SSH playback failure recorded with active seat')!
	transfer_refused(state, 'audio-replayed', 'audio', clip, socket, audio_socket, ssh_log, 'No such file or directory')!
	request_desktop_picture(mut viewer)!
	after := read_desktop_picture(mut viewer, state + '/audio-rfb-after.ppm')!
	local_after := shot(mut monitor, state, '04c-audio-failed')!
	last_matches := count_matching_pixels(after, local_after)!
	changed := count_updated_pixels(before, local_before, after, local_after)
	if changed < 256 { return error('only ${changed} changed desktop pixels reached the viewer after audio failed') }
	if tunnel.poll() { return error('SSH audio forwarding disconnected during playback failure') }
	os.write_file('${state}/host-audio-check.log', 'Owner upload rejected before local consent\nApproved PCM received EOF with curl exit 52 and no HTTP response\nOne-shot replay rejected while SSH stayed connected\n')!
	key(mut monitor, ['meta_l', 'l'])!
	return 'Before the upload ${first_matches} viewer pixels matched the local desktop\nAfter playback failed ${last_matches} pixels matched on the same RFB connection, including ${changed} changed pixels\n'
}

fn shot_ready_file(mut monitor qmpclient.Monitor, state string, name string) ! {
	deadline := time.sys_mono_now() + 5 * time.second
	for !hwhost.interrupted() && time.sys_mono_now() < deadline {
		picture := shot(mut monitor, state, name)!
		if picture.width == screen_width && picture.height == screen_height {
			// The ready phase adds Save received file and moves Offer a file up.
			// Sample both button backgrounds away from the labels and cursor.
			offer := (528 * picture.width + 670) * 3
			save := (565 * picture.width + 670) * 3
			background := [u8(0xe7), 0xed, 0xf6]
			if picture.pixels[offer..offer + 3] == background
				&& picture.pixels[save..save + 3] == background { return }
		}
		time.sleep(150 * time.millisecond)
	}
	return error('desktop did not paint the pending file controls at ${name}')
}

fn external_file(mut monitor qmpclient.Monitor, mut child os.Process, state string, port u16, remote_socket string) ! {
	owner_socket := '${state}/file-owner.sock'
	other_socket := '${state}/file-other.sock'
	owner_log := '${state}/file-owner-ssh.log'
	other_log := '${state}/file-other-ssh.log'
	upload_socket := remote_socket + '-upload'
	mut owner := start_ssh_forward(state, port, 'viewer', 'share-owner', '${owner_socket}:${upload_socket}',
		'Local forwarding listening on path ${owner_socket}', owner_log)!
	defer { owner.stop() }
	mut other := start_ssh_forward(state, port, 'other', 'share-other', '${other_socket}:${upload_socket}',
		'Local forwarding listening on path ${other_socket}', other_log)!
	defer { other.stop() }
	approved := '${state}/approved.bin'
	pending := '${state}/pending.bin'
	os.write_file(approved, '\x00graphical transfer\xff\n')!
	os.write_file(pending, 'second upload awaiting a local save\x00')!
	transfer_refused(state, 'file-before-consent', 'file', pending, owner_socket, upload_socket, owner_log, 'No such file or directory')!
	// The flyout is bottom-aligned. Its status and cancel rows move the
	// receive and save buttons as the upload advances through its phases.
	click(mut monitor, 792, 752)!
	shot(mut monitor, state, '04a-file-panel')!
	click(mut monitor, 792, 630)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local file consent opened')!
	shot(mut monitor, state, '04b-file-consent')!
	transfer_refused(state, 'file-wrong-uid', 'file', pending, other_socket, upload_socket, other_log, 'Permission denied')!
	accepted := '${state}/file-approved.log'
	post_transfer(owner_socket, 'file', approved, accepted)!
	if os.read_file(accepted)!.trim_space() != '204' {
		return error('file upload did not return HTTP 204')
	}
	wait_marker(mut child, state, 'GRAPHICAL SSH file socket consumed with no local save')!
	transfer_refused(state, 'file-replayed', 'file', pending, owner_socket, upload_socket, owner_log, 'No such file or directory')!
	shot_ready_file(mut monitor, state, '04c-file-awaiting-save')!
	click(mut monitor, 792, 564)!
	shot(mut monitor, state, '04d-file-picker')!
	for code in ['o', 'l', 'd', 'ret'] {
		key(mut monitor, [code])!
	}
	shot(mut monitor, state, '04e-file-occupied')!
	for code in ['backspace', 'backspace', 'backspace', 'n', 'e', 'w', 'ret'] {
		key(mut monitor, [code])!
	}
	wait_marker(mut child, state, 'GRAPHICAL SSH local picker preserved the existing file and saved exact owner-only bytes')!
	shot(mut monitor, state, '04f-file-saved')!
	click(mut monitor, 792, 600)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local file consent opened again')!
	second := '${state}/file-second.log'
	post_transfer(owner_socket, 'file', pending, second)!
	if os.read_file(second)!.trim_space() != '204' {
		return error('second file upload did not return HTTP 204')
	}
	wait_marker(mut child, state, 'GRAPHICAL SSH second upload awaiting a local save')!
	shot_ready_file(mut monitor, state, '04g-file-pending-lock')!
	key(mut monitor, ['meta_l', 'l'])!
	wait_marker(mut child, state, 'GRAPHICAL SSH lock retired the share with the second upload unsaved')!
	transfer_refused(state, 'file-after-lock', 'file', pending, owner_socket, upload_socket, owner_log, 'No such file or directory')!
	if owner.poll() || other.poll() {
		return error('SSH file forwarding disconnected during the lock check')
	}
	os.write_file('${state}/host-file-check.log', 'Owner upload rejected before local consent\nWrong UID rejected while consent was active\nOne-shot upload accepted with HTTP 204 and replay refused\nLocal picker preserved the existing file and saved exact owner-only bytes\nLocal lock retired the pending upload while SSH stayed connected\n')!
}

fn select_outgoing_picker_file(mut monitor qmpclient.Monitor, row int) ! {
	for _ in 0 .. row / 9 { click(mut monitor, 300, 510)! }
	click(mut monitor, 500, 184 + row % 9 * 30)!
}

fn drive_file_send(mut monitor qmpclient.Monitor, mut child os.Process, mut viewer net.TcpConn, state string, port u16, remote_socket string) !string {
	wait_marker(mut child, state, outgoing_picker_marker)!
	serial := os.read_file(state + '/boot/serial.log')!
	row_text := serial.all_after_last(outgoing_picker_marker).all_before('\n').trim_space()
	row := row_text.int()
	if row < 0 || row >= 128 || row_text != row.str() { return error('invalid outgoing file picker row') }
	remote := remote_socket + '-file'
	owner_socket := state + '/send-owner.sock'
	other_socket := state + '/send-other.sock'
	owner_log := state + '/send-owner-ssh.log'
	other_log := state + '/send-other-ssh.log'
	mut owner := start_ssh_forward(state, port, 'viewer', 'share-owner', '${owner_socket}:${remote}',
		'Local forwarding listening on path ${owner_socket}', owner_log)!
	defer { owner.stop() }
	mut other := start_ssh_forward(state, port, 'other', 'share-other', '${other_socket}:${remote}',
		'Local forwarding listening on path ${other_socket}', other_log)!
	defer { other.stop() }
	missing := 'No such file or directory'
	owner_probe := download_file_command(owner_socket, '/dev/null')
	expect_transfer_refusal(state, 'send-before-consent', owner_probe, remote, owner_log, missing, '000 0')!
	request_desktop_picture(mut viewer)!
	before := read_desktop_picture(mut viewer, state + '/send-rfb-before.ppm')!
	local_before := shot(mut monitor, state, 'send-local-before')!
	first_matches := count_matching_pixels(before, local_before)!

	// Bottom-aligned panel: the completed status moves Offer a file up 30 px.
	// A live offer also adds the bulk cancellation button below it.
	click(mut monitor, 792, 752)!
	local_panel := shot(mut monitor, state, 'send-local-panel')!
	click(mut monitor, 792, 558)!
	picker := shot(mut monitor, state, 'send-picker')!
	if picture_region_changes(local_panel, picker, 140, 90, 650, 450)! < 1024 {
		return error('the outgoing file picker did not paint locally')
	}
	request_desktop_picture(mut viewer)!
	expect_quiet(mut viewer, 800 * time.millisecond, 'RFB sent a frame while the outgoing file picker was open')!
	select_outgoing_picker_file(mut monitor, row)!
	selected := shot(mut monitor, state, 'send-picker-selected')!
	selection_changes := picture_region_changes(picker, selected, 140, 90, 650, 450)!
	if selection_changes < 256 { return error('local file selection did not change the picker') }
	expect_transfer_refusal(state, 'send-before-picker-confirmation', owner_probe, remote, owner_log,
		missing, '000 0')!
	expect_quiet(mut viewer, 800 * time.millisecond, 'RFB sent a frame after the local file selection changed')!
	key(mut monitor, ['ret'])!
	wait_marker(mut child, state, 'GRAPHICAL SSH local outgoing file offer available')!
	// The request made while the picker was open must return the first public frame.
	resumed := read_desktop_picture(mut viewer, state + '/send-rfb-resumed.ppm')!
	offered := shot(mut monitor, state, 'send-local-offered')!
	resumed_matches := count_matching_pixels(resumed, offered)!
	if resumed_matches != resumed.width * resumed.height
		|| picture_region_changes(selected, offered, 140, 90, 650, 450)! < 1024 {
		return error('first frame after picker confirmation did not match the complete picker-free desktop')
	}
	expect_transfer_refusal(state, 'send-wrong-uid', download_file_command(other_socket, '/dev/null'),
		remote, other_log, 'Permission denied', '000 0')!
	output := state + '/send-received.bin'
	accepted := state + '/send-approved.log'
	hwhost.run_tool(download_file_command(owner_socket, output), {}, accepted, 7)!
	if os.read_file(accepted)!.trim_space() != '200 ${outgoing_payload.len}'
		|| os.read_file(output)! != outgoing_payload {
		return error('outgoing file did not return HTTP 200 with the exact selected bytes')
	}
	wait_marker(mut child, state, 'GRAPHICAL SSH outgoing file downloaded once')!
	expect_transfer_refusal(state, 'send-replayed', owner_probe, remote, owner_log, missing, '000 0')!

	click(mut monitor, 792, 528)!
	select_outgoing_picker_file(mut monitor, row)!
	key(mut monitor, ['ret'])!
	wait_marker(mut child, state, 'GRAPHICAL SSH second local outgoing file offer available')!
	shot(mut monitor, state, 'send-local-second-offer')!
	click(mut monitor, 792, 492)!
	wait_marker(mut child, state, 'GRAPHICAL SSH second outgoing file locally cancelled')!
	expect_transfer_refusal(state, 'send-after-cancel', owner_probe, remote, owner_log, missing, '000 0')!
	request_desktop_picture(mut viewer)!
	after := read_desktop_picture(mut viewer, state + '/send-rfb-after.ppm')!
	local_after := shot(mut monitor, state, 'send-local-cancelled')!
	last_matches := count_matching_pixels(after, local_after)!
	changed := count_updated_pixels(before, local_before, after, local_after)
	if changed < 256 { return error('only ${changed} changed pixels reached the viewer after file cancellation') }
	wait_marker(mut child, state, 'GRAPHICAL SSH outgoing picker lock watch armed')!
	// Cancelling clears the completed status, returning Offer a file to its original row.
	click(mut monitor, 792, 558)!
	lock_picker := shot(mut monitor, state, 'send-lock-picker')!
	if picture_region_changes(local_after, lock_picker, 140, 90, 650, 450)! < 1024 {
		return error('the outgoing file picker did not reopen before lock')
	}
	select_outgoing_picker_file(mut monitor, row)!
	lock_selected := shot(mut monitor, state, 'send-lock-picker-selected')!
	lock_changes := picture_region_changes(lock_picker, lock_selected, 140, 90, 650, 450)!
	if lock_changes < 256 { return error('the file selection did not change the picker before lock') }
	request_desktop_picture(mut viewer)!
	expect_transfer_refusal(state, 'send-lock-before-confirmation', owner_probe, remote, owner_log,
		missing, '000 0')!
	expect_quiet(mut viewer, 800 * time.millisecond,
		'RFB sent bytes with the selected file still unconfirmed before lock')!
	key(mut monitor, ['meta_l', 'l'])!
	wait_marker(mut child, state, 'GRAPHICAL SSH lock opened no file socket for the unconfirmed selection')!
	wait_marker(mut child, state, 'GRAPHICAL SSH lock retired the active seat and invitation')!
	expect_transfer_refusal(state, 'send-after-lock', owner_probe, remote, owner_log, missing, '000 0')!
	if owner.poll() || other.poll() { return error('file SSH forwarding disconnected during the lock check') }
	os.write_file(state + '/host-file-send-check.log', 'No download before opening or confirming the local picker\nWrong UID rejected while the first offer was active\nHTTP 200 returned exactly ${outgoing_payload.len} selected bytes\nNo download on replay, after cancellation, with a selected file still unconfirmed before lock, or after lock\nFile SSH tunnels stayed connected after lock\n')!
	return 'Before the first offer ${first_matches} viewer pixels matched the local desktop\nThe pending RFB request received zero bytes while the picker showed and while ${selection_changes} local picker pixels changed\nAfter confirmation the same request matched all ${resumed_matches} picker-free pixels\nAfter local cancellation ${last_matches} pixels matched on the same RFB connection, including ${changed} changed pixels\nLocal lock took place with a selected, unconfirmed file and a pending framebuffer request after ${lock_changes} local picker pixels changed\n'
}

fn check_audio_recording(state string) ! {
	recording := hwhost.read_recording(os.read_bytes('${state}/viewer.wav')!)!
	approved := recording.frames_at(approved_level)
	denied := recording.frames_at(denied_level)
	canceled_prefix := recording.frames_at(lock_prefix_level)
	canceled_tail := recording.frames_at(lock_tail_level)
	if recording.rate != 48_000 || recording.channels != 2 || approved < 11_500
		|| approved > audio_frames || denied != 0 || canceled_prefix < 256
		|| canceled_prefix >= lock_prefix_frames || canceled_tail != 0 {
		return error('recorded ${recording.rate} Hz, ${recording.channels} channels, ${approved} completed frames, ${denied} denied frames, ${canceled_prefix} canceled prefix frames and ${canceled_tail} canceled tail frames')
	}
	os.write_file('${state}/host-audio-recording.log', '${recording.rate} Hz stereo, ${approved} completed frames, ${denied} denied frames, ${canceled_prefix} canceled prefix frames and ${canceled_tail} canceled tail frames\n')!
}

fn expect_rfb(mut viewer net.TcpConn, expected []u8) ! {
	mut received := []u8{len: expected.len}
	io.read_full(mut viewer, mut received)!
	if received != expected { return error('unexpected RFB response from the desktop') }
}

fn request_desktop_picture(mut viewer net.TcpConn) ! {
	// A non-incremental request must be answered even for an unchanged desktop.
	viewer.write([u8(3), 0, 0, 0, 0, 0, 2, 128, 1, 224])!
}

fn read_desktop_picture(mut viewer net.TcpConn, path string) !hwhost.Picture {
	viewer.set_read_deadline(time.now().add(15 * time.second))
	expect_rfb(mut viewer, [u8(0), 0, 0, 1, 0, 0, 0, 0, 2, 128, 1, 224, 0, 0, 0, 0])!
	mut raw := []u8{len: 640 * 480 * 4}
	io.read_full(mut viewer, mut raw)!
	mut rgb := 'P6\n640 480\n255\n'.bytes()
	for pixel in 0 .. 640 * 480 {
		base := pixel * 4
		// The default little-endian RFB format puts blue first.
		rgb << raw[base + 2]
		rgb << raw[base + 1]
		rgb << raw[base]
	}
	os.write_file_array(path, rgb)!
	return hwhost.read_picture(rgb)
}

fn expect_quiet(mut viewer net.TcpConn, duration time.Duration, failure string) ! {
	mut byte := []u8{len: 1}
	viewer.set_read_deadline(time.now().add(duration))
	if _ := viewer.read(mut byte) {
		return error(failure)
	} else {
		if err.code() != net.err_timed_out_code { return err }
	}
}

fn count_updated_pixels(before hwhost.Picture, local_before hwhost.Picture, after hwhost.Picture, local_after hwhost.Picture) int {
	mut changed := 0
	for y in 0 .. after.height {
		source_y := y * local_after.height / after.height
		for x in 0 .. after.width {
			at := (y * after.width + x) * 3
			local_at := (source_y * local_after.width + x * local_after.width / after.width) * 3
			first := local_before.pixels[local_at..local_at + 3]
			last := local_after.pixels[local_at..local_at + 3]
			if first != last && first == before.pixels[at..at + 3]
				&& last == after.pixels[at..at + 3] {
				changed++
			}
		}
	}
	return changed
}

fn count_pixel_changes(before hwhost.Picture, after hwhost.Picture) !int {
	if before.width != after.width || before.height != after.height {
		return error('desktop geometry changed during video pause')
	}
	mut changed := 0
	for pixel in 0 .. before.width * before.height {
		at := pixel * 3
		if before.pixels[at..at + 3] != after.pixels[at..at + 3] { changed++ }
	}
	return changed
}

fn require_resumed_content(remote hwhost.Picture, local hwhost.Picture) !int {
	matches := count_matching_pixels(remote, local)!
	for y in 0 .. remote.height {
		local_y := y * local.height / remote.height
		for x in 0 .. remote.width {
			local_x := x * local.width / remote.width
			// The Resume/Pause button's hover repaint can straddle the
			// captures. Every pixel outside that one control must match.
			if local_x >= 664 && local_x < 780 && local_y >= 688 && local_y < 716 { continue }
			local_at := (local_y * local.width + local_x) * 3
			remote_at := (y * remote.width + x) * 3
			if remote.pixels[remote_at..remote_at + 3] != local.pixels[local_at..local_at + 3] {
				return error('resumed desktop differed outside the video button at ${local_x},${local_y}')
			}
		}
	}
	return matches
}

fn clipboard_packet(kind u8, flags u32, body []u8) []u8 {
	mut wire := []u8{len: 12, cap: 12 + body.len}
	wire[0] = kind
	binary.big_endian_put_u32_at(mut wire, u32(-(body.len + 4)), 4)
	binary.big_endian_put_u32_at(mut wire, flags, 8)
	wire << body
	return wire
}

fn provide_clipboard_text(mut viewer net.TcpConn, text string) ! {
	mut plain := []u8{len: 4, cap: text.len + 5}
	binary.big_endian_put_u32(mut plain, u32(text.len + 1))
	plain << text.bytes()
	plain << u8(0)
	viewer.write(clipboard_packet(6, 0x10000001, zlib.compress(plain)!))!
}

fn negotiate_clipboard(mut viewer net.TcpConn) ! {
	viewer.write([u8(2), 0, 0, 1, 0xc0, 0xa1, 0xe5, 0xce])!
	expect_rfb(mut viewer, clipboard_packet(3, 0x1b000001, [u8(0), 0, 0, 0]))!
	// Announce text first and wait for an explicit request from the viewer.
	viewer.write(clipboard_packet(6, 0x1b000001, [u8(0), 0, 0, 0]))!
}

fn picture_region_changes(before hwhost.Picture, after hwhost.Picture, x int, y int, width int, height int) !int {
	if before.width != screen_width || before.height != screen_height
		|| after.width != screen_width || after.height != screen_height {
		return error('unexpected local resolution during graphical verification')
	}
	mut changed := 0
	for row in y .. y + height {
		for column in x .. x + width {
			at := (row * screen_width + column) * 3
			if before.pixels[at..at + 3] != after.pixels[at..at + 3] { changed++ }
		}
	}
	return changed
}

fn wait_clipboard_search(mut monitor qmpclient.Monitor, state string, name string, reference hwhost.Picture, same bool) !hwhost.Picture {
	deadline := time.sys_mono_now() + 5 * time.second
	for !hwhost.interrupted() && time.sys_mono_now() < deadline {
		after := shot(mut monitor, state, name)!
		matches := picture_region_changes(reference, after, 22, 692, 265, 36)! == 0
		if matches == same { return after }
		time.sleep(100 * time.millisecond)
	}
	return error('local Start search did not show the expected pixels at ${name}')
}

fn drive_clipboard(mut monitor qmpclient.Monitor, mut child os.Process, mut viewer net.TcpConn, state string) !string {
	text := 'vinixclipmark'
	request_desktop_picture(mut viewer)!
	before := read_desktop_picture(mut viewer, state + '/clipboard-rfb-before.ppm')!
	local_before := shot(mut monitor, state, '04-live-sharing')!
	count_matching_pixels(before, local_before)!
	negotiate_clipboard(mut viewer)!
	viewer.write(clipboard_packet(6, 0x08000001, []))!
	click(mut monitor, 792, 752)!
	idle := shot(mut monitor, state, 'clipboard-panel-before-consent')!
	provide_clipboard_text(mut viewer, 'unapprovedclipmark')!
	expect_quiet(mut viewer, 400 * time.millisecond, 'RFB replied to unsolicited clipboard text')!
	denied := shot(mut monitor, state, 'clipboard-panel-after-unsolicited')!
	if picture_region_changes(idle, denied, 650, 350, 285, 360)! != 0 {
		return error('unsolicited clipboard text changed the local sharing panel')
	}
	// The pending-transfer row makes the panel 36 pixels taller. The
	// received text's Copy button then occupies the original Receive row.
	click(mut monitor, 792, 458)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local clipboard consent recorded')!
	request := clipboard_packet(3, 0x02000001, [])
	viewer.set_read_deadline(time.now().add(5 * time.second))
	expect_rfb(mut viewer, request)!
	provide_clipboard_text(mut viewer, text)!
	request_desktop_picture(mut viewer)!
	read_desktop_picture(mut viewer, state + '/clipboard-rfb-ready.ppm')!
	shot(mut monitor, state, 'clipboard-panel-ready')!
	click(mut monitor, 792, 458)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local clipboard copy recorded')!
	click(mut monitor, 792, 458)!
	wait_marker(mut child, state, 'GRAPHICAL SSH second clipboard consent recorded')!
	viewer.set_read_deadline(time.now().add(5 * time.second))
	expect_rfb(mut viewer, request)!
	click(mut monitor, 792, 422)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local clipboard cancellation recorded')!
	cancelled := shot(mut monitor, state, 'clipboard-panel-after-cancel')!
	provide_clipboard_text(mut viewer, 'revokedclipmark')!
	expect_quiet(mut viewer, 400 * time.millisecond, 'RFB replied to clipboard text after cancellation')!
	late := shot(mut monitor, state, 'clipboard-panel-after-late-text')!
	if picture_region_changes(cancelled, late, 650, 350, 285, 360)! != 0 {
		return error('late clipboard text reopened the revoked local receive')
	}
	click(mut monitor, 792, 752)!
	closed := shot(mut monitor, state, 'clipboard-local-closed-search')!
	key(mut monitor, ['ctrl', 'p'])!
	blank := wait_clipboard_search(mut monitor, state, 'clipboard-local-empty-search', closed, false)!
	key(mut monitor, ['ctrl', 'v'])!
	pasted := wait_clipboard_search(mut monitor, state, 'clipboard-local-pasted-search', blank, false)!
	// A letter absent from the reference text marks the final keystroke.
	// A partially painted prefix cannot match the search field with this suffix.
	key(mut monitor, ['z'])!
	pasted_with_suffix := wait_clipboard_search(mut monitor, state, 'clipboard-local-pasted-suffix', pasted, false)!
	key(mut monitor, ['esc'])!
	key(mut monitor, ['ctrl', 'p'])!
	for letter in (text + 'z').bytes() {
		key(mut monitor, [[letter].bytestr()])!
	}
	wait_clipboard_search(mut monitor, state, 'clipboard-local-typed-suffix', pasted_with_suffix, true)!
	key(mut monitor, ['backspace'])!
	typed := wait_clipboard_search(mut monitor, state, 'clipboard-local-typed-reference', pasted, true)!
	request_desktop_picture(mut viewer)!
	after := read_desktop_picture(mut viewer, state + '/clipboard-rfb-after.ppm')!
	matches := count_matching_pixels(after, typed)!
	key(mut monitor, ['esc'])!
	key(mut monitor, ['meta_l', 'l'])!
	return 'Unsolicited and late viewer text left the local panel unchanged\nLocal paste matched the independently typed approved text\nAfter cancellation ${matches} pixels matched on the same RFB connection\n'
}

fn open_graphical_calculator(mut monitor qmpclient.Monitor, state string, name string, before hwhost.Picture) !hwhost.Picture {
	key(mut monitor, ['ctrl', 'p'])!
	wait_clipboard_search(mut monitor, state, '${name}-start-search', before, false)!
	for letter in 'calculator'.bytes() {
		key(mut monitor, [[letter].bytestr()])!
	}
	key(mut monitor, ['ret'])!
	deadline := time.sys_mono_now() + 15 * time.second
	for !hwhost.interrupted() && time.sys_mono_now() < deadline {
		painted := shot(mut monitor, state, '${name}-calculator')!
		if painted.width != before.width || painted.height != before.height {
			return error('desktop resolution changed while opening Calculator')
		}
		// Wait for the Calculator's orange operation buttons to paint before
		// sending digits. The Start panel can disappear before the app is ready.
		mut keypad_pixels := 0
		for offset := 0; offset < painted.pixels.len; offset += 3 {
			pixel := painted.pixels[offset..offset + 3]
			if pixel == [u8(0xff), 0x9f, 0x0a] && before.pixels[offset..offset + 3] != pixel {
				keypad_pixels++
			}
		}
		if keypad_pixels >= 256 { return painted }
		time.sleep(100 * time.millisecond)
	}
	return error('native Calculator did not paint before the keyboard check')
}

fn copy_calculator_value(mut monitor qmpclient.Monitor, state string, before hwhost.Picture, text string) !hwhost.Picture {
	open_graphical_calculator(mut monitor, state, 'clipboard-send', before)!
	for digit in text.bytes() {
		key(mut monitor, [[digit].bytestr()])!
	}
	key(mut monitor, ['ctrl', 'c'])!
	return shot(mut monitor, state, 'clipboard-send-local-copy')
}

fn calculator_display_changed(before hwhost.Picture, after hwhost.Picture) !bool {
	return picture_region_changes(before, after, 320, 212, 155, 56)! != 0
}

fn wait_calculator_display(mut monitor qmpclient.Monitor, state string, name string, reference hwhost.Picture, changed bool) !hwhost.Picture {
	deadline := time.sys_mono_now() + 5 * time.second
	for !hwhost.interrupted() && time.sys_mono_now() < deadline {
		picture := shot(mut monitor, state, name)!
		if calculator_display_changed(reference, picture)! == changed { return picture }
		time.sleep(100 * time.millisecond)
	}
	return error('Calculator display did not match the expected state at ${name}')
}

fn prepare_control_calculator(mut monitor qmpclient.Monitor, state string) ! {
	desktop := shot(mut monitor, state, 'control-desktop-before-calculator')!
	zero := open_graphical_calculator(mut monitor, state, 'control', desktop)!
	key(mut monitor, ['7'])!
	seven := wait_calculator_display(mut monitor, state, 'control-reference-seven', zero, true)!
	key(mut monitor, ['5'])!
	wait_calculator_display(mut monitor, state, 'control-reference-seventy-five', seven, true)!
	key(mut monitor, ['c'])!
	wait_calculator_display(mut monitor, state, 'control-reference-zero', zero, false)!
}

fn send_viewer_key(mut viewer net.TcpConn, keysym u32) ! {
	mut packet := [u8(4), 1, 0, 0, 0, 0, 0, 0]
	binary.big_endian_put_u32_at(mut packet, keysym, 4)
	viewer.write(packet)!
	packet[1] = 0
	viewer.write(packet)!
}

fn drive_control_takeback(mut monitor qmpclient.Monitor, mut child os.Process, mut viewer net.TcpConn, state string) !string {
	zero := hwhost.read_picture(os.read_bytes('${state}/control-reference-zero.ppm')!)!
	seven := hwhost.read_picture(os.read_bytes('${state}/control-reference-seven.ppm')!)!
	seventy_five := hwhost.read_picture(os.read_bytes('${state}/control-reference-seventy-five.ppm')!)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local input grant recorded')!
	wait_calculator_display(mut monitor, state, '04-live-sharing', zero, false)!
	send_viewer_key(mut viewer, `7`)!
	local_controlled := wait_calculator_display(mut monitor, state, 'control-remote-seven', seven, false)!
	request_desktop_picture(mut viewer)!
	controlled := read_desktop_picture(mut viewer, state + '/control-rfb-seven.ppm')!
	count_matching_pixels(controlled, local_controlled)!

	key(mut monitor, ['5'])!
	wait_marker(mut child, state, 'GRAPHICAL SSH local input revoked keyboard and pointer control')!
	wait_calculator_display(mut monitor, state, 'control-local-seventy-five', seventy_five, false)!
	send_viewer_key(mut viewer, `9`)!
	request_desktop_picture(mut viewer)!
	view_only := read_desktop_picture(mut viewer, state + '/control-rfb-view-only.ppm')!
	local_view_only := shot(mut monitor, state, 'control-late-key-ignored')!
	if calculator_display_changed(seventy_five, local_view_only)! {
		return error('the viewer changed the Calculator after local takeback')
	}
	matches := count_matching_pixels(view_only, local_view_only)!
	changed := count_updated_pixels(controlled, local_controlled, view_only, local_view_only)
	if changed == 0 { return error('the same viewer did not receive the changed desktop after local takeback') }
	// Backspace must remove the local 5. If a delayed viewer 9 had reached the
	// app first, Backspace would instead leave 75 on the display.
	key(mut monitor, ['backspace'])!
	wait_calculator_display(mut monitor, state, 'control-local-backspace', seven, false)!
	key(mut monitor, ['meta_l', 'l'])!
	return 'Local approval let the outside viewer type 7 in Calculator\nThe local 5 revoked control and produced 75, and the later remote 9 was ignored\nLocal Backspace restored 7\nAfter takeback ${matches} framebuffer pixels matched and ${changed} changed pixels reached the same viewer\n'
}

fn expect_clipboard_text(mut viewer net.TcpConn, expected string) ! {
	mut header := []u8{len: 12}
	io.read_full(mut viewer, mut header)!
	length := -int(i32(binary.big_endian_u32_at(header, 4)))
	if header[..4] != [u8(3), 0, 0, 0] || length <= 4 || length > 10 * 1024
		|| binary.big_endian_u32_at(header, 8) != 0x10000001 {
		return error('unexpected Extended Clipboard data header')
	}
	mut payload := []u8{len: length - 4}
	io.read_full(mut viewer, mut payload)!
	plain := zlib.decompress(payload)!
	if plain.len != expected.len + 5 || binary.big_endian_u32(plain) != u32(expected.len + 1)
		|| plain[4..plain.len - 1] != expected.bytes() || plain.last() != 0 {
		return error('outside viewer did not receive the exact local Calculator text')
	}
}

fn drive_clipboard_send(mut monitor qmpclient.Monitor, mut child os.Process, mut viewer net.TcpConn, state string) !string {
	text := '73591'
	request_desktop_picture(mut viewer)!
	before := read_desktop_picture(mut viewer, state + '/clipboard-send-rfb-before.ppm')!
	local_before := shot(mut monitor, state, '04-live-sharing')!
	count_matching_pixels(before, local_before)!
	negotiate_clipboard(mut viewer)!
	copy_calculator_value(mut monitor, state, local_before, text)!
	request := clipboard_packet(6, 0x02000001, [])
	viewer.write(request)!
	expect_quiet(mut viewer, 400 * time.millisecond, 'viewer received clipboard data before local Send')!
	click(mut monitor, 792, 752)!
	shot(mut monitor, state, 'clipboard-send-panel')!
	click(mut monitor, 792, 422)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local clipboard send approved')!
	announcement := clipboard_packet(3, 0x08000001, [])
	viewer.set_read_deadline(time.now().add(5 * time.second))
	expect_rfb(mut viewer, announcement)!
	expect_quiet(mut viewer, 400 * time.millisecond, 'viewer received clipboard text before requesting the announced value')!
	viewer.write(request)!
	viewer.set_read_deadline(time.now().add(5 * time.second))
	expect_clipboard_text(mut viewer, text)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local clipboard send completed')!
	viewer.write(request)!
	expect_quiet(mut viewer, 400 * time.millisecond, 'viewer replayed a completed clipboard send')!
	click(mut monitor, 792, 422)!
	wait_marker(mut child, state, 'GRAPHICAL SSH second clipboard send approved')!
	viewer.set_read_deadline(time.now().add(5 * time.second))
	expect_rfb(mut viewer, announcement)!
	shot(mut monitor, state, 'clipboard-send-second-pending')!
	// The pending transfer adds a bottom action and moves the Send row up.
	click(mut monitor, 792, 386)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local clipboard send cancelled')!
	shot(mut monitor, state, 'clipboard-send-cancelled')!
	viewer.write(request)!
	expect_quiet(mut viewer, 400 * time.millisecond, 'viewer received clipboard text after local cancellation')!
	click(mut monitor, 792, 752)!
	local_after := shot(mut monitor, state, 'clipboard-send-local-after')!
	request_desktop_picture(mut viewer)!
	after := read_desktop_picture(mut viewer, state + '/clipboard-send-rfb-after.ppm')!
	matches := count_matching_pixels(after, local_after)!
	changed := count_updated_pixels(before, local_before, after, local_after)
	if changed < 256 { return error('only ${changed} changed desktop pixels reached the same viewer') }
	key(mut monitor, ['meta_l', 'l'])!
	return 'Outside viewer received the exact local Calculator text after explicit Send and a request\nReplay and a late request after cancellation yielded no bytes\nAfter cancellation ${matches} framebuffer pixels matched and ${changed} changed pixels reached the same viewer\n'
}

fn drive_paused_video(mut monitor qmpclient.Monitor, mut child os.Process, mut viewer net.TcpConn, state string) !string {
	request_desktop_picture(mut viewer)!
	before := read_desktop_picture(mut viewer, state + '/pause-rfb-before.ppm')!
	local_before := shot(mut monitor, state, '04-live-sharing')!
	first_matches := count_matching_pixels(before, local_before)!
	// The badge opens the local panel. Pause/Resume sits to the left of Stop
	// sharing on its bottom row.
	click(mut monitor, 792, 752)!
	shot(mut monitor, state, 'pause-panel-before-click')!
	click(mut monitor, 730, 702)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local video pause recorded')!
	paused_panel := shot(mut monitor, state, 'pause-local-panel')!
	request_desktop_picture(mut viewer)!
	expect_quiet(mut viewer, 800 * time.millisecond, 'RFB sent bytes during video pause')!
	click(mut monitor, 792, 752)!
	changed_desktop := shot(mut monitor, state, 'pause-local-panel-closed')!
	local_changes := count_pixel_changes(paused_panel, changed_desktop)!
	if local_changes < 1024 { return error('only ${local_changes} desktop pixels changed during video pause') }
	expect_quiet(mut viewer, 800 * time.millisecond,
		'RFB sent bytes after the local desktop changed during video pause')!
	click(mut monitor, 792, 752)!
	click(mut monitor, 730, 702)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local video resume recorded')!
	// The original request is still outstanding. Do not send a new one.
	after := read_desktop_picture(mut viewer, state + '/pause-rfb-resumed.ppm')!
	local_after := shot(mut monitor, state, 'pause-local-resumed')!
	last_matches := count_matching_pixels(after, local_after)!
	changed := count_updated_pixels(before, local_before, after, local_after)
	if changed < 256 { return error('only ${changed} changed desktop pixels reached the resumed viewer') }
	click(mut monitor, 730, 702)!
	wait_marker(mut child, state, 'GRAPHICAL SSH second local video pause recorded')!
	request_desktop_picture(mut viewer)!
	expect_quiet(mut viewer, 800 * time.millisecond, 'RFB sent bytes during the second pause')!
	key(mut monitor, ['meta_l', 'l'])!
	return [
		'Before pause, ${first_matches} of ${before.width * before.height} pixels matched the local desktop',
		'No RFB bytes arrived while paused, including after ${local_changes} local desktop pixels changed',
		'On resume, ${last_matches} pixels matched the local desktop and ${changed} changed pixels matched their respective frames',
		'Viewer remained quiet on a new request during the second pause',
		'',
	].join('\n')
}

fn drive_paused_clipboard(mut monitor qmpclient.Monitor, mut child os.Process, mut viewer net.TcpConn, state string) !string {
	text := '86429'
	request_desktop_picture(mut viewer)!
	before := read_desktop_picture(mut viewer, state + '/pause-clipboard-rfb-before.ppm')!
	local_before := shot(mut monitor, state, '04-live-sharing')!
	count_matching_pixels(before, local_before)!
	negotiate_clipboard(mut viewer)!

	click(mut monitor, 792, 752)!
	click(mut monitor, 730, 702)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local video pause recorded')!
	shot(mut monitor, state, 'pause-clipboard-panel')!
	request_desktop_picture(mut viewer)!
	expect_quiet(mut viewer, 800 * time.millisecond, 'viewer received bytes during video pause')!

	click(mut monitor, 792, 752)!
	local_copy := copy_calculator_value(mut monitor, state, local_before, text)!
	redrawn := count_pixel_changes(local_before, local_copy)!
	if redrawn < 1024 { return error('only ${redrawn} local pixels changed after opening Calculator') }
	request := clipboard_packet(6, 0x02000001, [])
	viewer.write(request)!
	expect_quiet(mut viewer, 800 * time.millisecond,
		'viewer received text or pixels after the local redraw and before clipboard approval')!

	click(mut monitor, 792, 752)!
	click(mut monitor, 792, 422)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local clipboard send approved')!
	viewer.set_read_deadline(time.now().add(5 * time.second))
	expect_rfb(mut viewer, clipboard_packet(3, 0x08000001, []))!
	expect_quiet(mut viewer, 400 * time.millisecond,
		'viewer received text or pixels before requesting the approved clipboard')!
	viewer.write(request)!
	viewer.set_read_deadline(time.now().add(5 * time.second))
	expect_clipboard_text(mut viewer, text)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local clipboard send completed')!
	viewer.write(request)!
	expect_quiet(mut viewer, 800 * time.millisecond,
		'viewer received pixels or replayed clipboard text while video remained paused')!

	move_pointer(mut monitor, 730, 702)!
	expect_quiet(mut viewer, 400 * time.millisecond,
		'viewer received bytes while the pointer hovered over Resume video')!
	set_pointer_button(mut monitor, true)!
	set_pointer_button(mut monitor, false)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local video resume recorded')!
	// Read the pending request without sending another framebuffer request.
	after := read_desktop_picture(mut viewer, state + '/pause-clipboard-rfb-resumed.ppm')!
	local_after := shot(mut monitor, state, 'pause-clipboard-local-resumed')!
	matches := require_resumed_content(after, local_after)!
	changed := count_updated_pixels(before, local_before, after, local_after)
	if changed < 256 { return error('resumed frame carried only ${changed} verified changed pixels') }

	click(mut monitor, 792, 752)!
	request_desktop_picture(mut viewer)!
	stable := read_desktop_picture(mut viewer, state + '/pause-clipboard-rfb-panel-closed.ppm')!
	local_stable := shot(mut monitor, state, 'pause-clipboard-local-panel-closed')!
	pixels := count_matching_pixels(stable, local_stable)!
	if pixels != stable.width * stable.height {
		return error('stable resumed frame matched only ${pixels} pixels')
	}
	key(mut monitor, ['meta_l', 'l'])!
	return [
		'Outstanding framebuffer request received no bytes while paused, including after ${redrawn} local pixels changed',
		'An explicit local Send and viewer request delivered one exact Calculator value while video stayed paused',
		'Clipboard replay and the pending framebuffer request yielded no bytes before local Resume',
		'Resume answered the original request with ${matches} matching pixels, including ${changed} verified changed pixels. Any mismatches were confined to the video button',
		'After closing the local panel, the same viewer received a frame with all ${pixels} pixels matching',
		'',
	].join('\n')
}

fn drive_limited_view(mut monitor qmpclient.Monitor, mut child os.Process, mut viewer net.TcpConn, state string) !string {
	request_desktop_picture(mut viewer)!
	before := read_desktop_picture(mut viewer, state + '/limit-rfb-before.ppm')!
	local_before := shot(mut monitor, state, '04-live-sharing')!
	first_matches := count_matching_pixels(before, local_before)!
	click(mut monitor, 792, 752)!
	shot(mut monitor, state, 'limit-local-panel-before')!
	// The one-time limit sits just above Pause video and Stop sharing.
	click(mut monitor, 792, 666)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local viewing deadline recorded')!
	request_desktop_picture(mut viewer)!
	after := read_desktop_picture(mut viewer, state + '/limit-rfb-after.ppm')!
	local_after := shot(mut monitor, state, 'limit-local-panel-after')!
	last_matches := count_matching_pixels(after, local_after)!
	key(mut monitor, ['meta_l', 'l'])!
	return 'Before the limit ${first_matches} viewer pixels matched the local desktop\nAfter the limit ${last_matches} pixels matched on the same RFB connection\n'
}

fn wait_quiet_until(mut viewer net.TcpConn, deadline i64) ! {
	for !hwhost.interrupted() {
		remaining := deadline - time.sys_mono_now()
		if remaining <= 0 { return }
		interval := if remaining > 20 * time.second { 20 * time.second } else { remaining }
		expect_quiet(mut viewer, interval, 'viewer received an unsolicited frame before expiry')!
	}
	return error('interrupted while waiting for the viewing deadline')
}

fn drive_expiring_view(mut monitor qmpclient.Monitor, mut child os.Process, mut viewer net.TcpConn, state string,
	port u16, remote_socket string) !string {
	initial_matches := capture_matching_desktop(mut monitor, mut viewer, state, 'expire-view-before-limit')!
	click(mut monitor, 792, 752)!
	shot(mut monitor, state, 'expire-view-limit-actions')!
	// End in 5 min is the first button. End in 15 min is near the bottom.
	move_pointer(mut monitor, 792, 386)!
	clicked := time.sys_mono_now()
	set_pointer_button(mut monitor, true)!
	set_pointer_button(mut monitor, false)!
	wait_marker(mut child, state, 'GRAPHICAL SSH local viewing deadline recorded')!
	shot(mut monitor, state, 'expire-view-countdown')!
	click(mut monitor, 792, 752)!

	wait_quiet_until(mut viewer, clicked + five_minute_view - 8 * time.second)!
	last_matches := capture_matching_desktop(mut monitor, mut viewer, state, 'expire-view-near-deadline')!
	last_frame_ms := (time.sys_mono_now() - clicked) / time.millisecond
	// The taskbar clock may repaint between a streamed frame and its QMP capture.
	if initial_matches < 307_000 || last_matches < 307_000 || last_frame_ms >= 300_000 {
		return error('timed share did not deliver matching frames before expiry: ${initial_matches}, ${last_matches} at ${last_frame_ms} ms')
	}

	wait_quiet_until(mut viewer, clicked + five_minute_view - 3 * time.second)!
	require_graphical_viewer_eof(mut viewer, 'viewing deadline')!
	elapsed_ms := (time.sys_mono_now() - clicked) / time.millisecond
	if elapsed_ms < 298_000 || elapsed_ms > 308_000 {
		return error('viewer EOF arrived ${elapsed_ms} ms after choosing the five-minute limit')
	}
	evidence := 'Viewer waited for local approval\nInitial frame matched ${initial_matches} local pixels\nThe frame requested near expiry matched ${last_matches} local pixels at ${last_frame_ms} ms after local End in 5 min\nViewer received genuine EOF and no more RFB bytes at ${elapsed_ms} ms after that click\n'
	os.write_file('${state}/host-viewer-check.log', evidence)!
	wait_marker(mut child, state, 'GRAPHICAL SSH viewing limit expired with active seat and retired invitation')!
	refused_graphical_viewer(state, port, remote_socket, '${state}/host-ssh.log', 'after viewing deadline')!
	shot(mut monitor, state, 'expire-view-active-desktop')!
	key(mut monitor, ['meta_l', 'l'])!
	return evidence + 'The same pinned SSH forward refused the retired invitation while the desktop seat was still active\n'
}

fn approve_graphical_viewer(mut monitor qmpclient.Monitor, mut viewer net.TcpConn, state string,
	picture string, approve_y int) ! {
	expect_quiet(mut viewer, 300 * time.millisecond, 'RFB started before the local approval click')!
	shot(mut monitor, state, picture)!
	click(mut monitor, 792, approve_y)!
	viewer.set_read_deadline(time.now().add(5 * time.second))
	version := 'RFB 003.008\n'
	expect_rfb(mut viewer, version.bytes())!
	viewer.write_string(version)!
	expect_rfb(mut viewer, [u8(1), 1])!
	viewer.write([u8(1)])!
	expect_rfb(mut viewer, [u8(0), 0, 0, 0])!
	viewer.write([u8(1)])!
	expect_rfb(mut viewer, [u8(2), 128, 1, 224, 32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0,
		0, 0, 0, 0, 0, 0, 20])!
	expect_rfb(mut viewer, 'Vinix Screen Sharing'.bytes())!
}

fn require_graphical_viewer_eof(mut viewer net.TcpConn, phase string) ! {
	mut byte := []u8{len: 1}
	viewer.set_read_deadline(time.now().add(10 * time.second))
	if _ := viewer.read(mut byte) {
		return error('${phase}: viewer received RFB data instead of EOF')
	} else {
		if err !is io.Eof { return error('${phase}: ${err}') }
	}
}

fn refused_graphical_viewer(state string, port u16, remote_socket string, log string, phase string) ! {
	serial := state + '/boot/serial.log'
	serial_before := os.read_file(serial)!.len
	ssh_before := os.read_file(log)!.len
	mut probe := net.dial_tcp('127.0.0.1:${port}')!
	defer { probe.close() or {} }
	require_graphical_viewer_eof(mut probe, phase)!
	ssh := os.read_file(log)!
	guest := os.read_file(serial)!
	if !ssh[ssh_before..].contains('open failed: connect failed:')
		|| !guest[serial_before..].contains('connect to ${remote_socket} port -2 failed: No such file or directory') {
		return error('${phase}: pinned SSH did not report the retired invitation socket')
	}
}

fn capture_matching_desktop(mut monitor qmpclient.Monitor, mut viewer net.TcpConn, state string,
	name string) !int {
	request_desktop_picture(mut viewer)!
	frame := read_desktop_picture(mut viewer, state + '/' + name + '-rfb.ppm')!
	local := shot(mut monitor, state, name + '-local')!
	return count_matching_pixels(frame, local)
}

fn first_reinvite_viewer(mut monitor qmpclient.Monitor, mut child os.Process, state string,
	first_port u16, second_port u16, remote_socket string, second_log string) !(int, int) {
	mut first := net.dial_tcp('127.0.0.1:${first_port}')!
	defer { first.close() or {} }
	wait_marker(mut child, state, 'GRAPHICAL SSH viewer waiting for local consent')!
	approve_graphical_viewer(mut monitor, mut first, state, '03-local-consent', 594)!
	before := capture_matching_desktop(mut monitor, mut first, state, 'reinvite-first')!
	refused_graphical_viewer(state, second_port, remote_socket, second_log, 'concurrent viewer')!
	after := capture_matching_desktop(mut monitor, mut first, state, 'reinvite-first-after-refusal')!
	return before, after
}

fn drive_reinvited_viewer(mut monitor qmpclient.Monitor, mut child os.Process, state string,
	ssh_port u16, first_port u16, remote_socket string) ! {
	second_port := local_port()!
	second_log := state + '/reinvite-second-ssh.log'
	// Use the same ordinary account over an independently authenticated tunnel.
	mut tunnel := start_ssh_forward(state, ssh_port, 'viewer', 'share-owner',
		'127.0.0.1:${second_port}:${remote_socket}',
		'Local forwarding listening on 127.0.0.1 port ${second_port}', second_log)!
	defer { tunnel.stop() }
	before, after := first_reinvite_viewer(mut monitor, mut child, state, first_port, second_port,
		remote_socket, second_log)!
	wait_marker(mut child, state, 'GRAPHICAL SSH first viewer disconnected with the desktop seat active')!
	refused_graphical_viewer(state, second_port, remote_socket, second_log, 'after viewer disconnect')!
	invite_graphical_viewer(mut monitor, state, 'reinvite-local-invitation')!
	wait_marker(mut child, state, 'GRAPHICAL SSH replacement invitation ready')!
	mut second := net.dial_tcp('127.0.0.1:${second_port}')!
	defer { second.close() or {} }
	wait_marker(mut child, state, 'GRAPHICAL SSH replacement viewer waiting for local consent')!
	approve_graphical_viewer(mut monitor, mut second, state, 'reinvite-local-consent', 594)!
	replacement := capture_matching_desktop(mut monitor, mut second, state, 'reinvite-second')!
	key(mut monitor, ['meta_l', 'l'])!
	require_graphical_viewer_eof(mut second, 'local lock')!
	wait_marker(mut child, state, 'GRAPHICAL SSH lock retired the active seat and invitation')!
	wait_marker(mut child, state, 'HWTEST PASS screen-sharing-ssh')!
	if tunnel.poll() { return error('replacement SSH connection stopped during the lock check') }
	os.write_file(state + '/host-viewer-check.log', 'First viewer remained silent until local approval\nFirst viewer matched ${before} pixels before the refusal and ${after} afterward\nConcurrent same-UID viewer received EOF and no bytes\nAfter the first viewer closed, its invitation refused a reconnect\nReplacement invitation remained silent until fresh local approval\nReplacement viewer matched ${replacement} pixels after approval\nReplacement viewer reported EOF at lock while its SSH tunnel stayed connected\n')!
}

// Keep one real RFB session throughout consent, the local action and revocation.
// The upstream ppmtest example exits after about five seconds on its own.
fn drive_rfb_viewer(mut monitor qmpclient.Monitor, mut child os.Process, state string, ssh_port u16, rfb_port u16, remote_socket string, check ViewerCheck) ! {
	mut viewer := net.dial_tcp('127.0.0.1:${rfb_port}')!
	defer { viewer.close() or {} }
	wait_marker(mut child, state, 'GRAPHICAL SSH viewer waiting for local consent')!
	approve_y := match check {
		.control_takeback { 666 }
		.limit_view, .expire_view, .audio_failure, .clipboard, .clipboard_send, .file_send, .pause_clipboard { 594 }
		else { 630 }
	}
	approve_graphical_viewer(mut monitor, mut viewer, state, '03-local-consent', approve_y)!
	if check == .expire_view {
		evidence := drive_expiring_view(mut monitor, mut child, mut viewer, state, rfb_port, remote_socket)!
		os.write_file('${state}/host-viewer-check.log', evidence)!
		return
	}
	mut evidence := 'Viewer received a nonblank 16 × 16 region\n'
	if check == .pause {
		evidence = drive_paused_video(mut monitor, mut child, mut viewer, state)!
	} else if check == .pause_clipboard {
		evidence = drive_paused_clipboard(mut monitor, mut child, mut viewer, state)!
	} else if check == .limit_view {
		evidence = drive_limited_view(mut monitor, mut child, mut viewer, state)!
	} else if check == .audio_failure {
		evidence = drive_audio_failure(mut monitor, mut child, mut viewer, state, ssh_port, remote_socket)!
	} else if check == .clipboard {
		evidence = drive_clipboard(mut monitor, mut child, mut viewer, state)!
	} else if check == .clipboard_send {
		evidence = drive_clipboard_send(mut monitor, mut child, mut viewer, state)!
	} else if check == .control_takeback {
		evidence = drive_control_takeback(mut monitor, mut child, mut viewer, state)!
	} else if check == .file_send {
		evidence = drive_file_send(mut monitor, mut child, mut viewer, state, ssh_port, remote_socket)!
	} else {
		viewer.write([u8(3), 0, 0, 0, 0, 0, 0, 16, 0, 16])!
		expect_rfb(mut viewer, [u8(0), 0, 0, 1, 0, 0, 0, 0, 0, 16, 0, 16, 0, 0, 0, 0])!
		mut pixels := []u8{len: 16 * 16 * 4}
		io.read_full(mut viewer, mut pixels)!
		if pixels.all(it == 0) { return error('RFB returned a blank desktop region') }
		shot(mut monitor, state, '04-live-sharing')!
		match check {
			.audio { external_audio(mut monitor, mut child, state, ssh_port, remote_socket)! }
			.file { external_file(mut monitor, mut child, state, ssh_port, remote_socket)! }
			else { return error('missing graphical transfer mode') }
		}
	}
	mut byte := []u8{len: 1}
	// Give the stream-local SSH channel time to propagate EOF on both guests.
	eof_timeout := if check in [.file_send, .pause_clipboard]! { 10 * time.second } else { 3 * time.second }
	viewer.set_read_deadline(time.now().add(eof_timeout))
	if _ := viewer.read(mut byte) {
		return error('viewer received RFB data after local lock')
	} else {
		if err !is io.Eof { return err }
	}
	os.write_file('${state}/host-viewer-check.log', 'Viewer waited for consent\n${evidence}Viewer reported EOF after local lock\n')!
}

fn external_viewer(mut monitor qmpclient.Monitor, mut child os.Process, state string, executable string, ssh_port u16, check ViewerCheck) ! {
	wait_marker(mut child, state, 'GRAPHICAL SSH invitation ready')!
	serial := os.read_file(state + '/boot/serial.log')!
	uid_text := serial.all_after_last('ordinary desktop ready UID=').all_before('\n').trim_space()
	uid := uid_text.u32()
	if uid < 1000 || uid_text != uid.str() { return error('guest did not report an ordinary desktop UID') }
	remote_socket := '/run/user/${uid}/vinix-session.${uid}/screen-share'
	port := local_port()!
	mut tunnel := start_ssh_forward(state, ssh_port, 'viewer', 'share-owner', '127.0.0.1:${port}:${remote_socket}',
		'Local forwarding listening on 127.0.0.1 port ${port}', '${state}/host-ssh.log')!
	defer { tunnel.stop() }
	if check == .reinvite {
		drive_reinvited_viewer(mut monitor, mut child, state, ssh_port, port, remote_socket)!
		if tunnel.poll() { return error('first SSH connection stopped during the lock check') }
		return
	}
	if check != .none_ {
		drive_rfb_viewer(mut monitor, mut child, state, ssh_port, port, remote_socket, check)!
		wait_marker(mut child, state, 'GRAPHICAL SSH lock retired the active seat and invitation')!
		wait_marker(mut child, state, 'HWTEST PASS screen-sharing-ssh')!
		if tunnel.poll() { return error('RFB forwarding disconnected during the lock check') }
		path := state + '/host-viewer-check.log'
		os.write_file(path, os.read_file(path)! + 'SSH tunnel stayed connected after viewer EOF\n')!
		return
	}
	mut viewer := start_viewer(executable, port, state)!
	defer { viewer.stop() }
	wait_marker(mut child, state, 'GRAPHICAL SSH viewer waiting for local consent')!
	time.sleep(300 * time.millisecond)
	log := os.read_file(state + '/viewer.log')!
	if viewer.poll() || log.contains('VNC server supports protocol version')
		|| os.exists(state + '/framebuffer.ppm') {
		return error('viewer did not remain waiting for local approval')
	}
	shot(mut monitor, state, '03-local-consent')!
	click(mut monitor, 792, 630)!
	frame := viewer_frame(mut viewer, state)!
	local := shot(mut monitor, state, '04-live-sharing')!
	matches := count_matching_pixels(frame, local)!
	key(mut monitor, ['meta_l', 'l'])!
	wait_marker(mut child, state, 'GRAPHICAL SSH lock retired the active seat and invitation')!
	wait_marker(mut child, state, 'HWTEST PASS screen-sharing-ssh')!
	exit_deadline := time.sys_mono_now() + 3 * time.second
	for !viewer.poll() && !hwhost.interrupted() && time.sys_mono_now() < exit_deadline {
		time.sleep(30 * time.millisecond)
	}
	if !viewer.poll() || viewer.exit_code() != 0 || tunnel.poll()
		|| !os.read_file(state + '/viewer.log')!.contains('VNC server closed connection') {
		return error('third-party viewer did not report the share closed while SSH stayed connected')
	}
	os.write_file(state + '/host-viewer-check.log', 'Viewer waited for consent\n${matches} of ${frame.width * frame.height} pixels matched\nViewer reported EOF after local lock\n')!
}

fn run() ! {
	explicit_arch := os.args.len > 1 && os.args[1] in ['aarch64', 'x86_64']
	arch := if explicit_arch { os.args[1] } else { 'aarch64' }
	args := os.args[if explicit_arch { 2 } else { 1 }..]
	if args.len !in [5, 6] {
		return error('Usage: graphical [aarch64|x86_64] KERNEL NETWORK_AND_ACCOUNT_ROOT SESSION_SERVICES_ROOT DESKTOP NEW_STATE_DIR [PPMTEST_EXECUTABLE | --audio | --audio-failure | --clipboard | --clipboard-send | --control-takeback | --file | --file-send | --reinvite | --pause | --pause-clipboard | --limit-view | --expire-view]')
	}
	root := hwhost.find_root(@FILE)!
	host := hwhost.find_host(root, arch, '')!
	kernel, input, services, desktop, state := os.abs_path(args[0]), os.abs_path(args[1]), os.abs_path(args[2]), os.abs_path(args[3]), os.abs_path(args[4])
	check := match if args.len == 6 { args[5] } else { '' } {
		'--audio' { ViewerCheck.audio }
		'--audio-failure' { ViewerCheck.audio_failure }
		'--clipboard' { ViewerCheck.clipboard }
		'--clipboard-send' { ViewerCheck.clipboard_send }
		'--control-takeback' { ViewerCheck.control_takeback }
		'--file' { ViewerCheck.file }
		'--file-send' { ViewerCheck.file_send }
		'--reinvite' { ViewerCheck.reinvite }
		'--pause' { ViewerCheck.pause }
		'--pause-clipboard' { ViewerCheck.pause_clipboard }
		'--limit-view' { ViewerCheck.limit_view }
		'--expire-view' { ViewerCheck.expire_view }
		else { ViewerCheck.none_ }
	}
	viewer := if args.len == 6 && check == .none_ { os.abs_path(args[5]) } else { '' }
	external := viewer != '' || check != .none_
	transfer := check in [.audio, .file, .file_send]!
	if viewer != '' && !os.is_executable(viewer) {
		return error('supply an executable LibVNCClient ppmtest')
	}
	if !os.is_file(kernel) || !os.is_executable(desktop) {
		return error('supply a built ${arch} kernel and desktop executable')
	}
	for file in ['/bin/busybox', '/usr/bin/ssh', '/usr/bin/ssh-keygen', '/usr/sbin/sshd',
		'/usr/bin/vinix-auth', '/usr/sbin/vinix-account'] {
		if !os.is_executable(input + file) { return error('missing network fixture input ${file}') }
	}
	extra_services := ['vinix-session', 'vinix-authd', 'vinix-system']
	for name in extra_services {
		if !os.is_executable(services + '/usr/sbin/' + name) {
			return error('missing session fixture input ${name}')
		}
	}
	os.mkdir(state, mode: 0o700)!
	stage := state + '/stage'
	os.mkdir(stage)!
	hwhost.run_tool(['cp', '-Rp', input + '/.', stage], {}, state + '/stage.log', 120)!
	if os.is_link(stage + '/sbin/init') || os.exists(stage + '/sbin/init') {
		os.rm(stage + '/sbin/init')!
	}
	os.chmod(stage + '/etc/shadow', 0o600)!
	for name in extra_services {
		os.cp(services + '/usr/sbin/' + name, stage + '/usr/sbin/' + name)!
	}
	os.cp(desktop, stage + '/usr/bin/vinix-desktop')!
	os.chmod(stage + '/usr/bin/vinix-desktop', 0o755)!
	if check in [.clipboard_send, .control_takeback, .pause_clipboard]! {
		calculator := stage + '/usr/bin/vinix-calculator'
		if os.is_link(calculator) || os.exists(calculator) { os.rm(calculator)! }
		os.symlink('vinix-desktop', calculator)!
	}
	ssh_port := if external { local_port()! } else { u16(0) }
	mut guest_flags := ['-enable-globals', '-manualfree', '-d', 'graphical_ssh']
	mut network := ['-nic', 'none']
	defer {
		if external {
			os.rm(state + '/fixture-viewer') or {}
			os.rm(state + '/fixture-host') or {}
			if transfer { os.rm(state + '/fixture-other') or {} }
		}
	}
	if external {
		stage_viewer_credentials(state, stage, ssh_port, transfer)!
		guest_flags << ['-d', 'external_graphical_ssh']
		nic := if arch == 'aarch64' { 'virtio-net-device' } else { 'e1000' }
		network = ['-netdev', 'user,id=shares,restrict=on,hostfwd=tcp:127.0.0.1:${ssh_port}-10.0.2.15:${guest_ssh_port}',
			'-device', '${nic},netdev=shares']
	}
	if transfer { guest_flags << ['-d', 'graphical_ssh_transfer'] }
	if check == .file { guest_flags << ['-d', 'graphical_ssh_file'] }
	if check == .file_send { guest_flags << ['-d', 'graphical_ssh_file_send'] }
	if check == .reinvite { guest_flags << ['-d', 'graphical_ssh_reinvite'] }
	if check == .pause { guest_flags << ['-d', 'graphical_ssh_pause'] }
	if check == .pause_clipboard { guest_flags << ['-d', 'graphical_ssh_pause_clipboard'] }
	if check == .limit_view { guest_flags << ['-d', 'graphical_ssh_limit_view'] }
	if check == .expire_view { guest_flags << ['-d', 'graphical_ssh_expire_view'] }
	if check == .audio_failure { guest_flags << ['-d', 'graphical_ssh_audio_failure'] }
	if check == .clipboard { guest_flags << ['-d', 'graphical_ssh_clipboard'] }
	if check == .clipboard_send { guest_flags << ['-d', 'graphical_ssh_clipboard_send'] }
	if check == .control_takeback { guest_flags << ['-d', 'graphical_ssh_control_takeback'] }
	mut sound := []string{}
	if check in [.audio, .audio_failure]! {
		backend := if check == .audio {
			guest_flags << ['-d', 'graphical_ssh_audio']
			'wav,id=shareaudio,path=${state}/viewer.wav,out.frequency=48000'
		} else {
			'none,id=shareaudio'
		}
		sound << ['-audiodev', backend]
		sound << if arch == 'aarch64' {
			['-device', 'virtio-sound-device,audiodev=shareaudio,streams=1']
		} else {
			['-device', 'intel-hda', '-device', 'hda-output,audiodev=shareaudio,mixer=off']
		}
	}
	guest := hwhost.build_program_with_flags(host, os.dir(@FILE) + '/guest', state + '/guest',
		'init', ['.'], guest_flags)!
	boot := state + '/boot'
	os.mkdir(boot)!
	archive := hwhost.build_initramfs(guest, 'graphical-ssh', boot, stage)!
	media := hwhost.boot_media(host, kernel, archive, '', boot)!
	socket := state + '/qmp.sock'
	display := if arch == 'aarch64' {
		['-machine', 'virt,gic-version=3', '-device', 'ramfb', '-device', 'virtio-keyboard-device',
			'-device', 'virtio-tablet-device']
	} else {
		['-machine', 'q35,smm=off', '-vga', 'std', '-device', 'qemu-xhci,id=gui-input',
			'-device', 'usb-kbd,bus=gui-input.0', '-device', 'usb-tablet,bus=gui-input.0']
	}
	qemu_args := [...display, ...host.accelerator(), ...media, '-m', '1024', '-smp',
		'2', '-display', 'none', '-no-reboot', ...network, ...sound, '-serial',
		'file:' + boot + '/serial.log', '-qmp', 'unix:${socket},server=on,wait=off']
	os.write_file(state + '/qemu-argv.json', json2.encode([host.qemu, ...qemu_args]))!
	hwhost.watch_interrupts()
	mut child := os.new_process(host.qemu)
	child.set_args(qemu_args)
	child.set_redirect_stdio_merged()
	child.run()
	defer {
		if child.is_alive() { child.signal_term() }
		child.wait()
		os.write_file(state + '/qemu.log', child.stdout_slurp()) or {}
		child.close()
	}
	deadline := time.sys_mono_now() + 20 * time.second
	for !os.exists(socket) && child.is_alive() && !hwhost.interrupted()
		&& time.sys_mono_now() < deadline {
		time.sleep(50 * time.millisecond)
	}
	monitor_timeout := 420 * time.second + if check == .expire_view { five_minute_view } else { time.Duration(0) }
	mut monitor := qmpclient.connect_bounded(socket, u64(time.sys_mono_now() + monitor_timeout),
		hwhost.interrupted)!
	defer { monitor.close() }
	drive(mut monitor, mut child, state, viewer, ssh_port, check)!
	monitor.command('quit', {})!
	if check == .audio {
		child.wait()
		check_audio_recording(state)!
	}
	println('HWTEST PASS graphical screen sharing through OpenSSH (${arch}). Evidence in ${state}')
}

fn main() {
	run() or {
		eprintln(err)
		exit(1)
	}
}
