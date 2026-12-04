// Copyright (c) 2026 Alexander Medvednikov. All rights reserved.
// Use of this source code is governed by a GPL v2 license
// that can be found in the LICENSE file.

// SPDX-License-Identifier: GPL-2.0-or-later
// Decoding and drawing application images. The desktop's own icons use QOI;
// trusted native applications can also load their bundled PNG resources.
module main

import compress.deflate
import hash.adler32
import os

#flag -I @VMODROOT
#include "app_icon_data.h"

fn C.vinix_app_icon_data(&char, &uint) voidptr
fn C.vinix_app_icon_size(&char) uint

const app_icon_dir = '/usr/share/vinix/icons'

struct AppIcon {
	width  int
	height int
	// Pixels are 0xAARRGGBB, so the transparent edges of the source artwork
	// compose correctly over every wallpaper and menu colour.
	pixels []u32
}

const native_icon_sizes = 4

struct NativeAssetIcon {
mut:
	width  int
	height int
	sizes  []AppIcon
}

fn qoi_u32_be(bytes []u8, at int) ?u32 {
	if at < 0 || at + 4 > bytes.len {
		return none
	}
	return u32(bytes[at]) << 24 | u32(bytes[at + 1]) << 16 | u32(bytes[at + 2]) << 8 | u32(bytes[at + 3])
}

// decode_qoi is intentionally small: QOI's lossless opcode stream gives the
// desktop alpha-correct, high-resolution icons with no graphics dependency.
fn decode_qoi(bytes []u8) ?AppIcon {
	if bytes.len < 22 || bytes[0] != `q` || bytes[1] != `o` || bytes[2] != `i` || bytes[3] != `f` {
		return none
	}
	width := int(qoi_u32_be(bytes, 4)?)
	height := int(qoi_u32_be(bytes, 8)?)
	channels := bytes[12]
	if width <= 0 || height <= 0 || width > 2048 || height > 2048 || channels < 3 || channels > 4
		|| bytes[13] > 1 {
		return none
	}
	end := bytes.len - 8
	for i in end .. bytes.len - 1 {
		if bytes[i] != 0 {
			return none
		}
	}
	if bytes[bytes.len - 1] != 1 {
		return none
	}
	pixel_count := width * height
	if pixel_count / width != height {
		return none
	}
	mut pixels := []u32{len: pixel_count}
	mut decoded := false
	defer {
		if !decoded {
			unsafe { pixels.free() }
		}
	}
	mut index := [64]u32{}
	mut at := 14
	mut r := u8(0)
	mut g := u8(0)
	mut b := u8(0)
	mut a := u8(255)
	mut run := 0
	for pixel in 0 .. pixel_count {
		if run > 0 {
			run--
		} else {
			if at >= end {
				return none
			}
			op := bytes[at]
			at++
			if op == 0xfe {
				if at + 3 > end {
					return none
				}
				r = bytes[at]
				g = bytes[at + 1]
				b = bytes[at + 2]
				at += 3
			} else if op == 0xff {
				if at + 4 > end {
					return none
				}
				r = bytes[at]
				g = bytes[at + 1]
				b = bytes[at + 2]
				a = bytes[at + 3]
				at += 4
			} else if op & 0xc0 == 0x00 {
				packed := index[op]
				r = u8(packed >> 24)
				g = u8(packed >> 16)
				b = u8(packed >> 8)
				a = u8(packed)
			} else if op & 0xc0 == 0x40 {
				r = u8(int(r) + int(op >> 4 & 0x03) - 2)
				g = u8(int(g) + int(op >> 2 & 0x03) - 2)
				b = u8(int(b) + int(op & 0x03) - 2)
			} else if op & 0xc0 == 0x80 {
				if at >= end {
					return none
				}
				next := bytes[at]
				at++
				dg := int(op & 0x3f) - 32
				r = u8(int(r) + dg + int(next >> 4) - 8)
				g = u8(int(g) + dg)
				b = u8(int(b) + dg + int(next & 0x0f) - 8)
			} else {
				run = int(op & 0x3f)
			}
		}
		packed := u32(r) << 24 | u32(g) << 16 | u32(b) << 8 | u32(a)
		index[(u32(r) * 3 + u32(g) * 5 + u32(b) * 7 + u32(a) * 11) % 64] = packed
		pixels[pixel] = u32(a) << 24 | u32(r) << 16 | u32(g) << 8 | u32(b)
	}
	if run != 0 || at != end {
		return none
	}
	decoded = true
	return AppIcon{
		width:  width
		height: height
		pixels: pixels
	}
}

fn png_u32_be(bytes []u8, at int) ?u32 {
	if at < 0 || at + 4 > bytes.len {
		return none
	}
	return u32(bytes[at]) << 24 | u32(bytes[at + 1]) << 16 | u32(bytes[at + 2]) << 8 |
		u32(bytes[at + 3])
}

fn png_paeth(left int, above int, upper_left int) int {
	predicted := left + above - upper_left
	left_distance := if predicted > left { predicted - left } else { left - predicted }
	above_distance := if predicted > above { predicted - above } else { above - predicted }
	upper_left_distance := if predicted > upper_left {
		predicted - upper_left
	} else {
		upper_left - predicted
	}
	return if left_distance <= above_distance && left_distance <= upper_left_distance {
		left
	} else if above_distance <= upper_left_distance {
		above
	} else {
		upper_left
	}
}

// decode_png covers the lossless formats used by VOffice's ribbon artwork:
// 8-bit RGB/RGBA, standard row filters, and a non-interlaced image. Keeping
// this narrow avoids pulling a general image stack into the compositor.
fn decode_png(bytes []u8) ?AppIcon {
	if bytes.len < 33 || bytes[..8] != [u8(0x89), `P`, `N`, `G`, `\r`, `\n`, 0x1a, `\n`] {
		return none
	}
	mut at := 8
	mut width := 0
	mut height := 0
	mut channels := 0
	mut saw_header := false
	mut saw_end := false
	mut compressed := []u8{}
	unsafe { compressed.flags |= .noslices }
	defer {
		unsafe { compressed.free() }
	}
	for at + 12 <= bytes.len {
		length := int(png_u32_be(bytes, at)?)
		if length < 0 || at + 12 + length > bytes.len {
			return none
		}
		kind := png_u32_be(bytes, at + 4)?
		match kind {
			0x49484452 { // IHDR
				if saw_header || length != 13 {
					return none
				}
				data := bytes[at + 8..at + 8 + length]
				width = int(png_u32_be(data, 0)?)
				height = int(png_u32_be(data, 4)?)
				channels = if data[9] == 2 {
					3
				} else if data[9] == 6 { 4 } else { 0 }
				if width <= 0 || height <= 0 || width > 4096 || height > 4096
					|| i64(width) * i64(height) > 16 * 1024 * 1024 || data[8] != 8
					|| channels == 0 || data[10] != 0 || data[11] != 0 || data[12] != 0 {
					return none
				}
				saw_header = true
			}
			0x49444154 { // IDAT
				if !saw_header {
					return none
				}
				compressed << bytes[at + 8..at + 8 + length]
			}
			0x49454e44 { // IEND
				saw_end = true
			}
			else {}
		}
		at += length + 12
		if saw_end {
			break
		}
	}
	if !saw_header || !saw_end || compressed.len < 6 || compressed.len > 0x7fffffff {
		return none
	}
	deflate.validate_zlib_header(compressed) or {
		unsafe { err.free() }
		return none
	}
	row_bytes := width * channels
	row_stride := row_bytes + 1
	mut raw := []u8{len: row_stride * height}
	defer {
		unsafe { raw.free() }
	}
	// Inflate into the exact scanline length. Growing an output array retains
	// its earlier buffers in the manual-free desktop.
	expected := png_u32_be(compressed, compressed.len - 4)?
	got := C.stbi_zlib_decode_buffer(&char(raw.data), raw.len, &char(compressed.data),
		compressed.len)
	if got != raw.len || adler32.sum(raw) != expected {
		return none
	}
	for y in 0 .. height {
		row := y * row_stride + 1
		filter := raw[row - 1]
		if filter > 4 {
			return none
		}
		for x in 0 .. row_bytes {
			at_pixel := row + x
			left := if x >= channels { int(raw[at_pixel - channels]) } else { 0 }
			above := if y > 0 { int(raw[at_pixel - row_stride]) } else { 0 }
			upper_left := if y > 0 && x >= channels {
				int(raw[at_pixel - row_stride - channels])
			} else {
				0
			}
			predictor := match filter {
				1 { left }
				2 { above }
				3 { (left + above) / 2 }
				4 { png_paeth(left, above, upper_left) }
				else { 0 }
			}
			raw[at_pixel] = u8(int(raw[at_pixel]) + predictor)
		}
	}
	mut pixels := []u32{len: width * height}
	for y in 0 .. height {
		for x in 0 .. width {
			offset := y * row_stride + 1 + x * channels
			alpha := if channels == 4 { u32(raw[offset + 3]) } else { u32(255) }
			pixels[y * width + x] = alpha << 24 | u32(raw[offset]) << 16 |
				u32(raw[offset + 1]) << 8 | u32(raw[offset + 2])
		}
	}
	return AppIcon{
		width:  width
		height: height
		pixels: pixels
	}
}

fn load_app_icon(name string) AppIcon {
	return load_app_icon_from_dir(name, app_icon_dir)
}

// Installed artwork can override the defaults, but a missing or damaged file
// must never leave a desktop shortcut blank. Every build carries the defaults.
fn load_app_icon_from_dir(name string, directory string) AppIcon {
	path := '${directory}/${name}.qoi'
	defer {
		unsafe { path.free() }
	}
	bytes := os.read_bytes(path) or { return embedded_app_icon(name) }
	defer {
		if bytes.cap > 0 {
			unsafe { bytes.free() }
		}
	}
	return decode_qoi(bytes) or { embedded_app_icon(name) }
}

fn embedded_app_icon(name string) AppIcon {
	size := C.vinix_app_icon_size(unsafe { &char(name.str) })
	if size == 0 {
		return AppIcon{}
	}
	data := C.vinix_app_icon_data(unsafe { &char(name.str) }, unsafe { nil })
	// This view borrows immutable bytes from the executable. Only the decoded
	// pixels are owned by the caller; the source storage must never be freed.
	bytes := unsafe { (&u8(data)).vbytes(int(size)) }
	return decode_qoi(bytes) or { AppIcon{} }
}

// The bundled icons, by the image path the desktop's elements name them with.
// Their artwork is embedded, with /usr/share/vinix/icons/<name>.qoi overrides.
const bundled_icon_paths = ['asset:firefox', 'asset:chromium', 'asset:blender', 'asset:minecraft',
	'asset:doom', 'asset:steam', 'asset:terminal', 'asset:settings', 'asset:activity',
	'asset:calculator', 'asset:disk_usage', 'asset:editor', 'asset:files', 'asset:clock',
	'asset:calendar', 'asset:capture', 'asset:vlc', 'asset:vscodium', 'asset:zed', 'asset:neovim',
	'asset:keepassxc', 'asset:discord', 'asset:telegram', 'asset:slack', 'asset:spotify', 'asset:obs',
	'asset:ios', 'asset:voffice', 'asset:mpv', 'asset:libreoffice', 'asset:preview',
	'asset:console', 'asset:system_information', 'asset:archive', 'asset:disk_utility',
	'asset:backup', 'asset:notes', 'asset:reminders', 'asset:grapher', 'asset:color_meter',
	'asset:dictionary', 'asset:software']

// How many scaled icons are kept. The desktop draws each icon at a handful of
// sizes; the limit only matters if something keeps asking for new ones.
const sized_icon_limit = 192

// SizedIcon is bundled artwork scaled to one size it is drawn at. The artwork
// is 512px and the desktop never draws it larger than a few dozen, so each
// size is made from it once, every source pixel counted, and kept; the
// artwork itself is only held while a new size is being made. Keeping all
// sixteen decoded at 512px cost 16 MiB.
struct SizedIcon {
	path    string
	missing bool
	icon    AppIcon
}

fn bundled_icon_path(path string) bool {
	return path.starts_with('asset:') && (path in bundled_icon_paths
		|| path in settings_category_icons)
}

// sized_bundled_icon returns the bundled icon at exactly width x height
// physical pixels, or nil when the image has no recognised artwork.
fn (mut d Desktop) sized_bundled_icon(path string, width int, height int) &AppIcon {
	for i in 0 .. d.sized_icons.len {
		if d.sized_icons[i].icon.width == width && d.sized_icons[i].icon.height == height
			&& d.sized_icons[i].path == path {
			if d.sized_icons[i].missing {
				return unsafe { nil }
			}
			return &d.sized_icons[i].icon
		}
	}
	name := path['asset:'.len..]
	source := load_app_icon(name)
	unsafe { name.free() }
	mut entry := SizedIcon{
		path:    path.clone()
		missing: source.width == 0 || source.height == 0
		icon:    AppIcon{
			width:  width
			height: height
		}
	}
	if !entry.missing {
		entry = SizedIcon{
			...entry
			icon: scale_app_icon(source, width, height)
		}
		unsafe { source.pixels.free() }
	}
	if d.sized_icons.len >= sized_icon_limit {
		d.free_sized_icon(0)
		d.sized_icons.delete(0)
	}
	d.sized_icons << entry
	if entry.missing {
		return unsafe { nil }
	}
	return &d.sized_icons[d.sized_icons.len - 1].icon
}

fn (mut d Desktop) free_sized_icon(index int) {
	unsafe {
		d.sized_icons[index].path.free()
		if d.sized_icons[index].icon.pixels.cap > 0 {
			d.sized_icons[index].icon.pixels.free()
		}
	}
}

// drop_sized_icons forgets every scaled icon, for a new display scale.
fn (mut d Desktop) drop_sized_icons() {
	for i in 0 .. d.sized_icons.len {
		d.free_sized_icon(i)
	}
	d.sized_icons.clear()
}

// scale_app_icon averages every source pixel under each output pixel, with
// colour weighted by alpha so a transparent edge does not darken the art.
// A larger output than the source repeats pixels instead.
fn scale_app_icon(source AppIcon, width int, height int) AppIcon {
	mut pixels := []u32{len: width * height}
	for y in 0 .. height {
		y0 := y * source.height / height
		mut y1 := (y + 1) * source.height / height
		if y1 <= y0 {
			y1 = y0 + 1
		}
		for x in 0 .. width {
			x0 := x * source.width / width
			mut x1 := (x + 1) * source.width / width
			if x1 <= x0 {
				x1 = x0 + 1
			}
			mut alpha := u64(0)
			mut red := u64(0)
			mut green := u64(0)
			mut blue := u64(0)
			for sy in y0 .. y1 {
				row := sy * source.width
				for sx in x0 .. x1 {
					pixel := source.pixels[row + sx]
					weight := u64(pixel >> 24)
					alpha += weight
					red += u64((pixel >> 16) & 0xff) * weight
					green += u64((pixel >> 8) & 0xff) * weight
					blue += u64(pixel & 0xff) * weight
				}
			}
			if alpha == 0 {
				continue
			}
			count := u64((x1 - x0) * (y1 - y0))
			pixels[y * width + x] = u32((alpha + count / 2) / count) << 24 | u32(red / alpha) << 16 | u32(green / alpha) << 8 | u32(blue / alpha)
		}
	}
	return AppIcon{
		width:  width
		height: height
		pixels: pixels
	}
}

fn (mut d Desktop) app_icon(path string, width int, height int) &AppIcon {
	// Native UI2 apps may only ask the compositor to open installed, immutable
	// application assets. Do not turn arbitrary document paths into reads by
	// the privileged desktop process.
	if !path.starts_with('/usr/bin/assets/') || !path.ends_with('.png')
		|| path.contains('/../') || path.contains('/./') || path.contains('//') {
		return unsafe { nil }
	}
	mut cached := d.native_asset_icons[path] or {
		mut created := &NativeAssetIcon{ sizes: []AppIcon{cap: native_icon_sizes} }
		unsafe { created.sizes.flags |= .noslices }
		d.native_asset_icons[path] = created
		created
	}
	// An existing entry with no variants is a failed load. It's retried
	// when the application that owns the resource is installed.
	if cached.width < 0 {
		return unsafe { nil }
	}
	for index in 0 .. cached.sizes.len {
		icon := &cached.sizes[index]
		if icon.width == int_min(width, cached.width) && icon.height == int_min(height, cached.height) {
			return icon
		}
	}
	source := load_native_app_icon(path)
	if source.width == 0 {
		if cached.sizes.len == 0 {
			cached.width = -1
		}
		return unsafe { nil }
	}
	defer { unsafe { source.pixels.free() } }
	// A package can replace an asset in a running session. If its geometry
	// changed, discard the variants made from the preceding dimensions.
	if source.width != cached.width || source.height != cached.height {
		for icon in cached.sizes {
			unsafe { icon.pixels.free() }
		}
		cached.sizes.clear()
		cached.width = source.width
		cached.height = source.height
	}
	if cached.sizes.len == native_icon_sizes {
		unsafe { cached.sizes[0].pixels.free() }
		cached.sizes.delete(0)
	}
	icon := sized_native_app_icon(source, int_min(width, source.width), int_min(height, source.height))
	cached.sizes << AppIcon{ ...icon }
	return &cached.sizes[cached.sizes.len - 1]
}

fn load_native_app_icon(path string) AppIcon {
	bytes := os.read_bytes(path) or {
		unsafe { err.free() }
		return AppIcon{}
	}
	defer { unsafe { bytes.free() } }
	return decode_png(bytes) or { AppIcon{} }
}

// Keep the samples the renderer would take from the original PNG. A size
// larger than the bitmap on either axis can reuse all samples on that axis.
fn sized_native_app_icon(source &AppIcon, width int, height int) AppIcon {
	mut pixels := []u32{len: width * height}
	for y in 0 .. height {
		source_row := (y * source.height / height) * source.width
		for x in 0 .. width {
			pixels[y * width + x] = source.pixels[source_row + x * source.width / width]
		}
	}
	return AppIcon{ width: width, height: height, pixels: pixels }
}

// draw_app_icon draws on the physical output grid, so the desktop remains
// sharp on 2x panels instead of scaling a 30px logical bitmap into soft
// blocks. Both bundled and installed app artwork reuse their scaled samples.
fn (mut d Desktop) draw_app_icon(path string, x int, y int, w int, h int) bool {
	if w <= 0 || h <= 0 {
		return false
	}
	physical_w := w * d.canvas.scale
	physical_h := h * d.canvas.scale
	if bundled_icon_path(path) {
		icon := d.sized_bundled_icon(path, physical_w, physical_h)
		if isnil(icon) {
			return false
		}
		for py in 0 .. physical_h {
			for px in 0 .. physical_w {
				pixel := icon.pixels[py * physical_w + px]
				d.canvas.blend_physical_pixel(x * d.canvas.scale + px, y * d.canvas.scale + py,
					pixel & 0x00ffffff, pixel >> 24)
			}
		}
		return true
	}
	icon := d.app_icon(path, physical_w, physical_h)
	if isnil(icon) {
		return false
	}
	for py in 0 .. physical_h {
		sy := py * icon.height / physical_h
		for px in 0 .. physical_w {
			sx := px * icon.width / physical_w
			pixel := icon.pixels[sy * icon.width + sx]
			d.canvas.blend_physical_pixel(x * d.canvas.scale + px, y * d.canvas.scale + py,
				pixel & 0x00ffffff, pixel >> 24)
		}
	}
	return true
}
