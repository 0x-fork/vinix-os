// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import crypto.sha256
import encoding.base64
import encoding.binary
import image
import image.png
import os
import time
import wsprobe

const width = 360
const height = 640

struct Checkpoints {
	menu    wsprobe.Frame
	started wsprobe.Frame
	moved   wsprobe.Frame
}

fn append_event(mut input []u8, kind u32, x int, y int) {
	for word in [u32(0x31494e56), kind, u32(x), u32(y), u32(0), u32(0)] {
		mut bytes := []u8{len: 4}
		binary.little_endian_put_u32(mut bytes, word)
		input << bytes
	}
}

fn gesture(mut app os.Process, dy int) {
	mut input := []u8{cap: 72}
	x, y := width / 3, height / 3
	append_event(mut input, 2, x, y)
	if dy != 0 { append_event(mut input, 1, x, y + dy) }
	append_event(mut input, 3, x, y + dy)
	app.stdin_write(input.bytestr())
}

fn has_game_pixels(pixels []u8) bool {
	mut colors := map[u32]bool{}
	for y := 0; y < height; y += 7 {
		for x := 0; x < width; x += 7 {
			at := 4 * (y * width + x)
			color := binary.little_endian_u32(pixels[at..at + 4]) & 0xffffff
			colors[color] = true
			if colors.len >= 8 { return true }
		}
	}
	return false
}

fn wait_frame(mut app os.Process, surface string, previous wsprobe.Frame, deadline u64) !wsprobe.Frame {
	for app.is_alive() && time.sys_mono_now() < deadline {
		log := app.stdout_read()
		if log != '' { print(log) }
		frame := wsprobe.frame(surface, width, height) or {
			time.sleep(10 * time.millisecond)
			continue
		}
		if frame.sequence > previous.sequence && frame.pixels != previous.pixels
			&& has_game_pixels(frame.pixels) {
			return frame
		}
		unsafe { frame.pixels.free() }
		time.sleep(10 * time.millisecond)
	}
	return error('game produced no new rendered frame')
}

fn report_frame(variant string, round int, checkpoint string, frame wsprobe.Frame) ! {
	println('ART2V-GAME-FRAME variant=${variant} round=${round} checkpoint=${checkpoint} sequence=${frame.sequence} sha256=${sha256.sum(frame.pixels).hex()}')
	if round == 0 {
		mut picture := image.new_nrgba(image.rect(0, 0, width, height))
		for i := 0; i < frame.pixels.len; i += 4 {
			picture.pix[i] = frame.pixels[i + 2]
			picture.pix[i + 1] = frame.pixels[i + 1]
			picture.pix[i + 2] = frame.pixels[i]
			picture.pix[i + 3] = 255
		}
		encoded := base64.encode(png.encode_to_bytes(picture)!)
		println('ART2V-GAME-PNG ${variant} ${checkpoint} ${encoded}')
	}
}

fn run(launcher string, apks string, variant string, round int) !Checkpoints {
	root := '/tmp/art2v-game-${variant}-${round}'
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	surface := root + '/surface'
	os.setenv('VINIX_SURFACE_PATH', surface, true)
	os.setenv('ANDROID_APP_DATA_DIR', root + '/data', true)
	mut app := os.new_process(launcher)
	app.set_args([apks + '/' + variant + '.apk', '-w', width.str(), '-h', height.str()])
	app.set_redirect_stdio_merged()
	println('ART2V-GAME-BEGIN variant=${variant} round=${round}')
	start := time.sys_mono_now()
	app.run()
	defer {
		if app.is_alive() { app.signal_kill() }
		app.wait()
		print(app.stdout_slurp())
		app.close()
	}
	menu := wait_frame(mut app, surface, wsprobe.Frame{}, start + 20 * u64(time.second))!
	latency := time.sys_mono_now() - start
	resident := wsprobe.rss(app.pid)!
	maps := os.read_file('/proc/${app.pid}/maps')!
	if !maps.contains('/libart.so') || maps.contains('libart2v_') != (variant == 'translated') {
		return error('unexpected memory maps for ${variant}')
	}
	println('ART2V-GAME-MEASURE variant=${variant} round=${round} frame_ns=${latency} rss_kib=${resident}')
	gesture(mut app, 0)
	started := wait_frame(mut app, surface, menu, time.sys_mono_now() + 3 * u64(time.second)) or {
		return error('tap to start: ${err}')
	}
	gesture(mut app, 180)
	moved := wait_frame(mut app, surface, started, time.sys_mono_now() + 3 * u64(time.second)) or {
		return error('downward swipe: ${err}')
	}
	report_frame(variant, round, 'menu', menu)!
	report_frame(variant, round, 'started', started)!
	report_frame(variant, round, 'after-swipe', moved)!
	return Checkpoints{ menu: menu, started: started, moved: moved }
}

fn test_game() ! {
	launcher := os.args[1] or { '/usr/bin/run-android' }
	apks := os.args[2] or { '/opt/art2v' }
	os.mkdir_all('/tmp')!
	os.setenv('HOME', '/root', true)
	os.setenv('PATH', '/usr/bin:/bin:/usr/sbin:/sbin', true)
	for round in 0 .. 5 {
		order := if round % 2 == 0 {
			['original', 'translated']
		} else {
			['translated', 'original']
		}
		first := run(launcher, apks, order[0], round) or { return error('${order[0]}, round ${round}: ${err}') }
		second := run(launcher, apks, order[1], round) or { return error('${order[1]}, round ${round}: ${err}') }
		if first.menu.pixels != second.menu.pixels || first.started.pixels != second.started.pixels
			|| first.moved.pixels != second.moved.pixels {
			return error('frame pixels differ in round ${round}')
		}
	}
	println('ART2V-GAME-PASS width=${width} height=${height} rounds=5')
}

fn main() {
	mut code := 0
	test_game() or {
		eprintln('ART2V-GAME-FAIL ${err}')
		code = 1
	}
	if os.args[0] == '/sbin/init' {
		for { time.sleep(time.second) }
	}
	exit(code)
}
