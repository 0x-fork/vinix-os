// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module sessioncore

pub const max_services = 32
pub const service_status_header = 'NAME\tSTATE\tENABLED\tREQUESTED\tPID\n'
pub const service_status_detail_mode = 'detail'
pub const service_status_detail_header = 'NAME\tSTATE\tENABLED\tREQUESTED\tPID\tLAST_OUTCOME\tLAST_WAIT_STATUS\tRESTART_BUDGET_USED\tRESTART_LIMIT\tBACKOFF_REMAINING_MS\n'
pub const service_dependencies_header = 'vinix-service-dependencies 1\n'
pub const service_dependencies_reply_limit = 8 * 1024
pub const service_state_names = ['stopped', 'starting', 'running', 'stopping', 'backoff', 'failed']!
pub const max_service_restart_limit = 100
pub const max_service_backoff_ms = i64(60000)

pub enum Restart {
	never
	on_failure
	always
}

pub enum RestartOutcome {
	no_restart
	scheduled
	exhausted
}

pub enum ServiceState {
	stopped
	starting
	running
	stopping
	backoff
	failed
}

pub enum ServiceOperation {
	start
	terminate
	kill
}

pub enum ServiceRunRequest {
	configured
	start
	stop
}

pub enum ServiceOutcome {
	none_
	launch_failed
	wait_status
}

pub struct Service {
pub mut:
	name             Text
	executable       Text
	arguments        [16]Text
	argument_count   int
	dependencies     u32
	restart          Restart
	restart_limit    int  = 5
	restart_delay_ms i64  = 1000
	stop_timeout_ms  i64  = 5000
	enabled          bool = true
	system           bool
	run_request      ServiceRunRequest
	restart_pending  bool
	state            ServiceState
	pid              int
	failures         int
	exit_status      int
	last_outcome     ServiceOutcome
	deadline         i64
	started_at       i64
}

pub fn (v &Service) requested() bool {
	return match v.run_request {
		.configured { v.enabled }
		.start { true }
		.stop { false }
	}
}

pub struct ServiceCommand {
pub:
	index     int
	operation ServiceOperation
}

pub struct ServiceCommands {
pub mut:
	items [max_services]ServiceCommand
	count int
}

pub struct Supervisor {
pub mut:
	services [max_services]Service
	count    int
	order    [max_services]int
	stopping bool
}

pub fn (mut s Supervisor) validate() ! {
	if s.count < 0 || s.count > max_services { return error('too many services') }
	mut done := u32(0)
	for i in 0 .. s.count {
		v := s.services[i]
		if !identifier(v.name.str()) || !v.executable.str().starts_with('/') || v.argument_count < 0 || v.argument_count > 16
			|| v.restart_limit < 0 || v.restart_limit > max_service_restart_limit || v.restart_delay_ms < 100 || v.restart_delay_ms > max_service_backoff_ms || v.stop_timeout_ms < 100 || v.stop_timeout_ms > 60000 {
			return error('invalid service definition')
		}
		allowed := if s.count == 32 { ~u32(0) } else { (u32(1) << s.count) - 1 }
		if v.dependencies & ~allowed != 0 { return error('missing service dependency') }
		for j in 0 .. i {
			if s.services[j].name.str() == v.name.str() { return error('duplicate service') }
		}
	}
	for rank in 0 .. s.count {
		mut next := -1
		for i in 0 .. s.count {
			if done & (u32(1) << i) == 0 && s.services[i].dependencies & ~done == 0 {
				next = i
				break
			}
		}
		if next < 0 { return error('cyclic service dependencies') }
		s.order[rank] = next
		done |= u32(1) << next
	}
}

// In validated start order, each provider's prerequisites have already been
// considered. A running service can be unready when its own provider goes down.
pub fn (s &Supervisor) ready_service_mask() u32 {
	mut ready := u32(0)
	for rank in 0 .. s.count {
		i := s.order[rank]
		service := unsafe { &s.services[i] }
		if service.state == .running && service.requested() && !service.restart_pending
			&& service.dependencies & ~ready == 0 {
			ready |= u32(1) << i
		}
	}
	return ready
}

fn (s &Supervisor) dependencies_running(index int) bool {
	dependencies := s.services[index].dependencies
	return dependencies == 0 || dependencies & ~s.ready_service_mask() == 0
}

// Follow live consumers through the graph even if an intermediate service
// has already exited. A terminating consumer remains live until reaped.
fn (s &Supervisor) dependencies_of_live_services() u32 {
	mut dependencies := u32(0)
	for rank := s.count - 1; rank >= 0; rank-- {
		i := s.order[rank]
		service := unsafe { &s.services[i] }
		if service.state in [.running, .starting, .stopping] || dependencies & (u32(1) << i) != 0 {
			dependencies |= service.dependencies
		}
	}
	return dependencies
}

pub fn (mut s Supervisor) tick(now i64) ServiceCommands {
	mut result := ServiceCommands{}
	live_dependencies := s.dependencies_of_live_services()
	// Stop consumers before providers, including when a provider disappears.
	for rank := s.count - 1; rank >= 0; rank-- {
		i := s.order[rank]
		has_live_consumer := live_dependencies & (u32(1) << i) != 0
		if s.services[i].state == .stopping && now >= s.services[i].deadline {
			result.items[result.count] = ServiceCommand{i, .kill}
			result.count++
			s.services[i].deadline = now + s.services[i].stop_timeout_ms
		} else if s.services[i].state in [.running, .starting] && !has_live_consumer
			&& (s.stopping || s.services[i].restart_pending || !s.services[i].requested()
			|| !s.dependencies_running(i)) {
			result.items[result.count] = ServiceCommand{i, .terminate}
			result.count++
			s.services[i].state = .stopping
			s.services[i].deadline = now + s.services[i].stop_timeout_ms
		}
	}
	if s.stopping { return result }
	for rank in 0 .. s.count {
		i := s.order[rank]
		if s.services[i].requested() && s.services[i].state in [.stopped, .backoff]
			&& (!s.services[i].restart_pending || live_dependencies & (u32(1) << i) == 0)
			&& now >= s.services[i].deadline && s.dependencies_running(i) {
			result.items[result.count] = ServiceCommand{i, .start}
			result.count++
			s.services[i].restart_pending = false
			s.services[i].state = .starting
		}
	}
	return result
}

pub fn (mut s Supervisor) started(index int, pid int, now i64) RestartOutcome {
	if index < 0 || index >= s.count || s.services[index].state != .starting { return .no_restart }
	if pid <= 0 {
		// Preserve the text status's synthetic value for a failed launch.
		return s.record_outcome(index, 127, now, .launch_failed)
	}
	s.services[index].pid = pid
	s.services[index].state = .running
	s.services[index].started_at = now
	return .no_restart
}

pub fn (mut s Supervisor) exited(index int, status int, now i64) RestartOutcome {
	return s.record_outcome(index, status, now, .wait_status)
}

fn (mut s Supervisor) record_outcome(index int, status int, now i64, outcome ServiceOutcome) RestartOutcome {
	if index < 0 || index >= s.count { return .no_restart }
	intentional := s.services[index].state == .stopping || s.services[index].restart_pending
	was_running := s.services[index].state == .running
	s.services[index].pid = 0
	s.services[index].exit_status = status
	s.services[index].last_outcome = outcome
	if s.stopping || !s.services[index].requested() || intentional {
		s.services[index].state = .stopped
		s.services[index].deadline = now
		return .no_restart
	}
	if s.services[index].restart == .never || (s.services[index].restart == .on_failure && status == 0) {
		s.services[index].state = .failed
		return .no_restart
	}
	if was_running && now - s.services[index].started_at >= 60000 { s.services[index].failures = 0 }
	s.services[index].failures++
	if s.services[index].failures > s.services[index].restart_limit {
		s.services[index].state = .failed
		return .exhausted
	}
	shift := if s.services[index].failures > 6 { 6 } else { s.services[index].failures - 1 }
	delay := s.services[index].restart_delay_ms * (i64(1) << shift)
	s.services[index].deadline = now + if delay > max_service_backoff_ms { max_service_backoff_ms } else { delay }
	s.services[index].state = .backoff
	return .scheduled
}

pub fn (mut s Supervisor) enable(index int, enabled bool) ! {
	if index < 0 || index >= s.count { return error('unknown service') }
	s.services[index].enabled = enabled
	s.services[index].run_request = .configured
	if !enabled { s.services[index].restart_pending = false }
	if enabled && s.services[index].state == .failed {
		s.services[index].failures = 0
		s.services[index].deadline = 0
		s.services[index].state = .stopped
	}
}

pub fn (mut s Supervisor) request_run(index int, start bool) ! {
	if index < 0 || index >= s.count { return error('unknown service') }
	mut service := &s.services[index]
	service.run_request = if start { .start } else { .stop }
	if !start { service.restart_pending = false }
	if service.state in [.failed, .backoff] {
		service.failures = 0
		service.deadline = 0
		service.state = .stopped
	}
}

pub fn (mut s Supervisor) request_restart(index int) ! {
	s.request_run(index, true)!
	s.services[index].failures = 0
	s.services[index].restart_pending = true
}

pub fn (s &Supervisor) finished() bool {
	for i in 0 .. s.count {
		if s.services[i].pid > 0 || s.services[i].state in [.starting, .running, .stopping] {
			return false
		}
	}
	return true
}
