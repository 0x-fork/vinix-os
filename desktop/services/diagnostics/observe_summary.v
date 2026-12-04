// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

const observation_summary_syntax = 'observe-summary PID [--thread TID] SECONDS'

struct ObservedStateCounts {
mut:
	running  int
	sleeping int
	stopped  int
	zombie   int
}

struct TaskObservationSummary {
	version int = 1
	samples int
mut:
	states                       ObservedStateCounts
	longest_sleeping_syscall_run int
}

fn (mut states ObservedStateCounts) include(state string) {
	match state {
		'running' { states.running++ }
		'sleeping' { states.sleeping++ }
		'stopped' { states.stopped++ }
		'zombie' { states.zombie++ }
		else {}
	}
}

struct SleepingSyscallRun {
mut:
	previous int = -1
	length   int
	longest  int
}

fn (mut run SleepingSyscallRun) include(state string, syscall_number ?int) {
	syscall := if state == 'sleeping' { syscall_number or { -1 } } else { -1 }
	if syscall < 0 {
		run.length = 0
	} else {
		run.length = if syscall == run.previous { run.length + 1 } else { 1 }
		if run.length > run.longest { run.longest = run.length }
	}
	run.previous = syscall
}

fn summarize_observation(samples []TimedTaskSnapshot) TaskObservationSummary {
	mut summary := TaskObservationSummary{ samples: samples.len }
	mut run := SleepingSyscallRun{}
	for sample in samples {
		summary.states.include(sample.task.state)
		run.include(sample.task.state, sample.task.syscall_number)
	}
	summary.longest_sleeping_syscall_run = run.longest
	return summary
}

fn observe_summary(args []string) !TaskObservationSummary {
	target, seconds := parse_observation_operands(args, 'observe-summary',
		'usage: vinix-diagnostics ${observation_summary_syntax}')!
	observation := observe_task(target, seconds, false)!
	defer {
		observation.release()
	}
	return summarize_observation(observation.samples)
}
