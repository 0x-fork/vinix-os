// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import compress.zlib
import desktop.fbdevabi
import encoding.binary
import hash.crc32

fn test_screenshot_encodes_visible_rgb_pixels_with_pitch_and_offset() ! {
	var := fbdevabi.Variable{
		xres:           2
		yres:           2
		xoffset:        1
		yoffset:        1
		bits_per_pixel: 32
		red:            fbdevabi.Bitfield{ offset: 16, length: 8 }
		green:          fbdevabi.Bitfield{ offset: 8, length: 8 }
		blue:           fbdevabi.Bitfield{ length: 8 }
	}
	fix := fbdevabi.Fixed{ visual: 2, line_length: 16, smem_len: 48 }
	mode := framebuffer_mode(var, fix)!
	assert mode.start == 20
	assert mode.size == 24
	mut buffer := []u8{len: 20, init: 0xff}
	buffer << [u8(3), 2, 1, 0, 6, 5, 4, 0]
	buffer << []u8{len: 8, init: 0xff}
	buffer << [u8(9), 8, 7, 0, 12, 11, 10, 0]
	png := framebuffer_png(buffer[int(mode.start)..], mode)!
	assert png[..8].bytestr() == '\x89PNG\r\n\x1a\n'
	assert png[12..16].bytestr() == 'IHDR'
	assert binary.big_endian_u32(png[16..20]) == 2
	assert binary.big_endian_u32(png[20..24]) == 2
	assert png[37..41].bytestr() == 'IDAT'
	end := 41 + int(binary.big_endian_u32(png[33..37]))
	assert binary.big_endian_u32(png[end..end + 4]) == crc32.sum(png[37..end])
	assert zlib.decompress(png[41..end])! == [u8(0), 1, 2, 3, 4, 5, 6, 0, 7, 8, 9, 10, 11, 12]
	assert png[end + 8..end + 12].bytestr() == 'IEND'
}

fn test_screenshot_rejects_a_frame_that_would_overrun_the_mapping() {
	var := fbdevabi.Variable{
		xres:           3
		yres:           2
		yoffset:        1
		bits_per_pixel: 32
		red:            fbdevabi.Bitfield{ length: 8 }
		green:          fbdevabi.Bitfield{ offset: 8, length: 8 }
		blue:           fbdevabi.Bitfield{ offset: 16, length: 8 }
	}
	fix := fbdevabi.Fixed{ visual: 2, line_length: 16, smem_len: 32 }
	if _ := framebuffer_mode(var, fix) {
		assert false, 'accepted a visible rectangle beyond framebuffer memory'
	} else {
		assert err.msg() == 'visible frame exceeds framebuffer memory'
	}
}

fn test_screenshot_scales_ten_bit_framebuffer_channels() ! {
	var := fbdevabi.Variable{
		xres:           2
		yres:           1
		bits_per_pixel: 32
		red:            fbdevabi.Bitfield{ offset: 20, length: 10 }
		green:          fbdevabi.Bitfield{ offset: 10, length: 10 }
		blue:           fbdevabi.Bitfield{ length: 10 }
	}
	fix := fbdevabi.Fixed{ visual: 2, line_length: 8, smem_len: 8 }
	mode := framebuffer_mode(var, fix)!
	mut frame := []u8{len: 8}
	binary.little_endian_put_u32(mut frame[..4], u32(1023) << 20 | u32(512) << 10 | 1)
	binary.little_endian_put_u32(mut frame[4..], u32(256) << 20 | u32(1023) << 10 | 768)
	png := framebuffer_png(frame, mode)!
	end := 41 + int(binary.big_endian_u32(png[33..37]))
	assert zlib.decompress(png[41..end])! == [u8(0), 255, 128, 0, 64, 255, 191]
}

fn test_surface_mode_selects_the_published_buffer() ! {
	mut header := []u8{len: surface_header_size}
	values := [u32(0x31534656), 1, surface_header_size, 2, 3, 12, 1, 1, 0, 7, 36, 0]
	for i, value in values {
		binary.little_endian_put_u32(mut header[i * 4..i * 4 + 4], value)
	}
	mode := surface_mode(header, 120)!
	assert mode == Mode{2, 3, 12, 84, 36, Channel{16, 255}, Channel{8, 255}, Channel{0, 255}}
	if _ := surface_mode(header, 119) {
		assert false, 'accepted a truncated surface'
	}
}
