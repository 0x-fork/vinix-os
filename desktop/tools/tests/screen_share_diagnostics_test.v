// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.diagnosticlog
import desktop.sessionipc
import desktop.windowfb
import os

fn invite_screen_share_test_peer(mut desktop Desktop) !&windowfb.Connection {
	desktop.tray.flyout = .share
	desktop.handle_screen_share_action(action_screen_share_invite)
	assert desktop.screen_share.phase() == .waiting
	peer := windowfb.connect(sessionipc.session_runtime_directory() + '/screen-share')!
	desktop.tick_screen_share(false)
	assert desktop.screen_share.phase() == .consent
	return peer
}

struct ScreenShareTestEvents {
mut:
	kinds []diagnosticlog.Kind
}

fn test_screen_share_journal_records_only_approved_lifecycle_changes() ! {
	base := os.getenv_opt('VINIX_SCREEN_SHARE_TEST_ROOT') or { os.temp_dir() }
	home := os.join_path(os.real_path(base), 'vix-log-${os.getpid()}')
	os.mkdir(home, mode: 0o700)!
	was_managed := desktop_managed_session
	previous_runtime := os.getenv_opt('VINIX_SESSION_RUNTIME')
	previous_manager := os.getenv_opt('VINIX_SESSION_FD')
	desktop_managed_session = true
	os.setenv('VINIX_SESSION_RUNTIME', home, true)
	os.unsetenv('VINIX_SESSION_FD')
	defer {
		desktop_managed_session = was_managed
		if runtime := previous_runtime { os.setenv('VINIX_SESSION_RUNTIME', runtime, true) }
		else { os.unsetenv('VINIX_SESSION_RUNTIME') }
		if manager := previous_manager { os.setenv('VINIX_SESSION_FD', manager, true) }
		os.rmdir_all(home) or { panic(err) }
	}
	pixels := [u32(0), 0, 0, 0]!
	mut desktop := Desktop{
		home:    home
		running: true
		canvas:  Canvas{ width: 2, height: 2, physical_width: 2, physical_height: 2, stride: 2,
			pixels: unsafe { &pixels[0] } }
	}
	defer { desktop.stop_screen_share() }
	journal := diagnosticlog.session(home)!
	mut pending := invite_screen_share_test_peer(mut desktop)!
	defer { pending.close() }
	// Early data from a same-account viewer expires the request without consent.
	assert desktop_write_all(pending.fd, c'early', 5)
	desktop.tick_screen_share(false)
	assert desktop.screen_share.phase() == .off
	assert !os.exists(home + '/.vinix-diagnostics')

	mut denied := invite_screen_share_test_peer(mut desktop)!
	defer { denied.close() }
	desktop.handle_screen_share_action(action_screen_share_stop)
	assert desktop.screen_share.phase() == .off
	assert !os.exists(home + '/.vinix-diagnostics')

	mut controller := invite_screen_share_test_peer(mut desktop)!
	defer { controller.close() }
	desktop.handle_screen_share_action(action_screen_share_control)
	assert desktop.screen_share.controlling()
	assert journal.summary(component: 'screen-share')!.events == [
		diagnosticlog.Count{.screen_share_started, 1},
		diagnosticlog.Count{.screen_share_control_granted, 1},
	]
	mut response := [44]u8{}
	desktop.tick_screen_share(false)
	sessionipc.session_read_exact(controller.fd, &response[0], 12, 100)!
	assert unsafe { tos(&response[0], 12) } == 'RFB 003.008\n'
	assert desktop_write_all(controller.fd, c'RFB 003.008\n', 12)
	desktop.tick_screen_share(false)
	desktop.tick_screen_share(false)
	sessionipc.session_read_exact(controller.fd, &response[0], 2, 100)!
	assert response[0] == 1 && response[1] == 1
	choice := u8(1)
	assert desktop_write_all(controller.fd, &choice, 1)
	desktop.tick_screen_share(false)
	desktop.tick_screen_share(false)
	sessionipc.session_read_exact(controller.fd, &response[0], 4, 100)!
	assert response[0] == 0 && response[1] == 0 && response[2] == 0 && response[3] == 0
	assert desktop_write_all(controller.fd, &choice, 1)
	desktop.tick_screen_share(false)
	assert journal.summary(kind: .screen_share_handshake_completed)!.events.len == 0
	desktop.tick_screen_share(false)
	sessionipc.session_read_exact(controller.fd, &response[0], response.len, 100)!
	assert unsafe { tos(&response[24], 20) } == 'Vinix Screen Sharing'
	desktop.tick_screen_share(false)
	assert journal.summary(kind: .screen_share_handshake_completed)!.events == [
		diagnosticlog.Count{.screen_share_handshake_completed, 1},
	]
	mut descriptors := [2]i32{}
	assert C.pipe(&descriptors[0]) == 0
	defer {
		C.close(descriptors[0])
		C.close(descriptors[1])
	}
	// Bytes read from the local keyboard revoke control without closing RFB.
	mut keyboard := Keyboard{ fd: descriptors[0] }
	assert desktop_write_all(descriptors[1], c'private-input', 13)
	desktop.pump_keyboard(mut keyboard)
	assert desktop.screen_share.phase() == .sharing && !desktop.screen_share.controlling()
	desktop.switch_login_user()
	assert desktop.screen_share.phase() == .off
	desktop.stop_screen_share()
	assert journal.summary(kind: .screen_share_stopped)!.events == [
		diagnosticlog.Count{.screen_share_stopped, 1},
	]

	mut viewer := invite_screen_share_test_peer(mut desktop)!
	desktop.handle_screen_share_action(action_screen_share_approve)
	assert desktop.screen_share.phase() == .sharing && !desktop.screen_share.controlling()
	viewer.close()
	desktop.tick_screen_share(false)
	desktop.tick_screen_share(false)
	assert desktop.screen_share.phase() == .off

	mut local_stop := invite_screen_share_test_peer(mut desktop)!
	defer { local_stop.close() }
	desktop.handle_screen_share_action(action_screen_share_approve)
	desktop.handle_screen_share_action(action_screen_share_open)
	assert desktop.tray.flyout == .share
	desktop.handle_screen_share_action(action_screen_share_stop)
	desktop.tick_screen_share(false)
	assert desktop.screen_share.phase() == .off

	mut display_blank := invite_screen_share_test_peer(mut desktop)!
	defer { display_blank.close() }
	desktop.handle_screen_share_action(action_screen_share_approve)
	desktop.display_turn_off()
	desktop.tick_screen_share(false)
	assert desktop.screen_share.phase() == .off
	desktop.display_turn_on()

	mut sleep := invite_screen_share_test_peer(mut desktop)!
	defer { sleep.close() }
	desktop.handle_screen_share_action(action_screen_share_approve)
	desktop.idle.sleep_requested = true
	desktop.tick_screen_share(false)
	assert desktop.screen_share.phase() == .off
	desktop.idle.sleep_requested = false

	mut resize := invite_screen_share_test_peer(mut desktop)!
	defer { resize.close() }
	desktop.handle_screen_share_action(action_screen_share_approve)
	desktop.canvas.physical_width = 1
	desktop.tick_screen_share(false)
	assert desktop.screen_share.phase() == .off

	mut seen := &ScreenShareTestEvents{}
	journal.scan(fn [mut seen] (event diagnosticlog.Event) {
		assert event.component == 'screen-share'
		assert event.pid == 0 && event.value == 0
		seen.kinds << event.kind
	})!
	assert seen.kinds == [diagnosticlog.Kind.screen_share_started, .screen_share_control_granted,
		.screen_share_handshake_completed, .screen_share_control_revoked, .screen_share_stopped,
		.screen_share_stopped_session_switch, .screen_share_started, .screen_share_stopped,
		.screen_share_viewer_disconnected, .screen_share_started, .screen_share_stopped,
		.screen_share_stopped_locally, .screen_share_started, .screen_share_stopped,
		.screen_share_stopped_display_privacy, .screen_share_started, .screen_share_stopped,
		.screen_share_stopped_display_privacy, .screen_share_started, .screen_share_stopped]
	path := home + '/.vinix-diagnostics/events.jsonl'
	assert os.lstat(path)!.mode & 0o777 == 0o600
	assert !os.read_file(path)!.contains('private-input')
}
