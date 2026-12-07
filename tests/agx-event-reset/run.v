// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
import os

fn checks() !int {
	repo := os.real_path(os.join_path(os.dir(@FILE), '../..'))
	mut source := repo + '/kernel/gpu/agx/event/event.v'; mut selected := -1
	for i := 1; i < os.args.len; i += 2 {
		assert i + 1 < os.args.len
		match os.args[i] {
			'--source' { source = os.args[i + 1] }
			'--case' { selected = os.args[i + 1].int(); assert selected >= 0 && selected <= 14 }
			else { panic('run [--source EVENT_SOURCE] [--case 0..14]') }
		}
	}
	scratch := os.join_path(os.temp_dir(), 'vinix-agx-event-reset-${os.getpid()}')
	assert !os.exists(scratch); os.mkdir_all(scratch)!
	defer { os.rmdir_all(scratch) or { panic(err) } }
	os.cp_all(repo + '/tests/agx-event-reset/fixture', scratch, false)!
	os.cp(source, scratch + '/event/production.v')!
	os.cp_all(repo + '/tests/agx-file-close/fixture/klock', scratch + '/klock', false)!
	os.cp_all(repo + '/tests/agx-g13-failure/fixture/katomic', scratch + '/katomic', false)!
	os.mkdir_all(scratch + '/drm')!
	os.cp_all(repo + '/tests/agx-event/fixture/drm/syncobj', scratch + '/drm/syncobj', false)!
	os.write_file(scratch + '/main.v', 'import event\nfn main() { event.check_reset_races(' + selected.str() + ') }\n')!
	mut flags := ['-nocache', '-no-parallel', '-gc', 'none', '-manualfree', '-cc', 'cc', '-enable-globals',
		'-path', scratch + '|@vlib|@vmodules', '-cflags', '-fsanitize=address,undefined -fno-omit-frame-pointer',
		'-ldflags', '-fsanitize=address,undefined', '-o', scratch + '/test', scratch + '/main.v']
	mut build := os.new_process(os.getenv_opt('V') or { 'v' }); build.set_args(flags); build.run(); build.wait()
	if build.code != 0 { return build.code }
	if path := os.getenv_opt('AGX_EVENT_RESET_C') {
		flags[flags.len - 2] = path
		mut c := os.new_process(os.getenv_opt('V') or { 'v' }); c.set_args(flags); c.run(); c.wait()
		if c.code != 0 { return c.code }
	}
	if path := os.getenv_opt('AGX_EVENT_RESET_BINARY') { os.cp(scratch + '/test', path)! }
	mut test := os.new_process(scratch + '/test'); test.run(); test.wait(); return test.code
}
fn main() { code := checks() or { panic(err) }; exit(code) }
