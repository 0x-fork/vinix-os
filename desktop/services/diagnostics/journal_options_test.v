// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

const sample_boot = '00112233-4455-4677-8899-aabbccddeeff'
const second_boot = 'fedcba98-7654-4321-a234-56789abcdef0'

fn test_timeline_requires_a_bounded_window_and_compatible_filters() {
	assert help.contains('vinix-diagnostics ${timeline_syntax}')
	valid := ['export-timeline', '1000', '1']
	for args in [['export-timeline'], ['export-timeline', '1000'],
		[...valid, '--current-boot', '--previous-boot'], [...valid, '--uptime-to-ms', '1000'],
		[...valid, '--last', '1'], [...valid, '--uptime-from-ms', '0', '--uptime-from-ms', '1']] {
		view_journal(args) or {
			assert err.msg().starts_with('usage: vinix-diagnostics ${timeline_syntax}')
			continue
		}
		assert false, 'accepted invalid timeline arguments ${args}'
	}
	for args in [['export-timeline', '-1', '1'], ['export-timeline', '999', '1'],
		['export-timeline', '1000', '129'], ['export-timeline', '1000', '0'],
		['export-timeline', '9223372036854775807', '2'],
		[...valid, '--uptime-from-ms', '9223372036854775807']] {
		view_journal(args) or {
			assert err.msg().contains('uptime') || err.msg().contains('bucket')
			continue
		}
		assert false, 'accepted unsupported timeline parameters ${args}'
	}
}

fn test_timeline_comparison_requires_one_boot_pair_and_a_bounded_window() {
	assert help.contains('vinix-diagnostics ${compare_timelines_syntax}')
	assert help.contains('vinix-diagnostics ${compare_previous_timelines_syntax}')
	prefix := ['compare-timelines', sample_boot, second_boot, '1000', '3']
	for args in [prefix[..4], [...prefix, '--previous-boot'], [...prefix, '--kind'],
		[...prefix, '--system', '--session'], [...prefix, '--uptime-to-ms', '3000'],
		[...prefix, '--uptime-from-ms', '0', '--uptime-from-ms', '1000']] {
		view_journal(args) or {
			assert err.msg().starts_with('usage: vinix-diagnostics ${compare_timelines_syntax}')
			continue
		}
		assert false, 'accepted invalid timeline comparison arguments ${args}'
	}
	for args in [['compare-timelines', sample_boot, sample_boot, '1000', '3'],
		['compare-timelines', sample_boot, second_boot.to_upper(), '1000', '3'],
		['compare-timelines', sample_boot, second_boot, '1000', '129'],
		['compare-timelines', compare_previous_selector, '9223372036854775807', '2']] {
		view_journal(args) or {
			assert err.msg().contains('UUIDs') || err.msg().contains('bucket') || err.msg().contains('uptime')
			continue
		}
		assert false, 'accepted an invalid boot pair or timeline window ${args}'
	}
}

fn test_boot_status_only_accepts_one_boot_selector() {
	assert help.contains('vinix-diagnostics ${boot_status_usage}')
	for args in [['boot-status', '--system'], ['boot-status', '--session'], ['boot-status', '--boot-id'],
		['boot-status', '--current-boot', '--previous-boot'],
		['boot-status', '--boot-id', sample_boot, '--previous-boot'], ['boot-status', '--kind', 'boot_started']] {
		view_journal(args) or {
			assert err.msg() == 'usage: vinix-diagnostics ${boot_status_usage}'
			continue
		}
		assert false, 'accepted unsupported boot status arguments ${args}'
	}
	view_journal(['boot-status', '--boot-id', sample_boot.to_upper()]) or {
		assert err.msg() == 'diagnostics --boot-id requires a canonical lowercase boot UUID'
		return
	}
	assert false, 'accepted an invalid boot status selector'
}

fn test_boot_status_comparison_rejects_scope_overrides_and_invalid_pairs() {
	assert help.contains('vinix-diagnostics ${compare_boot_status_usage}')
	for args in [['compare-boot-status', '--session'], ['compare-boot-status', '--current-boot'],
		['compare-boot-status', '--current-vs-previous', sample_boot],
		['compare-boot-status', sample_boot, second_boot, '--system'],
		['compare-boot-status', '--boot-id', sample_boot]] {
		view_journal(args) or {
			assert err.msg() == 'usage: vinix-diagnostics ${compare_boot_status_usage}'
			continue
		}
		assert false, 'accepted unsupported boot comparison arguments ${args}'
	}
	view_journal(['compare-boot-status', sample_boot.to_upper(), second_boot]) or {
		assert err.msg() == 'diagnostics compare-boot-status requires two canonical lowercase boot UUIDs'
		return
	}
	assert false, 'accepted an invalid comparison pair'
}

fn test_boot_status_history_accepts_only_one_bounded_limit() {
	assert help.contains('vinix-diagnostics ${boot_status_history_usage}')
	for args in [['boot-status-history'], ['boot-status-history', '2', '--session'],
		['boot-status-history', '2', '--boot-id', sample_boot]] {
		view_journal(args) or {
			assert err.msg() == 'usage: vinix-diagnostics ${boot_status_history_usage}'
			continue
		}
		assert false, 'accepted unsupported boot history arguments ${args}'
	}
	for invalid in ['--system', '0', '33', '+1', '1.0', '9999999999999999999999'] {
		view_journal(['boot-status-history', invalid]) or {
			assert err.msg() == 'diagnostics boot-status-history requires 1 to 32 boots'
			continue
		}
		assert false, 'accepted invalid boot history limit ${invalid}'
	}
}

fn test_retention_only_accepts_one_scope() {
	assert help.contains('vinix-diagnostics ${retention_usage}')
	for args in [['retention', '--system', '--session'], ['retention', '--session', '--session'],
		['retention', '--current-boot'], ['retention', '--boot-id', sample_boot],
		['retention', '--uptime-from-ms', '0'], ['retention', '--kind', 'boot_started'],
		['retention', '--component', 'init'], ['retention', '/tmp/journal']] {
		view_journal(args) or {
			assert err.msg() == 'usage: vinix-diagnostics ${retention_usage}'
			continue
		}
		assert false, 'accepted unsupported retention arguments ${args}'
	}
}

fn test_boot_comparison_requires_two_distinct_uuids_and_one_scope() {
	assert help.contains('vinix-diagnostics ${compare_boots_usage}')
	prefix := ['compare-boots', sample_boot, second_boot]
	for args in [['compare-boots'], ['compare-boots', sample_boot],
		[...prefix, '--system', '--session'], [...prefix, '--current-boot'],
		[...prefix, '--boot-id', sample_boot], [...prefix, '--previous-boot'],
		[...prefix, '--uptime-from-ms'], [...prefix, '--uptime-to-ms', '0', '--uptime-to-ms', '1'],
		[...prefix, '--kind', 'boot_started', '--kind', 'desktop_ready'],
		[...prefix, '--component', 'init', '--component', 'desktop'], [...prefix, sample_boot]] {
		view_journal(args) or {
			assert err.msg() == 'usage: vinix-diagnostics ${compare_boots_usage}'
			continue
		}
		assert false, 'accepted unsupported boot comparison options ${args}'
	}
	for args in [['compare-boots', 'bogus', second_boot], ['compare-boots', sample_boot, second_boot.to_upper()]] {
		view_journal(args) or {
			assert err.msg().contains('requires two canonical lowercase boot UUIDs')
			continue
		}
		assert false, 'accepted invalid boot comparison UUID ${args}'
	}
	if _ := view_journal(['compare-boots', sample_boot, sample_boot]) {
		assert false, 'accepted duplicate boot comparison UUIDs'
	} else {
		assert err.msg().contains('requires two distinct boot UUIDs')
	}
}

fn test_current_previous_comparison_rejects_explicit_uuids_and_other_selectors() {
	assert help.contains('vinix-diagnostics ${compare_previous_usage}')
	prefix := ['compare-boots', compare_previous_selector]
	for args in [[...prefix, sample_boot, second_boot], [...prefix, compare_previous_selector],
		[...prefix, '--system', '--session'], [...prefix, '--previous-boot'],
		[...prefix, '--current-boot'], [...prefix, '--boot-id', sample_boot]] {
		view_journal(args) or {
			assert err.msg() == 'usage: vinix-diagnostics ${compare_previous_usage}'
			continue
		}
		assert false, 'accepted incompatible automatic comparison arguments ${args}'
	}
	view_journal(['compare-boots', sample_boot, second_boot, compare_previous_selector]) or {
		assert err.msg() == 'usage: vinix-diagnostics ${compare_boots_usage}'
		return
	}
	assert false, 'accepted an automatic selector after explicit boot UUIDs'
}

fn test_boot_comparison_validates_uptime_bounds_independently_of_other_boot_selectors() {
	prefix := ['compare-boots', sample_boot, second_boot]
	for args in [[...prefix, '--uptime-from-ms', '-1'], [...prefix, '--uptime-to-ms', '9223372036854775808']] {
		view_journal(args) or {
			assert err.msg() == uptime_error
			continue
		}
		assert false, 'accepted invalid comparison uptime bounds'
	}
	view_journal([...prefix, '--uptime-from-ms', '2', '--uptime-to-ms', '1']) or {
		assert err.msg() == 'diagnostics uptime bounds must be nonnegative and in order'
		return
	}
	assert false, 'accepted reversed comparison uptime bounds'
}

fn test_boot_inventory_rejects_duplicate_and_unsupported_options() {
	for args in [['boots', '--system', '--session'], ['boots', '--session', '--session'],
		['boots', '--current-boot'], ['boots', '--boot-id', sample_boot],
		['boots', '--uptime-from-ms', '0'], ['boots', '--uptime-to-ms', '0'],
		['boots', '--include-retained'], ['boots', '--kind'],
		['boots', '--kind', 'boot_started', '--kind', 'desktop_ready'], ['boots', '--component'],
		['boots', '--component', 'init', '--component', 'desktop'], ['boots', '']] {
		view_journal(args) or {
			assert err.msg() == 'usage: vinix-diagnostics boots [--system|--session] [--kind KIND] [--component NAME]'
			continue
		}
		assert false, 'accepted unsupported boot inventory options ${args}'
	}
}

fn test_boot_inventory_validates_kind_and_component_filters() {
	if _ := view_journal(['boots', '--kind', '*']) {
		assert false
	} else {
		assert err.msg() == 'unknown diagnostics event kind. Run vinix-diagnostics kinds.'
	}
	if _ := view_journal(['boots', '--component', 'private/file']) {
		assert false
	} else {
		assert err.msg() == 'invalid diagnostics component filter'
	}
}

fn test_export_component_uses_the_shared_filter_syntax() {
	assert help.contains('vinix-diagnostics export ${retained_options}${component_option}${uptime_options}${export_last_option}')
	for args in [['export', '--component'], ['export', '--component', 'desktop', '--component', 'init']] {
		view_journal(args) or {
			assert err.msg() == 'usage: vinix-diagnostics export ${retained_options}${component_option}${uptime_options}${export_last_option}'
			continue
		}
		assert false, 'accepted invalid component selection ${args}'
	}
	for name in ['', '../private', 'private service'] {
		view_journal(['export', '--component', name]) or {
			assert err.msg() == 'invalid diagnostics component filter'
			continue
		}
		assert false, 'accepted invalid component name ${name}'
	}
}

fn test_export_last_is_a_single_bounded_option() {
	for args in [['export', '--last'], ['export', '--last', '1', '--last', '2'],
		['show', '--last', '1'], ['tail', '2', '--last', '1'], ['boots', '--last', '1'],
		['follow', '1', '--last', '1']] {
		view_journal(args) or {
			assert err.msg().starts_with('usage: vinix-diagnostics ')
			continue
		}
		assert false, 'accepted invalid recent export options ${args}'
	}
	for value in ['0', '257', '-1', '1.5', '', '+1', '999999999999999999999'] {
		view_journal(['export', '--last', value]) or {
			assert err.msg() == 'diagnostics export --last count must be 1 to 256'
			continue
		}
		assert false, 'accepted invalid recent export count ${value}'
	}
	view_journal(['export', '--last', '256', '--uptime-from-ms', '0']) or {
		assert err.msg() == 'diagnostics uptime bounds require --current-boot, --previous-boot or --boot-id'
		return
	}
	assert false, 'accepted unscoped recent export uptime bounds'
}

fn test_explicit_boot_requires_the_canonical_kernel_uuid_format() {
	for value in ['', sample_boot.to_upper(), sample_boot.replace('-', ''), '00112233-4455-1677-8899-aabbccddeeff',
		'00112233-4455-4677-0899-aabbccddeeff', '../boot', '${sample_boot}\n'] {
		view_journal(['show', '--boot-id', value]) or {
			assert err.msg().contains('canonical lowercase boot UUID')
			continue
		}
		assert false, 'accepted invalid boot UUID ${value}'
	}
}

fn test_explicit_boot_accepts_one_selector_in_retained_journal_commands() {
	for args in [['show', '--boot-id'], ['show', '--current-boot', '--boot-id', sample_boot],
		['export', '--boot-id', sample_boot, '--current-boot'],
		['export', '--boot-id', sample_boot, '--boot-id', sample_boot],
		['follow', '1', '--boot-id', sample_boot]] {
		view_journal(args) or {
			assert err.msg().starts_with('usage: vinix-diagnostics ')
			continue
		}
		assert false, 'accepted invalid boot selection ${args}'
	}
}

fn test_previous_boot_is_exclusive_and_limited_to_retained_journal_reads() {
	assert retained_options.contains('--previous-boot') && !journal_options.contains('--previous-boot')
	for args in [['show', '--previous-boot', '--previous-boot'],
		['show', '--previous-boot', '--current-boot'], ['show', '--current-boot', '--previous-boot'],
		['tail', '2', '--boot-id', sample_boot, '--previous-boot'],
		['export', '--previous-boot', '--boot-id', sample_boot],
		['follow', '1', '--previous-boot'], ['boots', '--previous-boot']] {
		view_journal(args) or {
			assert err.msg().starts_with('usage: vinix-diagnostics ')
			continue
		}
		assert false, 'accepted invalid previous boot selection ${args}'
	}
}

fn test_include_retained_is_a_single_follow_option() {
	for args in [['show', '--include-retained'], ['export', '--include-retained'],
		['tail', '4', '--include-retained'],
		['follow', '1', '--include-retained', '--include-retained']] {
		view_journal(args) or {
			assert err.msg().starts_with('usage: vinix-diagnostics ')
			continue
		}
		assert false, 'accepted invalid replay option ${args}'
	}
}

fn test_tail_count_is_bounded_before_journal_access() {
	if _ := view_journal(['tail']) {
		assert false, 'accepted missing tail count'
	} else {
		assert err.msg().starts_with('usage: vinix-diagnostics tail N ')
	}
	for value in ['0', '257', '-1', '1.5', '999999999999999999999', '', '+1'] {
		view_journal(['tail', value]) or {
			assert err.msg() == 'diagnostics tail count must be 1 to 256'
			continue
		}
		assert false, 'accepted invalid tail count ${value}'
	}
	view_journal(['tail', '256', '--uptime-from-ms', '0']) or {
		assert err.msg() == 'diagnostics uptime bounds require --current-boot, --previous-boot or --boot-id'
		return
	}
	assert false, 'accepted unscoped tail uptime bounds'
}
