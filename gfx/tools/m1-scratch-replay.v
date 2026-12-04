// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
// Offscreen AArch64 replay on an Apple GPU with eight overlapping image layers.
module main

import gfx
import os
import time

fn exercise(budget u64, opaque bool) !(u64, u64, u64) {
	mut gpu := gfx.open_backend(.agx)!
	defer { gpu.close() }
	mut cpu := gfx.open_backend(.cpu)!
	defer { cpu.close() }
	mut canvas := gpu.new_texture(2560, 1600, .xrgb8888)!
	defer { gpu.free_texture(mut canvas) }
	mut source := cpu.new_texture(1024, 1024, .xrgb8888)!
	defer { cpu.free_texture(mut source) }
	for y in 0 .. source.height {
		for x in 0 .. source.width {
			unsafe { (&u32(source.row(y)))[x] = 0x80000000 | (u32(x * 2654435761 + y) & 0x00ffffff) }
		}
	}
	mut commands := gpu.new_command_buffer()
	defer { commands.free() }
	if budget > 0 { commands.use_retained_scratch_budget(budget) }
	mut glyph := [32 * 32]u8{init: 128}
	mask := gfx.wrap(&glyph[0], 32, 32, 32, .a8)
	mut times := []u64{}
	mut peak := u64(0)
	for frame in 0 .. 20 {
		start := time.sys_mono_now()
		commands.fill(canvas, gfx.Rect{0, 0, 2560, 1600}, 0x182f44)
		for layer in 0 .. 8 {
			x := layer * 130
			y := frame + layer * 49
			if opaque {
				commands.copy_opaque(source, source.bounds(), canvas, x, y)
				for i in 0 .. 48 {
					commands.mask(&mask, mask.bounds(), canvas, x + i * 16, y + 20, 0xffffff, 255)
				}
			} else {
				commands.image(source, source.bounds(), canvas, x, y)
			}
		}
		scratch := gpu.statistics().scratch_bytes
		if scratch > peak { peak = scratch }
		commands.commit()!
		assert !gpu.is_lost(), gpu.lost_reason()
		if frame >= 4 { times << (time.sys_mono_now() - start) / 1000 }
	}
	mut checksum := u64(0)
	for y in 0 .. canvas.height {
		for x in 0 .. canvas.width {
			checksum = checksum * 31 + u64(unsafe { (&u32(canvas.row(y)))[x] } & 0xffffff)
		}
	}
	times.sort()
	return checksum, peak, times[times.len / 2]
}

fn main() {
	if '--desktop-budget' in os.args {
		for opaque in [true, false]! {
			old_pixels, old_peak, old_us := exercise(8 * 1024 * 1024, opaque) or { panic(err) }
			new_pixels, new_peak, new_us := exercise(1024 * 1024, opaque) or { panic(err) }
			assert old_pixels == new_pixels
			assert new_peak <= 1024 * 1024 && old_peak > new_peak
			println('opaque=${opaque} pixels=${new_pixels:x} original_peak=${old_peak} bounded_peak=${new_peak} original_median_us=${old_us} bounded_median_us=${new_us}')
		}
		return
	}
	old_pixels, old_peak, old_us := exercise(0, false) or { panic(err) }
	new_pixels, new_peak, new_us := exercise(8 * 1024 * 1024, false) or { panic(err) }
	assert old_pixels == new_pixels
	assert new_peak <= 8 * 1024 * 1024 && old_peak > new_peak
	println('pixels=${new_pixels:x} original_peak=${old_peak} bounded_peak=${new_peak} original_median_us=${old_us} bounded_median_us=${new_us}')
}
