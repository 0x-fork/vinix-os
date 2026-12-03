// SPDX-License-Identifier: GPL-2.0-or-later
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

fn summarize_observation(samples []TimedTaskSnapshot) TaskObservationSummary {
	mut summary := TaskObservationSummary{ samples: samples.len }
	mut previous_syscall := -1
	mut consecutive := 0
	for sample in samples {
		match sample.task.state {
			'running' { summary.states.running++ }
			'sleeping' { summary.states.sleeping++ }
			'stopped' { summary.states.stopped++ }
			'zombie' { summary.states.zombie++ }
			else {}
		}
		syscall := if sample.task.state == 'sleeping' {
			sample.task.syscall_number or { -1 }
		} else {
			-1
		}
		if syscall < 0 {
			consecutive = 0
		} else {
			consecutive = if syscall == previous_syscall { consecutive + 1 } else { 1 }
			if consecutive > summary.longest_sleeping_syscall_run {
				summary.longest_sleeping_syscall_run = consecutive
			}
		}
		previous_syscall = syscall
	}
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
