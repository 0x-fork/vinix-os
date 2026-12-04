// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module admincli

fn test_process_thread_inventory_uses_the_callers_permissions() ! {
	command := find(['diagnostics', 'process-threads-json', '25'])!
	assert command.program == '/usr/bin/vinix-diagnostics'
	assert !command.approves
	assert command.argv(['25'], false) == ['process-threads-json', '25']
	if _ := find(['diagnostics', 'process-threads-json', '25', '--system']) {
		assert false, 'the administrative alias accepted a scope override'
	}
}

fn test_thread_observation_runs_as_the_caller_with_fixed_operands() ! {
	command := find(['diagnostics', 'observe-threads-summary', '25', '10'])!
	assert command.program == '/usr/bin/vinix-diagnostics'
	assert !command.approves
	assert command.argv(['25', '10'], false) == ['observe-threads-summary', '25', '10']
	if _ := find(['diagnostics', 'observe-threads-summary', '25', '10', '--system']) {
		assert false, 'the administrative alias accepted a scope override'
	}
}
