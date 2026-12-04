// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module diagnosticlog

import time

#include <inttypes.h>
#include <stdio.h>

#define VINIX_DIAGNOSTIC_FORMAT "{\"version\":1,\"time_unix\":%" PRId64 ",\"uptime_ms\":%" PRId64 ",\"kind\":\"%.*s\",\"component\":\"%.*s\",\"pid\":%" PRId64 ",\"value\":%" PRId64 "%s}"

pub enum Kind {
	boot_started
	desktop_ready
	desktop_timeout
	desktop_probe_unavailable
	desktop_start_failed
	process_crash
	process_failed
	service_started
	service_start_failed
	service_exited
	service_stop_timeout
	application_request_timeout
	application_response_timeout
	application_exit_timeout
	service_reload_requested
	service_reload_failed
	service_restart_scheduled
	service_restart_exhausted
	screen_share_started
	screen_share_stopped
	screen_share_control_granted
	screen_share_control_revoked
	screen_share_clipboard_send_approved
	screen_share_clipboard_receive_approved
	screen_share_file_send_approved
	screen_share_file_receive_approved
	screen_share_audio_receive_approved
	service_check_passed
	service_check_failed
	screen_share_clipboard_send_cancelled
	screen_share_file_send_cancelled
	screen_share_file_receive_cancelled
	screen_share_audio_receive_cancelled
	screen_share_file_send_completed
	screen_share_file_receive_saved
	screen_share_audio_playback_completed
	screen_share_clipboard_send_completed
	screen_share_clipboard_receive_copied
	ipv4_trial_confirmed
	ipv4_trial_cancelled
	ipv4_trial_expired
	ipv4_trial_superseded
	ipv4_trial_restore_failed
	screen_share_clipboard_receive_cancelled
	screen_share_handshake_completed
	screen_share_stopped_locally
	screen_share_viewer_disconnected
	screen_share_stopped_session_switch
	screen_share_stopped_display_privacy
	screen_share_clipboard_send_expired
	screen_share_clipboard_receive_expired
	screen_share_file_send_expired
	screen_share_file_receive_expired
	screen_share_audio_receive_expired
	dns_static_applied
	dns_static_apply_failed
	dns_dhcp_applied
	dns_dhcp_apply_failed
	hosts_set_applied
	hosts_set_apply_failed
	hosts_remove_applied
	hosts_remove_apply_failed
	storage_map_applied
	storage_map_apply_failed
	storage_grow_applied
	storage_grow_apply_failed
	storage_remove_applied
	storage_remove_apply_failed
	ipv4_gateway_applied
	ipv4_gateway_apply_failed
	ipv4_profile_applied
	ipv4_profile_apply_failed
	screen_share_stopped_display_resize
	screen_share_handshake_timed_out
	screen_share_write_stalled
	screen_share_protocol_rejected
	screen_share_stopped_session_end
	screen_share_stopped_display_handoff
	screen_share_control_expired
	screen_share_view_expired
	screen_share_video_paused
	screen_share_video_resumed
	screen_share_view_limited
	screen_share_transfers_cancelled
	screen_share_audio_playback_failed
}

const kind_count = int(Kind.screen_share_audio_playback_failed) + 1

pub fn kind_named(name string) ?Kind {
	$for kind in Kind.values {
		if name == kind.name {
			return kind.value
		}
	}
	return none
}

pub struct Event {
pub:
	version   int    @[required]
	time_unix i64    @[required]
	uptime_ms i64    @[required]
	kind      Kind   @[required]
	component string @[required]
	pid       int    @[required]
	value     int    @[required]
	boot_id   string @[omitempty]
}

pub struct Count {
pub:
	kind  Kind
	count int
}

pub struct Summary {
pub:
	version int = 1
	events  []Count
}

pub fn event(kind Kind, component string, pid int, value int) Event {
	return Event{
		version:   1
		time_unix: time.unix_now()
		uptime_ms: time.sys_mono_now() / time.millisecond
		kind:      kind
		component: component
		pid:       pid
		value:     value
	}
}

pub fn valid_component_name(name string) bool {
	if name.len == 0 || name.len > 128 {
		return false
	}
	for b in name {
		if !(b >= `a` && b <= `z`) && !(b >= `A` && b <= `Z`) && !(b >= `0` && b <= `9`)
			&& b != `-` && b != `_` && b != `.` {
			return false
		}
	}
	return true
}

// The schema accepts component identifiers and excludes arbitrary payloads.
fn (e Event) valid() bool {
	return e.version == 1 && int(e.kind) >= 0 && int(e.kind) < kind_count
		&& valid_component_name(e.component) && e.pid >= 0
		&& e.value >= 0 && e.value <= 86400 && e.uptime_ms >= 0
		&& (e.boot_id == '' || valid_boot_id(e.boot_id))
}

pub fn json_line(e Event) string {
	if !e.valid() {
		return ''
	}
	// All strings in the schema are validated identifiers.
	// Format into a bounded buffer before publishing a record to a journal.
	kind := e.kind.str()
	mut buffer := [record_limit]u8{}
	mut suffix := [64]u8{}
	n := unsafe {
		if e.boot_id != '' {
			C.snprintf(&char(&suffix[0]), uint(suffix.len), c',"boot_id":"%.*s"',
				i32(e.boot_id.len), e.boot_id.str)
		}
		C.snprintf(&char(&buffer[0]), uint(buffer.len), &char(C.VINIX_DIAGNOSTIC_FORMAT),
			e.time_unix, e.uptime_ms, i32(kind.len), kind.str, i32(e.component.len), e.component.str,
			i64(e.pid), i64(e.value), &char(&suffix[0]))
	}
	if n <= 0 || n >= buffer.len {
		return ''
	}
	return unsafe { tos(&buffer[0], int(n)).clone() }
}

// Emit one event only for a child we reaped before taking teardown action.
pub fn process_failure(component string, pid int, wait_status int) ?Event {
	if wait_status < 0 || wait_status & 0x7f == 0x7f { return none }
	signal := wait_status & 0x7f
	if signal != 0 {
		return event(.process_crash, component, pid, signal)
	}
	code := (wait_status >> 8) & 0xff
	if code != 0 {
		return event(.process_failed, component, pid, code)
	}
	return none
}
