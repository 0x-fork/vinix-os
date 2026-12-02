// SPDX-License-Identifier: GPL-2.0-or-later
module main

import os
import screenshotcore
import time

#include <fcntl.h>
#include <unistd.h>

fn screenshot(path string) int {
	mut process := os.new_process('/bin/vinix-screenshot')
	defer { process.close() }
	process.set_args([path])
	process.run()
	process.wait()
	return process.code
}

fn verify() ! {
	path := '/tmp/current.png'
	if screenshot(path) != 0 { return error('capture failed') }
	bytes := os.read_bytes(path)!
	image := screenshotcore.png(bytes)!
	if image.width < 120 || image.height < 60 || !image.pixels.any(it > 0) {
		return error('the PNG did not capture the visible console')
	}
	if (os.stat(path)!.mode & 0o777) != 0o600 { return error('PNG is not private') }
	if screenshot(path) != 1 || os.read_bytes(path)! != bytes {
		return error('the CLI overwrote a previous capture')
	}
}

fn main() {
	verify() or {
		println('SCREENSHOT CLI FAIL: ${err}')
		for { time.sleep(time.second) }
	}
	println('SCREENSHOT CLI PASS')
	for { time.sleep(time.second) }
}
