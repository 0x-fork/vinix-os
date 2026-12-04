// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os
import time

fn C.reboot(int) int

fn run(argv []string) !string {
	result := os.exec(argv)
	if result.exit_code != 0 {
		return error('${argv.join(" ")} exited ${result.exit_code}\n${result.output}')
	}
	return result.output.trim_space()
}

fn check() ! {
	os.setenv('PATH', '/usr/bin:/bin', true)
	os.chdir('/root')!
	start := time.new_stopwatch()
	run(['git', 'clone', '--depth', '1', 'file:///v-source', 'v'])!
	println('ANS-V-CLONE completed in ${start.elapsed()}')
	os.chdir('v')!
	if run(['git', 'rev-parse', 'HEAD'])! != 'bd8add2a9f4aafe06f3fa2e1d6d0cdcf48d63365' {
		return error('unexpected V checkout')
	}
	if run(['git', 'rev-parse', '--is-shallow-repository'])! != 'true' {
		return error('expected a shallow checkout')
	}
	run(['git', 'fsck', '--full'])!
	if run(['git', 'status', '--porcelain'])! != '' {
		return error('working tree is not clean')
	}
}

fn main() {
	if os.getpid() != 1 {
		eprintln('Run this check as PID 1 in a disposable Vinix guest.')
		exit(2)
	}
	if _ := check() {
		println('ANS-V-CLONE PASS')
	} else {
		eprintln('ANS-V-CLONE FAIL ${err}')
	}
	C.reboot(0x4321fedc)
	for { time.sleep(time.second) }
}
