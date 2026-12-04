// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
@[has_globals]
module sched

import aarch64.cpu
import katomic
import memory

const warm_requested = u32(1)
const warm_parked = u32(2)
const warm_committed = u32(3)

type WarmApEntry = fn (u64)

__global (
	warm_cpu_state [memory.warm_max_cpus]u32
	warm_ap_entry WarmApEntry
)

// At scheduler entry the CPU holds no dispatcher locks. It stops running
// every old thread before acknowledging, and only touches the staged image
// once the BSP has committed. Interrupts remain masked across the handoff.
fn warmboot_checkpoint(number u64) {
	if number == 0 || number >= memory.warm_max_cpus
		|| katomic.load(&warm_cpu_state[number]) != warm_requested
		|| !katomic.cas(mut &warm_cpu_state[number], warm_requested, warm_parked) {
		return
	}
	for {
		state := katomic.load(&warm_cpu_state[number])
		if state == warm_committed {
			warm_ap_entry(number)
			panic('Warm boot secondary entry returned')
		}
		if state != warm_parked {
			return
		}
		cpu.wfe()
	}
}

// CPU 0 calls this with interrupts masked after all shutdown code that needs
// other processors has finished. A CPU which cannot reach the checkpoint
// in time never runs the bridge.
pub fn park_warm_aps() bool {
	if cpu.read_tpidr_el1() != 0 || cpu_locals.len > memory.warm_max_cpus {
		return false
	}
	for i in 1 .. cpu_locals.len {
		katomic.store(mut &warm_cpu_state[i], warm_requested)
		send_reschedule(u64(i))
	}
	started := cpu.read_cntvct_el0()
	deadline := cpu.read_cntfrq_el0() * 2
	for i in 1 .. cpu_locals.len {
		for katomic.load(&warm_cpu_state[i]) != warm_parked {
			if cpu.read_cntvct_el0() - started >= deadline {
				for j in 1 .. cpu_locals.len {
					katomic.store(mut &warm_cpu_state[j], u32(0))
				}
				cpu.sev()
				return false
			}
		}
	}
	return true
}

pub fn commit_warm_aps(entry WarmApEntry) {
	warm_ap_entry = entry
	for i in 1 .. cpu_locals.len {
		katomic.store(mut &warm_cpu_state[i], warm_committed)
	}
	cpu.sev()
}
