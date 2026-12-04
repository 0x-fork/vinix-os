// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module diagnosticlog

fn test_service_check_kinds_keep_legacy_ordinals() {
	legacy := stored_kind('26') or { panic('missing legacy kind') }
	assert legacy == .screen_share_audio_receive_approved
	for kind in [Kind.service_check_passed, .service_check_failed] {
		line := json_line(event(kind, 'sshd', 0, 0))
		record := decode_record(line, ScanOptions{}) or { panic('missing check record') }
		assert record.kind == kind && record.component == 'sshd' && record.pid == 0 && record.value == 0
	}
}

fn test_screen_share_handshake_preserves_existing_kind_ordinals() {
	legacy := stored_kind('43') or { panic('missing legacy clipboard kind') }
	assert legacy == .screen_share_clipboard_receive_cancelled
	kind := kind_named('screen_share_handshake_completed') or { panic('missing handshake kind') }
	line := json_line(event(kind, 'screen-share', 0, 0))
	record := decode_record(line, ScanOptions{}) or { panic('missing handshake record') }
	assert record.kind == kind && record.component == 'screen-share' && record.pid == 0 && record.value == 0
}

fn test_screen_share_stop_reasons_preserve_existing_kind_ordinals() {
	legacy := stored_kind('44') or { panic('missing legacy handshake kind') }
	assert legacy == .screen_share_handshake_completed
	for name in ['screen_share_stopped_locally', 'screen_share_viewer_disconnected',
		'screen_share_stopped_session_switch', 'screen_share_stopped_display_privacy'] {
		kind := kind_named(name) or { panic('missing screen share stop kind') }
		line := json_line(event(kind, 'screen-share', 0, 0))
		record := decode_record(line, ScanOptions{}) or { panic('missing stop record') }
		assert record.kind == kind && record.component == 'screen-share' && record.pid == 0 && record.value == 0
	}
}

fn test_screen_share_transfer_expiry_preserves_existing_kind_ordinals() {
	legacy := stored_kind('48') or { panic('missing legacy display privacy kind') }
	assert legacy == .screen_share_stopped_display_privacy
	file_receive := stored_kind('52') or { panic('missing legacy file receive expiry kind') }
	assert file_receive == .screen_share_file_receive_expired
	for name in ['screen_share_clipboard_send_expired', 'screen_share_clipboard_receive_expired',
		'screen_share_file_send_expired', 'screen_share_file_receive_expired',
		'screen_share_audio_receive_expired'] {
		kind := kind_named(name) or { panic('missing screen sharing expiry kind') }
		line := json_line(event(kind, 'screen-share', 0, 0))
		record := decode_record(line, ScanOptions{}) or { panic('missing expiry record') }
		assert record.kind == kind && record.component == 'screen-share' && record.pid == 0 && record.value == 0
	}
}

fn test_managed_dns_outcomes_preserve_existing_kind_ordinals() {
	legacy := stored_kind('53') or { panic('missing legacy audio receive expiry kind') }
	assert legacy == .screen_share_audio_receive_expired
	for name in ['dns_static_applied', 'dns_static_apply_failed', 'dns_dhcp_applied',
		'dns_dhcp_apply_failed'] {
		kind := kind_named(name) or { panic('missing managed DNS outcome kind') }
		line := json_line(event(kind, 'dns-profile', 0, 0))
		record := decode_record(line, ScanOptions{}) or { panic('missing managed DNS outcome record') }
		assert record.kind == kind && record.component == 'dns-profile' && record.pid == 0 && record.value == 0
	}
}

fn test_managed_hosts_outcomes_preserve_existing_kind_ordinals() {
	for index, kind in [Kind.dns_static_applied, .dns_static_apply_failed, .dns_dhcp_applied,
		.dns_dhcp_apply_failed] {
		legacy := stored_kind((54 + index).str()) or { panic('missing legacy DNS outcome kind') }
		assert legacy == kind
	}
	for name in ['hosts_set_applied', 'hosts_set_apply_failed', 'hosts_remove_applied',
		'hosts_remove_apply_failed'] {
		kind := kind_named(name) or { panic('missing managed hosts outcome kind') }
		line := json_line(event(kind, 'hosts-mapping', 0, 0))
		record := decode_record(line, ScanOptions{}) or { panic('missing managed hosts outcome record') }
		assert record.kind == kind && record.component == 'hosts-mapping' && record.pid == 0 && record.value == 0
	}
}

fn test_storage_mapping_outcomes_preserve_existing_kind_ordinals() {
	for index, kind in [Kind.hosts_set_applied, .hosts_set_apply_failed, .hosts_remove_applied,
		.hosts_remove_apply_failed] {
		legacy := stored_kind((58 + index).str()) or { panic('missing legacy hosts outcome kind') }
		assert legacy == kind
	}
	for name in ['storage_map_applied', 'storage_map_apply_failed', 'storage_grow_applied',
		'storage_grow_apply_failed', 'storage_remove_applied', 'storage_remove_apply_failed'] {
		kind := kind_named(name) or { panic('missing storage mapping outcome kind') }
		line := json_line(event(kind, 'storage-mapping', 0, 0))
		record := decode_record(line, ScanOptions{}) or { panic('missing storage mapping outcome record') }
		assert record.kind == kind && record.component == 'storage-mapping' && record.pid == 0 && record.value == 0
	}
}

fn test_immediate_ipv4_outcomes_preserve_trial_and_storage_ordinals() {
	trial := stored_kind('42') or { panic('missing legacy IPv4 trial kind') }
	assert trial == .ipv4_trial_restore_failed
	for index, kind in [Kind.storage_map_applied, .storage_map_apply_failed, .storage_grow_applied,
		.storage_grow_apply_failed, .storage_remove_applied, .storage_remove_apply_failed] {
		legacy := stored_kind((62 + index).str()) or { panic('missing legacy storage outcome kind') }
		assert legacy == kind
	}
	for index, name in ['ipv4_gateway_applied', 'ipv4_gateway_apply_failed', 'ipv4_profile_applied',
		'ipv4_profile_apply_failed'] {
		kind := kind_named(name) or { panic('missing immediate IPv4 outcome kind') }
		ordinal := stored_kind((68 + index).str()) or { panic('missing immediate IPv4 outcome ordinal') }
		assert ordinal == kind
		line := json_line(event(kind, 'ipv4-apply', 0, 0))
		record := decode_record(line, ScanOptions{}) or { panic('missing immediate IPv4 outcome record') }
		assert record.kind == kind && record.component == 'ipv4-apply' && record.pid == 0 && record.value == 0
		record.release_decoded()
		unsafe { line.free() }
	}
}

fn test_screen_share_display_resize_kind_keeps_the_legacy_tail_ordinal() {
	legacy := stored_kind('71') or { panic('missing legacy IPv4 profile outcome') }
	assert legacy == .ipv4_profile_apply_failed
	resize := kind_named('screen_share_stopped_display_resize') or {
		panic('missing framebuffer resize stop kind')
	}
	ordinal := stored_kind('72') or { panic('missing framebuffer resize stop ordinal') }
	assert ordinal == resize
}

fn test_screen_share_connection_events_preserve_previous_stop_ordinals() {
	legacy := stored_kind('72') or { panic('missing framebuffer resize stop ordinal') }
	assert legacy == .screen_share_stopped_display_resize
	for index, name in ['screen_share_handshake_timed_out', 'screen_share_write_stalled',
		'screen_share_protocol_rejected', 'screen_share_stopped_session_end',
		'screen_share_stopped_display_handoff', 'screen_share_control_expired', 'screen_share_view_expired',
		'screen_share_video_paused', 'screen_share_video_resumed', 'screen_share_view_limited',
		'screen_share_transfers_cancelled', 'screen_share_audio_playback_failed'] {
		kind := kind_named(name) or { panic('missing screen share connection kind') }
		ordinal := stored_kind((73 + index).str()) or { panic('missing screen share connection ordinal') }
		assert ordinal == kind
		line := json_line(event(kind, 'screen-share', 0, 0))
		record := decode_record(line, ScanOptions{}) or { panic('missing screen share connection record') }
		assert record.kind == kind && record.component == 'screen-share' && record.pid == 0 && record.value == 0
		record.release_decoded()
		unsafe { line.free() }
	}
}
