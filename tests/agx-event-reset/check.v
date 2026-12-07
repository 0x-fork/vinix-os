// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
import os

fn require(ok bool, text string) ! { if !ok { return error(text) } }
fn body(source string, name string) !string {
	for line in source.split_into_lines() {
		if line.len == 0 || line[0].is_space() || !line.contains(' ' + name + '(') || !line.ends_with(' {') { continue }
		start := source.index(line) or { return error(name) }; end := source.index_after('\n}\n', start) or { return error(name) }
		return source[start..end + 3]
	}
	return error('missing C definition: ' + name)
}
fn compact(source string) string { return source.bytes().filter(!it.is_space()).bytestr() }
fn ordered(code string, tokens []string) ! {
	mut cursor := 0
	for token in tokens { position := code.index_after(token, cursor) or { return error(token) }; cursor = position + token.len }
}
// Inline only compiler return temporaries after removing deferred unlocks.
// Every temporary must be consumed by the very next return, without effects.
fn shape(source string) !string {
	mut code := source
	for target in ['em->lock', 'owned->lock', 'gpu__agx__event__gpu_event_mgr.lock'] {
		code = code.replace('\tklock__Lock__acquire(&' + target + ');\n', '')
		for depth in 1 .. 12 {
			indent := '\t'.repeat(depth)
			code = code.replace(indent + '{\n' + indent + '\tklock__Lock__release(&' + target + ');\n' + indent + '}\n', '')
		}
	}
	lines := code.split_into_lines(); mut out := []string{}; mut i := 0
	for i < lines.len {
		line := lines[i].trim_space()
		if line.contains(' = ') {
			name := line.all_before(' = ').all_after_last(' ')
			if name.starts_with('_t') && name[2..].len != 0 && name[2..].bytes().all(it.is_digit()) {
				require(i + 1 < lines.len && lines[i + 1].trim_space() == 'return ' + name + ';', 'return temporary has another lifetime')!
				out << 'return ' + line.all_after(' = '); i += 2; continue
			}
		}
		out << lines[i]; i++
	}
	return out.join('\n')
}
fn matches_at(source string, index int, prefix string) bool {
	if index + prefix.len > source.len { return false }
	for n, b in prefix { if source[index + n] != b { return false } }
	return true
}
fn discard_paths(source string) string {
	mut out := []u8{}; mut i := 0
	for i < source.len {
		if matches_at(source, i, '__discard_') && i + 10 < source.len && source[i + 10].is_digit() {
			mut end := i + 10; for end < source.len && source[end].is_digit() { end++ }
			assert source[end] == `_`; out << '__discard_PATH'.bytes(); i = end
		} else { out << source[i]; i++ }
	}
	return out.bytestr()
}
fn compare(current string, old string) ! {
	p := 'gpu__agx__event__'; manager := p + 'gpu_event_mgr'
	mut restored := current
	for suffix in ['EventManager__alloc_stamp', 'EventManager__get_stamp_addr', 'EventManager__get_fw_stamp_addr',
		'EventManager__next_stamp_value', 'EventManager__scan_completions', 'configure_event_manager', 'event_manager_ready'] {
		name := p + suffix; code := body(current, name)!; baseline := body(old, name)!
		require(code.count('klock__Lock__acquire(') == 1 && code.count('klock__Lock__release(') >= 1, 'one permanent lock: ' + name)!
		ordered(code, ['klock__Lock__acquire(', if suffix == 'configure_event_manager' || suffix == 'event_manager_ready' { manager + '.initialized' } else { 'em->initialized' }])!
		mut a := shape(code)!; b := shape(baseline)!
		if suffix.contains('get_') {
			require(code.contains('EventManager* owned = em;'), 'getter aliases original record, never copies its lock')!
			a = a.replace('\t' + p + 'EventManager* owned = em;\n', '')
		}
		if suffix == 'EventManager__next_stamp_value' {
			a = a.replace('if (v_index >= ' + p + 'max_stamps)', 'if (!em->initialized || (v_index >= ' + p + 'max_stamps))')
			a = a.replace('if (!em->initialized || !(em->stamps', 'if (!(em->stamps')
		}
		if suffix == 'configure_event_manager' {
			require(!code.contains(manager + ' ='), 'configuration never overwrites the lock')!
			ordered(code, ['if (' + manager + '.initialized)', 'return _t1;', 'memset(', 'katomic__store_T_u32(', manager + '.stamps[', manager + '.stamp_base =', manager + '.initialized = true;'])!
			guard := '\tif (' + manager + '.initialized) {\nreturn \t\tfalse;\n\t}\n'
			require(a.contains(guard), 'active replacement guard')!; a = a.replace(guard, '')
			start := a.index('\n\t{\n\t\tu32 i =') or { return error('metadata reset loop') }
			end := a.index_after(manager + '.initialized = true;', start) or { return error('publish readiness') }
			tail := a[start..end + (manager + '.initialized = true;').len]
			expected := '{ u32 i = (u32)(0); for (; i < ' + p + 'max_stamps; i++) { ' + manager + '.stamps[v_fixed_index(i, 128)] = (' + p + 'StampState){.fence = NULL}; } } ' +
				manager + '.stamp_base = stamp_va; ' + manager + '.stamp_phys = stamp_phys; ' + manager + '.fw_stamp_base = fw_stamp_va; ' + manager + '.fw_stamp_phys = fw_stamp_phys; ' + manager + '.initialized = true;'
			require(compact(tail) == compact(expected), 'only metadata fields reset; initialized publishes last')!
			old_assignment := baseline.split_into_lines().filter(it.starts_with('\t' + manager + ' ='))
			require(old_assignment.len == 1, 'baseline initialization')!
			a = a.replace(tail, '\n' + old_assignment[0])
		}
		require(compact(a) == compact(b), 'only checked event synchronization differs: ' + name)!
		restored = restored.replace(code, baseline)
	}
	require(discard_paths(restored) == discard_paths(old), 'all other generated C, layouts, allocations, reset and backing ownership unchanged')!
}
fn main() {
	assert os.args.len == 4 && os.args[1] in ['--native', '--selftest']
	current := os.read_file(os.args[2])!; old := os.read_file(os.args[3])!
	compare(current, old)!
	println('Event reset native C: seven exact synchronization changes; whole remaining kernel C, layouts, allocations and backing teardown match baseline.')
	if os.args[1] == '--selftest' {
		for pair in [['klock__Lock__acquire(&em->lock);', '/* missing operation lock */'],
			['klock__Lock__release(&owned->lock);', '/* missing getter unlock */'],
			['EventManager* owned = em;', 'EventManager* owned = NULL;'],
			['if (gpu__agx__event__gpu_event_mgr.initialized)', 'if (false)'],
			['gpu__agx__event__gpu_event_mgr.stamp_phys = stamp_phys;', 'gpu__agx__event__gpu_event_mgr.stamp_phys = 0;'],
			['u32 value = (em->stamps', 'u32 value = 1 + (em->stamps'],
			['gpu__agx__event__gpu_event_mgr.initialized = false;', 'gpu__agx__event__gpu_event_mgr.initialized = true;']] {
			changed := current.replace(pair[0], pair[1]); require(changed != current, 'mutation anchor')!
			if _ := compare(changed, old) { panic('accepted event lifetime mutation') }
		}
		println('Event reset C checker: seven lock/alias/guard/base/counter/reset mutations rejected.')
	}
}
