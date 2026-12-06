// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

fn C.vinix_e1000e_i219_prepare() i32
fn C.vinix_e1000e_i219_release()

__global (
	registers         map[u32]u32
	phy               map[u32]u16
	phy_page          u32
	reset_delay       u32
	read_during_reset bool
	stuck_master      bool
	mdic_error        bool
)

@[export: 'kprintf']
fn log_warning(_format &char) {}

@[export: 'vinix_e1000e_read_reg']
fn mmio_read(reg u32) u32 {
	if reset_delay != 0 { read_during_reset = true }
	return registers[reg]
}

@[export: 'vinix_e1000e_write_reg']
fn mmio_write(reg u32, value u32) {
	registers[reg] = value
	match reg {
		0 {
			if value & 4 != 0 && !stuck_master { registers[8] &= ~u32(0x80000) }
			if value & (u32(1) << 26) != 0 { reset_delay = 20000 }
		}
		0x20 {
			regnum := (value >> 16) & 31
			address := (value >> 21) & 31
			key := (if address == 1 { phy_page } else { u32(0) }) | regnum
			if mdic_error {
				registers[reg] |= 0x50000000
				return
			}
			if value & 0x04000000 != 0 {
				if address == 1 && regnum == 31 {
					phy_page = value & 0xffe0
				} else {
					phy[key] = u16(value)
				}
			}
			registers[reg] = (value & 0xffff0000) | 0x10000000 | u32(phy[key])
		}
		0x5b50 {
			if value & 0x1000 != 0 { registers[0x5b54] &= ~u32(0x400) }
		}
		else {}
	}
}

@[export: 'vinix_e1000e_delay_us']
fn delay_us(us u32) {
	if reset_delay != 0 && us >= reset_delay {
		reset_delay = 0
		registers[0] &= ~(u32(1) << 26)
		registers[0xf00] &= ~u32(0x20)
	}
}

fn fixture(firmware u32) {
	registers = {
		u32(8):      u32(0x80000)
		u32(0x5b54): firmware
	}
	phy = {
		u32(0):             u16(0x0c00)
		u32(4):             u16(1)
		u32(9):             u16(0x1800)
		u32(18):            u16(0x0200)
		u32(769 * 32 + 23): u16(1)
		u32(779 * 32 + 16): u16(0x1d74)
	}
	phy_page = 0
	reset_delay = 0
	read_during_reset = false
	stuck_master = false
	mdic_error = false
}

fn test_managed_phy_and_mac_setup() {
	fixture(0x8400)
	assert C.vinix_e1000e_i219_prepare() == 0
	assert !read_during_reset
	assert registers[0x5b54] == 0x8000
	assert registers[0x5b50] & 0x1800 == 0
	assert registers[0xf00] & 0x20 == 0
	assert registers[0x5008] & 0x80c0 == 0x80c0
	assert registers[0x5f04] & 0x1000 != 0
	assert registers[0x3828] == registers[0x3928]
	assert phy[0] == 0x1200
	assert phy[4] == 0x01e1
	assert phy[9] == 0x0200
	assert phy[18] == 0x0400
	assert phy[22] == 0x8c00
	C.vinix_e1000e_i219_release()
	assert registers[0x18] & 0x10000000 == 0
}

fn test_unmanaged_phy_exits_ulp() {
	fixture(0)
	assert C.vinix_e1000e_i219_prepare() == 0
	assert phy[769 * 32 + 23] == 0
	assert phy[770 * 32 + 17] == 0x4000
	assert phy[779 * 32 + 16] == 1
	assert registers[0xf00] & 0x20 == 0
}

fn test_failed_dma_quiesce_and_phy_transaction() {
	fixture(0x8000)
	stuck_master = true
	assert C.vinix_e1000e_i219_prepare() == -1
	assert registers[0xf00] == 0
	fixture(0x8000)
	mdic_error = true
	assert C.vinix_e1000e_i219_prepare() == -5
	assert registers[0xf00] & 0x20 == 0
	assert registers[0x0100] == 0
}
