// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module dart

import memory

fn check_display_handoff(ok bool, step string) {
	if !ok { panic(step) }
}

pub fn display_handoff_selftest() {
	// Coherent scratch pages model just the register and table storage.
	// The production path still writes and checks every descriptor itself.
	regs := u64(memory.pmm_alloc(1))
	root_phys := u64(memory.pmm_alloc(1))
	table_phys := u64(memory.pmm_alloc(1))
	firmware_phys := u64(memory.pmm_alloc(1))
	ram := u64(memory.pmm_alloc(1))
	mut dcp := new_dart(regs, 0)
	mut piodma := new_dart(regs, 4)
	mut root := unsafe { &u64(root_phys + higher_half) }
	mut table := unsafe { &u64(table_phys + higher_half) }
	inherited_parent := table_phys | dart_pte_valid
	inherited_leaf := firmware_phys | dart_leaf_flags
	unsafe {
		root[0] = inherited_parent
		table[0] = inherited_leaf
	}
	for d in [dcp, piodma]! {
		d.write_reg(d.stream_tcr(), dart_tcr_translate_enable)
		d.write_reg(d.stream_ttbr(), u32(root_phys >> dart_ttbr_shift) | dart_ttbr_valid)
	}
	dcp.write_reg(dart_config, dart_config_lock)
	dcp.write_reg(dart_enabled_streams, 0x11)
	check_display_handoff(dcp.init_display_handoff(), 'adopt locked DCP root')
	check_display_handoff(piodma.init_display_handoff(), 'adopt locked PIODMA root')
	check_display_handoff(dcp.map_reserved(0, firmware_phys, dart_page_size), 'preserve reserved scanout leaf')
	check_display_handoff(dcp.map_new(dart_page_size, ram, dart_page_size), 'install DCP leaf')
	dcp.unmap(dart_page_size, dart_page_size)
	check_display_handoff(piodma.map_new(dart_page_size, ram, dart_page_size), 'reuse leaf on PIODMA')

	second_table := u64(dart_l2_entries) * dart_page_size
	check_display_handoff(piodma.map_new(second_table, ram, dart_page_size), 'publish new PIODMA table')
	check_display_handoff(dcp.map_new(second_table + dart_page_size, ram, dart_page_size), 'map through shared new table')
	check_display_handoff(!piodma.restore_display_tables(), 'refuse restore before retiring leaves')
	// Detect unexpected changes before removing a descriptor.
	unsafe { table[1] = firmware_phys | dart_leaf_flags }
	check_display_handoff(!piodma.retire_display_leaves(), 'refuse to clear changed leaf')
	check_display_handoff(unsafe { table[1] } == inherited_leaf, 'preserve unexpected leaf on refusal')
	unsafe { table[1] = ram | dart_leaf_flags }
	check_display_handoff(piodma.retire_display_leaves(), 'retire PIODMA leaves')
	check_display_handoff(!piodma.restore_display_tables(), 'preserve shared table while DCP still has leaves')
	check_display_handoff(dcp.retire_display_leaves(), 'retire DCP leaves')
	check_display_handoff(piodma.restore_display_tables(), 'remove empty shared table')
	check_display_handoff(dcp.restore_display_tables(), 'restore DCP tables')
	check_display_handoff(dcp.retire_display_leaves(), 'retry after shared parent removal')
	check_display_handoff(unsafe { root[0] } == inherited_parent, 'preserve inherited parent')
	check_display_handoff(unsafe { root[1] } == 0, 'detach old kernel table')
	check_display_handoff(unsafe { table[0] } == inherited_leaf, 'preserve inherited scanout mapping')
	check_display_handoff(unsafe { table[1] } == 0, 'remove old kernel leaf')
	check_display_handoff(dcp.read_reg(dart_enabled_streams) == 0x11, 'preserve inherited stream enables')

	dcp.write_reg(dart_cmd, dart_cmd_busy_bit)
	check_display_handoff(!dcp.invalidate_display_tables(), 'refuse invalidation while command register busy')
	dcp.write_reg(dart_cmd, 0)
	check_display_handoff(dcp.invalidate_display_tables(), 'invalidate after busy clears')
	check_display_handoff(dcp.read_reg(dart_stream_select) == 0xffff, 'invalidate every aliased stream')

	// An unlocked, initially bypassed SID needs the old register image
	// restored even though the removed root was never shared with firmware.
	mut private := new_dart(regs, 2)
	private.write_reg(dart_config, 0)
	private.write_reg(private.stream_tcr(), dart_tcr_bypass)
	private.write_reg(private.stream_ttbr(), u32(root_phys >> dart_ttbr_shift) | dart_ttbr_valid)
	check_display_handoff(private.init_display_handoff(), 'initialize bypassed stream')
	check_display_handoff(private.read_reg(private.stream_ttbr()) == private.encoded_root(), 'attach private root')
	check_display_handoff(private.map_new(dart_page_size, ram, dart_page_size), 'map through private root')
	check_display_handoff(private.retire_display_leaves(), 'prepare private root retirement')
	check_display_handoff(private.restore_display_tables(), 'restore private stream registers')
	check_display_handoff(private.invalidate_display_tables(), 'invalidate private stream translations')
	check_display_handoff(private.read_reg(private.stream_tcr()) == dart_tcr_bypass, 'restore bypass mode')
	check_display_handoff(private.read_reg(private.stream_ttbr()) == (u32(root_phys >> dart_ttbr_shift) | dart_ttbr_valid),
		'restore original TTBR')
	check_display_handoff(private.read_reg(dart_enabled_streams) == 0x11, 'restore prior stream enable')
	C.kprintf(c'WARMBOOT PASS display DMA retirement preserved inherited tables and scanout\n')
}
