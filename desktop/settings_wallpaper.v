// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.windowfb

const wallpaper_preview_width = 128
const wallpaper_preview_height = 96

fn settings_wallpaper_preview(file string) string {
	image := load_raw_image(file) or { return '' }
	defer { unsafe { image.pixels.free() } }
	mut pixels := []u32{len: wallpaper_preview_width * wallpaper_preview_height}
	defer { unsafe { pixels.free() } }
	image.scale_into(mut pixels, wallpaper_preview_width, wallpaper_preview_height)

	// Publish a small immutable surface so an independently updated Settings
	// can send its thumbnails through the existing app protocol.
	buffer_size := pixels.len * 4
	mut surface := []u8{len: int(vinix_surface_header_size) + buffer_size}
	defer { unsafe { surface.free() } }
	windowfb.put_u32(surface.data, 0, vinix_surface_magic)
	windowfb.put_u32(surface.data, 4, vinix_surface_version)
	windowfb.put_u32(surface.data, 8, u32(vinix_surface_header_size))
	windowfb.put_u32(surface.data, 12, wallpaper_preview_width)
	windowfb.put_u32(surface.data, 16, wallpaper_preview_height)
	windowfb.put_u32(surface.data, 20, wallpaper_preview_width * 4)
	windowfb.put_u32(surface.data, 24, vinix_surface_format_xrgb8888)
	windowfb.put_u32(surface.data, 32, ~u32(0))
	windowfb.put_u32(surface.data, 40, u32(buffer_size))
	for index, pixel in pixels {
		windowfb.put_u32(surface.data, int(vinix_surface_header_size) + index * 4, pixel)
	}

	path := '/tmp/vinix-wallpaper-XXXXXX'.clone()
	defer { unsafe { path.free() } }
	fd := C.mkstemp(path.str)
	if fd < 0 {
		return ''
	}
	written := desktop_write_all(fd, surface.data, u64(surface.len))
		&& desktop_write_all(fd, unsafe { &surface[int(vinix_surface_header_size)] }, u64(buffer_size))
	closed := desktop_close(fd) == 0
	if !written || !closed {
		desktop_unlink(path)
		return ''
	}
	return vinix_surface_image_prefix + path
}

fn (mut a SettingsApp) prepare_wallpaper_previews() {
	if a.wallpaper_previews.len > 0 || a.images.len == 0 {
		return
	}
	a.wallpaper_previews = []string{cap: a.images.len}
	for image in a.images {
		a.wallpaper_previews << settings_wallpaper_preview(image.file)
	}
}

fn (mut a SettingsApp) release_wallpaper_previews() {
	for preview in a.wallpaper_previews {
		if preview.len > 0 {
			path := unsafe { preview.substr_unsafe(vinix_surface_image_prefix.len, preview.len) }
			desktop_unlink(path)
		}
	}
	unsafe { a.wallpaper_previews.free() }
	a.wallpaper_previews = []string{}
}
