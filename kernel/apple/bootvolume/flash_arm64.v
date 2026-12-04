// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module bootvolume

import aarch64.kio
import aarch64.pmgr
import aarch64.timer
import apple.bootvolume.nvram
import apple.spi_keyboard.spicore
import devicetree
import memory

// m1n1 enables this partition in the Apple SPI1 device tree after checking
// the firmware-provided range. Access is confined to that range.
const nvram_start = u32(0x700000)
const nvram_limit = u32(0x800000)
const page_size = 256

struct Flash {
mut:
	spi  spicore.Spi_keyboard
	size u32
}

fn compatible(node &devicetree.DTNode, name string) bool {
	names := devicetree.get_string_list(node, 'compatible') or { return false }
	defer { unsafe { names.free() } }
	return name in names
}

fn first_region(node &devicetree.DTNode) ?devicetree.DTReg {
	regions := devicetree.get_translated_reg_ranges(node)?
	defer { unsafe { regions.free() } }
	if regions.len != 1 { return none }
	return regions[0]
}

fn domain(node &devicetree.DTNode, depth int) bool {
	if depth >= 8 { return false }
	_ := devicetree.get_property(node, 'power-domains') or { return true }
	handles := devicetree.get_u32_array(node, 'power-domains') or { return false }
	defer { unsafe { handles.free() } }
	if handles.len == 0 || handles.len > 4 { return false }
	for handle in handles {
		power := devicetree.find_phandle(handle) or { return false }
		parent := power.parent
		if parent == unsafe { nil } || !compatible(parent, 'apple,t8103-pmgr')
			|| !compatible(power, 'apple,pmgr-pwrstate')
			|| devicetree.get_u32(power, '#power-domain-cells') or { u32(1) } != 0 {
			return false
		}
		window := first_region(parent) or { return false }
		reg := devicetree.get_u32_array(power, 'reg') or { return false }
		defer { unsafe { reg.free() } }
		if reg.len != 2 || reg[0] & 3 != 0 || reg[1] != 4
			|| !domain(power, depth + 1) || !pmgr.enable_region(window.base, window.size, reg[0]) {
			return false
		}
	}
	return true
}

fn spi_read(_ voidptr, address u64) u32 {
	return kio.mmin32(unsafe { &u32(address) })
}

fn spi_write(_ voidptr, address u64, value u32) {
	kio.mmout32(unsafe { &u32(address) }, value)
}

fn spi_now(_ voidptr) u64 {
	return timer.get_us()
}

fn spi_delay(_ voidptr, us u32) {
	timer.busywait_us(us)
}

fn discover_flash(mut flash Flash) bool {
	root := devicetree.find_node('/') or { return false }
	if !compatible(root, 'apple,t8103') { return false }
	aliases := devicetree.find_node('/aliases') or { return false }
	path := devicetree.get_string_prop(aliases, 'nvram') or { return false }
	partition := devicetree.find_node(path) or { return false }
	if devicetree.get_string_prop(partition, 'label') or { '' } != 'nvram'
		|| devicetree.get_string_prop(partition, 'status') or { '' } != 'okay' {
		return false
	}
	range := devicetree.get_u32_array(partition, 'reg') or { return false }
	defer { unsafe { range.free() } }
	if range.len != 2 || range[0] != nvram_start || range[1] < nvram.bank_size
		|| range[1] > nvram_limit - nvram_start || range[1] % nvram.bank_size != 0 {
		return false
	}
	partitions := partition.parent
	if partitions == unsafe { nil } || !compatible(partitions, 'fixed-partitions') { return false }
	chip := partitions.parent
	if chip == unsafe { nil } || !compatible(chip, 'jedec,spi-nor')
		|| devicetree.get_u32(chip, 'reg') or { u32(1) } != 0 {
		return false
	}
	spi := chip.parent
	if spi == unsafe { nil } || !compatible(spi, 'apple,t8103-spi') { return false }
	registers := first_region(spi) or { return false }
	if registers.base != 0x235104000 || registers.size != 0x4000 { return false }
	pins := devicetree.get_u32_array(spi, 'pinctrl-0') or { return false }
	defer { unsafe { pins.free() } }
	if pins.len != 1 { return false }
	group := devicetree.find_phandle(pins[0]) or { return false }
	gpio := group.parent
	if gpio == unsafe { nil } || !compatible(gpio, 'apple,t8103-pinctrl') { return false }
	mux := devicetree.get_u32_array(group, 'pinmux') or { return false }
	defer { unsafe { mux.free() } }
	if mux.len != 4 { return false }
	for i, pin in mux {
		if pin != (u32(1) << 16) | u32(42 + i) { return false }
	}
	gpio_reg := first_region(gpio) or { return false }
	if gpio_reg.size < 46 * 4 { return false }
	mapped := memory.map_mmio(registers.base, registers.size)
	gpio_mapped := memory.map_mmio(gpio_reg.base, gpio_reg.size)
	if mapped == 0 || gpio_mapped == 0 || !domain(spi, 0) || !domain(gpio, 0) { return false }
	for pin in 42 .. 46 {
		address := unsafe { &u32(gpio_mapped + u64(pin * 4)) }
		kio.mmout32(address, (kio.mmin32(address) & ~u32(0x6f)) | (1 << 5) | (1 << 9))
	}
	flash.spi = spicore.Spi_keyboard{
		spi: mapped
		io:  spicore.Io_ops{
			read32:   spi_read
			write32:  spi_write
			now_us:   spi_now
			delay_us: spi_delay
		}
	}
	controller := unsafe { &flash.spi }
	// This SPI1 runs from the M1's fixed 200 MHz clock. Use mode 0 at 4 MHz.
	if !spicore.configure_spi(controller, 200_000_000, 4_000_000) { return false }
	mut id := [3]u8{}
	command := [u8(0x9f)]!
	if !flash_command(flash, unsafe { &command[0] }, command.len, unsafe { nil }, unsafe { &id[0] }, id.len)
		|| id[0] in [u8(0), 0xff] || id[1] in [u8(0), 0xff] || id[2] < 0x17 || id[2] > 0x18 {
		return false
	}
	flash.size = range[1]
	return true
}

fn flash_command(flash &Flash, cmd &u8, cmd_len int, tx &u8, rx &u8, length int) bool {
	controller := unsafe { &flash.spi }
	spicore.reg_write(controller, 0x0c, 0)
	defer {
		spicore.reg_write(controller, 0x0c, 2)
		timer.busywait_us(1)
	}
	return spicore.transfer_bytes(controller, cmd, unsafe { nil }, u32(cmd_len)) != 0
		&& (length == 0 || spicore.transfer_bytes(controller, tx, rx, u32(length)) != 0)
}

fn flash_address(op u8, offset u32) [4]u8 {
	address := nvram_start + offset
	return [op, u8(address >> 16), u8(address >> 8), u8(address)]!
}

fn (flash &Flash) read(offset u32, output &u8, length int) bool {
	if offset > flash.size || length < 0 || u32(length) > flash.size - offset { return false }
	for done := 0; done < length; done += page_size {
		count := if length - done > page_size { page_size } else { length - done }
		cmd := flash_address(0x03, offset + u32(done))
		if !flash_command(flash, unsafe { &cmd[0] }, cmd.len, unsafe { nil },
			unsafe { output + done }, count) {
			return false
		}
	}
	return true
}

fn (flash &Flash) status() ?u8 {
	cmd := [u8(0x05)]!
	mut value := u8(0)
	if !flash_command(flash, unsafe { &cmd[0] }, cmd.len, unsafe { nil }, unsafe { &value }, 1) {
		return none
	}
	return value
}

fn (flash &Flash) program(offset u32, data &u8, length int) bool {
	if offset > flash.size || length <= 0 || u32(length) > flash.size - offset { return false }
	mut done := 0
	for done < length {
		address := offset + u32(done)
		room := page_size - int(address % page_size)
		count := if length - done > room { room } else { length - done }
		cmd := [u8(0x06)]!
		if !flash_command(flash, unsafe { &cmd[0] }, cmd.len, unsafe { nil }, unsafe { nil }, 0)
			|| flash.status() or { u8(0) } & 3 != 2 {
			return false
		}
		op := flash_address(0x02, address)
		if !flash_command(flash, unsafe { &op[0] }, op.len, unsafe { data + done }, unsafe { nil }, count) {
			return false
		}
		start := timer.get_us()
		for {
			status := flash.status() or { return false }
			if status & 1 == 0 { break }
			if timer.get_us() - start >= 20_000 { return false }
			timer.busywait_us(20)
		}
		mut check := [page_size]u8{}
		if !flash.read(address, unsafe { &check[0] }, count) { return false }
		for i in 0 .. count {
			if check[i] != unsafe { data[done + i] } { return false }
		}
		done += count
	}
	return true
}
