// SPDX-License-Identifier: GPL-2.0-or-later
module main

import time

@[c: 'pipe']
fn C.pressure_test_pipe(&i32) int

fn test_group_pressure_poll_verifies_readiness_and_respects_deadline() ! {
	mut fds := [2]i32{}
	assert C.pressure_test_pipe(&fds[0]) == 0
	defer { C.close(fds[0]) }
	mut writer := fds[1]
	defer { if writer >= 0 { C.close(writer) } }
	started := time.sys_mono_now()
	assert !poll_group_pressure(fds[0], started, 1)!
	assert time.sys_mono_now() - started >= 900 * u64(time.millisecond)
	assert C.write(writer, c'X', 1) == 1
	assert poll_group_pressure(fds[0], time.sys_mono_now(), 1)!
	mut byte := u8(0)
	assert C.read(fds[0], &byte, 1) == 1 && byte == `X`
	C.close(writer)
	writer = -1
	if _ := poll_group_pressure(fds[0], time.sys_mono_now(), 1) {
		assert false, 'accepted a closed event source'
	}
}

fn test_group_pressure_wait_limits_operands() ! {
	pid, seconds := parse_group_pressure_args(['5', '30'])!
	assert pid == 5 && seconds == 30
	for invalid in [['5'], ['0', '3'], ['five', '3'], ['5', '0'], ['5', '31'], ['5', '1', '/tmp']] {
		if _, _ := parse_group_pressure_args(invalid) {
			assert false, 'accepted ${invalid}'
		}
	}
}
