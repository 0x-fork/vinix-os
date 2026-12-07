// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
import os

fn body(code string, name string) !string {
	start := code.index('pub fn ' + name) or { return error(name) }
	end := code.index_after('\n}\n', start) or { return error(name) }; return code[start..end + 3]
}
fn main() {
	assert os.args.len == 4, 'counterexamples RUNNER BASELINE_EVENT FRESH_EXTERNAL_OUTPUT'
	repo := os.real_path(os.join_path(os.dir(@FILE), '../..')); output := os.abs_path(os.args[3])
	assert !output.starts_with(repo + '/') && !os.exists(output); os.mkdir_all(output)!
	current := os.read_file(repo + '/kernel/gpu/agx/event/event.v')!; old := os.read_file(os.args[2])!
	for index, pair in [
		['0', '(mut em EventManager) alloc_stamp(', 'AddressSanitizer: SEGV'],
		['6', '(mut em EventManager) set_fence(', 'reset metadata must remain empty'],
		['7', '(mut em EventManager) set_expected(', 'reset metadata must remain empty'],
		['8', '(em &EventManager) get_stamp_addr(', 'address query must serialize with reset'],
		['9', '(em &EventManager) get_fw_stamp_addr(', 'address query must serialize with reset'],
		['10', 'event_manager_ready(', 'readiness query must serialize with reset'],
		['13', 'configure_event_manager(', 'configuration must not replace an initialized manager'],
		['14', 'configure_event_manager(', 'configuration must acquire the existing event lock'],
	] {
		file := output + '/case-' + index.str()
		code := current.replace(body(current, pair[1])!, body(old, pair[1])!); assert code != current
		os.write_file(file + '.v', code)!
		os.setenv('AGX_EVENT_RESET_BINARY', file + '.bin', true)
		mut p := os.new_process(os.args[1]); p.set_args(['--source', file + '.v', '--case', pair[0]])
		p.set_redirect_stdio_merged(); p.run(); out := p.stdout_slurp(); p.wait(); status := p.code; p.close()
		os.write_file(file + '.log', out)!
		assert status != 0 && os.is_file(file + '.bin') && out.contains(pair[2]), file
		println('Case ' + index.str() + ': compiled; designated event reset lifetime failure rejected')
	}
}
