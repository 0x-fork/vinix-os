// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module sched

// Unknown capacity remains 1024. Do not infer throughput from core numbering
// or assign invented performance ratios to x86 hybrid processors.
fn configure_cpu_capacities() {}
