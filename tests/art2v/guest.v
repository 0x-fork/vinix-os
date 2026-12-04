// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import crypto.sha256
import os
import time
import wsprobe

const width = 256
const height = 192
const frame_size = width * height * 4

fn run(launcher string, fixture string, variant string, round int) ![]u8 {
	root := '/tmp/art2v-${variant}-${round}'
	os.mkdir(root)!
	defer { os.rmdir_all(root) or {} }
	surface := root + '/surface'
	os.setenv('VINIX_SURFACE_PATH', surface, true)
	os.setenv('ANDROID_APP_DATA_DIR', root + '/data', true)
	mut app := os.new_process(launcher)
	app.set_args([fixture + '/' + variant + '.apk', '-w', width.str(), '-h', height.str()])
	app.set_redirect_stdio()
	println('ART2V-BEGIN variant=${variant} round=${round}')
	start := time.sys_mono_now()
	app.run()
	defer { app.close() }
	mut pixels := []u8{}
	for app.is_alive() && time.sys_mono_now() - start < 20 * u64(time.second) {
		snapshot := wsprobe.frame(surface, width, height) or {
			time.sleep(10 * time.millisecond)
			continue
		}
		pixels = snapshot.pixels.clone()
		break
	}
	elapsed := time.sys_mono_now() - start
	resident := wsprobe.rss(app.pid) or { -1 }
	maps := os.read_file('/proc/${app.pid}/maps') or { '' }
	app.signal_kill()
	app.wait()
	log := app.stdout_slurp() + app.stderr_slurp()
	println(log)
	if !log.contains('ART2V-COMPUTE-NS=') || pixels.len != frame_size {
		return error('app did not reach a measured frame: ${variant} round=${round}')
	}
	if !maps.contains('/libart.so') || maps.contains('libart2v_') != (variant == 'translated') {
		return error('unexpected memory maps in ${variant}')
	}
	if resident < 0 { return error('no resident pages for PID ${app.pid}') }
	mut background := 0
	for i := 0; i < pixels.len; i += 4 {
		if pixels[i + 1] == 0x68 && pixels[i + 2] == 0x24 && pixels[i + 3] == 0xff {
			background++
		}
	}
	if background < width * height / 2 {
		return error('frame is missing the fixture background')
	}
	println('ART2V-MEASURE variant=${variant} round=${round} frame_ns=${elapsed} rss_kib=${resident} sha256=${sha256.sum(pixels).hex()}')
	return pixels
}

fn compare() ! {
	launcher := os.args[1] or { '/usr/bin/run-android' }
	fixture := os.args[2] or { '/opt/art2v' }
	os.mkdir_all('/tmp')!
	os.setenv('HOME', '/root', true)
	os.setenv('PATH', '/usr/bin:/bin:/usr/sbin:/sbin', true)
	mut baseline := []u8{}
	for round in 0 .. 5 {
		order := if round % 2 == 0 {
			['original', 'translated']
		} else {
			['translated', 'original']
		}
		for variant in order {
			pixels := run(launcher, fixture, variant, round)!
			if baseline.len == 0 {
				baseline = pixels.clone()
			} else if pixels != baseline {
				return error('frame pixels differ for ${variant} round=${round}')
			}
		}
	}
	println('ART2V-PIXEL-PASS width=${width} height=${height} rounds=5')
}

fn main() {
	mut code := 0
	compare() or {
		eprintln('ART2V-FAIL ${err}')
		code = 1
	}
	// Preserve the serial channel when this test is installed as PID 1.
	if os.args[0] == '/sbin/init' {
		for { time.sleep(time.second) }
	}
	exit(code)
}
