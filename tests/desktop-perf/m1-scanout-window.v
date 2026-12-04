// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
// Run inside the M1 desktop session while sampling the compositor's DRM fdinfo.
// The changing window covers enough of the display to restore the GPU canvas.
module main

import desktop.windowfb
import time

fn draw_frames() ! {
	mut window := windowfb.open('Scanout drawing test', 1390, 800)!
	defer { window.close() }
	mut message := windowfb.Message{}
	for frame in 0 .. 20 {
		width := window.surface.width
		height := window.surface.height
		stride := window.surface.stride / 4
		red := u32(0x00200000) + u32(frame) * 0x00040000
		for y in 0 .. height {
			for x in 0 .. width {
				unsafe { window.surface.back[y * stride + x] = red | u32(y % 256) << 8 | u32(x % 256) }
			}
		}
		window.present()!
		for window.frame_pending {
			if !window.receive(&message)! && !window.connection.wait(2000)! {
				return error('desktop did not acknowledge window frame')
			}
		}
		time.sleep(100 * time.millisecond)
	}
	println('Desktop acknowledged all 20 large frames.')
}

fn main() {
	draw_frames() or {
		eprintln(err)
		exit(1)
	}
}
