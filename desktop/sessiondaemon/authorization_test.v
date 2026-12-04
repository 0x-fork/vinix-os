// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module sessiondaemon

import desktop.sessionipc
import desktop.sessioncore

fn test_notification_cancellation_uses_kernel_peer_identity() {
	mut daemon := &SessionDaemon{}
	defer { unsafe { free(daemon) } }
	peer := sessionipc.SessionCredentials{pid: C.getpid(), uid: C.getuid(), gid: C.getgid()}
	other := sessionipc.SessionCredentials{pid: peer.pid + 1, uid: peer.uid, gid: peer.gid}
	// Encoded key/title/body/urgency/progress/action, using the real wire parser.
	post := 'notify\t616e64726f69643a3432\t54657374\t426f6479\t31\t2d31\t'
	assert daemon.handle(peer, post, false)! == 'ok'
	assert daemon.handle(other, post, false)! == 'ok'
	assert daemon.handle(peer, 'notify.cancel\t616e64726f69643a3432', false)! == 'ok'
	assert daemon.notifications.items[0].dismissed
	assert !daemon.notifications.items[1].dismissed
	assert daemon.handle(peer, 'notify.cancel\t616e64726f69643a3432', false)! == 'ok'
	assert !daemon.notifications.items[1].dismissed
}

fn test_every_authorized_operation_has_one_direct_handler() {
	assert session_routes.len == int(sessioncore.SessionOperation.service_dependencies) + 1
	for i, route in session_routes {
		assert int(route.operation) == i
		assert route.raw_payload == (route.operation == .clipboard_offer)
	}
	mut daemon := &SessionDaemon{}
	defer { unsafe { free(daemon) } }
	mut request := &SessionRequest{}
	defer { unsafe { free(request) } }
	if _ := session_routes[0].handler(mut daemon, mut request) {
		assert false, 'the invalid operation must never dispatch successfully'
	}
}

fn test_broker_selector_filters_run_before_argument_decoding_or_side_effects() {
	mut daemon := &SessionDaemon{}
	defer { unsafe { free(daemon) } }
	peer := sessionipc.SessionCredentials{ pid: C.getpid(), uid: C.getuid(), gid: C.getgid() }
	// These have the right shape but invalid encoded arguments. Domain denial
	// must happen before unfield(), file access, queuing or a settings handler.
	for request in ['settings.set\tzz', 'policy.set\tzz', 'service.import\tzz\tzz\tzz',
		'exchange.grant\tzz', 'dialog.result\tzz\tzz\tzz', 'service.authorized\tzz\tzz'] {
		mut denied := false
		daemon.handle(peer, request, false) or {
			assert err.msg().starts_with('compositor/') || err.msg() == 'auth-service/services/manage'
			denied = true
		}
		assert denied
		assert daemon.queue_count == 0 && !daemon.changed && !daemon.stop
	}
	assert daemon.handle(peer, 'ping', false)! == 'ok'
	daemon.policy.clipboard_apps = false
	for request in ['clipboard.offer\t0\t0\tzz', 'clipboard.read\tzz', 'clipboard.request',
		'exchange.take'] {
		mut denied := false
		daemon.handle(peer, request, false) or {
			assert err.msg().starts_with('application/')
			denied = true
		}
		assert denied && daemon.queue_count == 0
	}
	for request in ['sbp/selectors/register\tzz', 'clipboard.*\tzz', 'ping\tzz'] {
		if _ := daemon.handle(peer, request, false) {
			assert false, 'unknown or malformed operation reached a handler'
		}
	}
}

fn test_pid_equality_never_grants_the_compositor_domain() {
	mut daemon := &SessionDaemon{}
	defer { unsafe { free(daemon) } }
	peer := sessionipc.SessionCredentials{ pid: C.getpid(), uid: C.getuid(), gid: C.getgid() }
	// Identical credentials on the public transport, including a reused PID,
	// must not gain authority before or after a trusted attach.
	for _ in 0 .. 2 {
		for request in ['attach', 'history', 'take', 'shutdown', 'policy.set\tzz'] {
			if _ := daemon.handle(peer, request, false) {
				assert false, 'public connection gained compositor authority'
			}
		}
		assert daemon.handle(peer, 'attach', true)! == 'ok'
		assert daemon.handle(peer, 'take', true)! == 'empty'
		assert !daemon.stop
	}
}

fn test_desktop_health_tracks_only_trusted_compositor_polls() ! {
	mut daemon := &SessionDaemon{}
	defer { unsafe { free(daemon) } }
	peer := sessionipc.SessionCredentials{ pid: C.getpid(), uid: C.getuid(), gid: C.getgid() }
	assert daemon.desktop_health(100) == .unavailable
	daemon.desktop_started_ms = 100
	assert daemon.desktop_health(100) == .starting
	assert daemon.desktop_health(5099) == .starting
	assert daemon.desktop_health(5100) == .stalled
	assert daemon.handle(peer, 'attach', true)! == 'ok'
	assert daemon.handle(peer, 'ping', true)! == 'ok'
	if _ := daemon.handle(peer, 'take', false) {
		assert false, 'public caller refreshed the compositor heartbeat'
	}
	assert daemon.desktop_polled_ms == 0
	assert daemon.handle(peer, 'take', true)! == 'empty'
	last := daemon.desktop_polled_ms
	assert last > 0
	assert daemon.desktop_health(last + 4999) == .responsive
	assert daemon.desktop_health(last + 5000) == .stalled
	assert daemon.desktop_health(last - 1) == .unavailable
	daemon.stop = true
	assert daemon.desktop_health(last) == .unavailable
}

fn test_authorized_handler_refuses_system_services_and_preserves_state_on_failed_publication() ! {
	mut daemon := &SessionDaemon{ home: '/dev/null' }
	defer { unsafe { free(daemon) } }
	daemon.supervisor.count = 1
	daemon.supervisor.services[0] = sessioncore.Service{
		name: sessioncore.text('test.service')!
		executable: sessioncore.text('/bin/sleep')!
		system: true
		state: .failed
		failures: 3
		run_request: .stop
	}
	mut request := &SessionRequest{}
	defer { unsafe { free(request) } }
	request.message.fields[2].set('test.service')!
	for verb in ['start', 'restart'] {
		request.message.fields[1].set(verb)!
		if _ := session_handle_service_authorized(mut daemon, mut request) {
			assert false, 'auth service modified a system service'
		}
	}
	daemon.supervisor.services[0].system = false
	before := daemon.supervisor.services[0]
	if _ := daemon.set_service_enabled(0, true) {
		assert false, 'invalid home accepted the new service snapshot'
	}
	assert daemon.supervisor.services[0] == before
}

fn test_detailed_service_status_uses_the_same_account_and_a_read_only_backoff_sample() ! {
	mut daemon := &SessionDaemon{}
	defer { unsafe { free(daemon) } }
	const_wait := 23 << 8
	deadline := sessionipc.monotonic_millis() + 10_000
	daemon.supervisor.services[0] = sessioncore.Service{
		name: sessioncore.text('test.service')!
		state: .backoff
		exit_status: const_wait
		last_outcome: .wait_status
		failures: 2
		deadline: deadline
	}
	daemon.supervisor.count = 1
	uid := C.getuid()
	owner := sessionipc.SessionCredentials{ pid: C.getpid(), uid: uid }
	other := sessionipc.SessionCredentials{ pid: C.getpid(), uid: uid + 1 }
	request := 'service.status\t64657461696c'
	if _ := daemon.handle(other, request, false) {
		assert false, 'another account read the detailed service status'
	}
	for malformed in ['service.status\t6f74686572', request + '\t31'] {
		if _ := daemon.handle(owner, malformed, false) {
			assert false, 'accepted an invalid detailed service status request'
		}
	}
	legacy := daemon.handle(owner, 'service.status', false)!
	defer { unsafe { legacy.free() } }
	assert legacy == sessioncore.service_status_header + 'test.service\tbackoff\t1\t1\t0\n'
	reply := daemon.handle(owner, request, false)!
	defer { unsafe { reply.free() } }
	prefix := sessioncore.service_status_detail_header + 'test.service\tbackoff\t1\t1\t0\twait_status\t${const_wait}\t2\t5\t'
	assert reply.starts_with(prefix) && reply.ends_with('\n')
	assert sessioncore.number(reply[prefix.len..reply.len - 1], 0, 10_000)! > 0
	assert daemon.supervisor.services[0].deadline == deadline && !daemon.changed
}

fn test_service_dependencies_are_same_account_and_report_transitive_readiness() ! {
	mut daemon := &SessionDaemon{}
	defer { unsafe { free(daemon) } }
	mut supervisor := unsafe { &daemon.supervisor }
	supervisor.count = 3
	supervisor.services[0] = sessioncore.Service{
		name: sessioncore.text('consumer')!
		executable: sessioncore.text('/bin/service')!
		dependencies: 2
	}
	supervisor.services[1] = sessioncore.Service{
		name: sessioncore.text('bridge')!
		executable: sessioncore.text('/bin/service')!
		dependencies: 4
		state: .running
	}
	supervisor.services[2] = sessioncore.Service{
		name: sessioncore.text('provider')!
		executable: sessioncore.text('/bin/service')!
		enabled: false
	}
	supervisor.validate()!
	uid := C.getuid()
	owner := sessionipc.SessionCredentials{pid: C.getpid(), uid: uid}
	other := sessionipc.SessionCredentials{pid: C.getpid(), uid: uid + 1}
	request := 'service.dependencies\t636f6e73756d6572'
	if _ := daemon.handle(other, request, false) {
		assert false, 'another account received service dependency data'
	}
	for malformed in ['service.dependencies', 'service.dependencies\t3a', 'service.dependencies\t6d697373696e67',
		request + '\t31'] {
		if _ := daemon.handle(owner, malformed, false) { assert false, malformed }
	}
	blocked := daemon.handle(owner, request, false)!
	defer { unsafe { blocked.free() } }
	prefix := sessioncore.service_dependencies_header + 'consumer\tstopped\t1\t1\nbridge\trunning\t1\t'
	assert blocked == prefix + '0\n'
	supervisor.services[2].run_request = .start
	supervisor.services[2].state = .running
	ready := daemon.handle(owner, request, false)!
	defer { unsafe { ready.free() } }
	assert ready == prefix + '1\n'
	assert !daemon.changed && supervisor.services[0].state == .stopped
}
