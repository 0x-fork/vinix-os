// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os
import time
import x11auth

#include <fcntl.h>
#include <sys/reboot.h>
#include <unistd.h>

fn C.reboot(int) int

const display = ':99'
const surface = '/run/vinix-hosted-x11/wine-smoke'
const authority = surface + '/Xauthority'

fn setup_display() ! {
	for path in ['/tmp', '/dev/shm', '/run', '/var/lib/xkb', '/root'] {
		os.mkdir_all(path)!
	}
	os.chmod('/tmp', 0o1777)!
	os.chmod('/dev/shm', 0o1777)!
	socket_parent := x11auth.prepare_socket_parent(c'/', 0)
	if socket_parent < 0 { return error('could not prepare the X11 socket directory') }
	C.close(socket_parent)
	directory := x11auth.open_surface(c'/', &char(surface.str), 0, 0, true)
	if directory < 0 { return error('could not open a private X11 surface') }
	defer { C.close(directory) }
	if !x11auth.create_authority(directory, &char(display.str)) {
		return error('could not create a private X11 authority')
	}
	os.setenv('PATH', '/usr/bin:/bin:/usr/sbin:/sbin', true)
	os.setenv('HOME', '/root', true)
	os.setenv('USER', 'root', true)
	os.setenv('DISPLAY', display, true)
	os.setenv('XAUTHORITY', authority, true)
}

fn run_workload(argv []string) ! {
	mut test := os.new_process(argv[0])
	test.set_args(argv[1..])
	test.run()
	defer { test.close() }
	until := time.sys_mono_now() + 75 * time.second
	for test.is_alive() {
		if time.sys_mono_now() >= until {
			test.signal_kill()
			test.wait()
			return error('${argv.join(" ")} exceeded 75 seconds')
		}
		time.sleep(100 * time.millisecond)
	}
	test.wait()
	if test.code != 0 { return error('${argv.join(" ")} exited ${test.code}') }
}

fn wine32() ! {
	$if wine_smoke_trace32 ? {
		// This diagnostic path leaves the payload's stdout visible even if
		// the application or the separate server-drain operation stalls.
		os.setenv('WINEPREFIX', '/root/.wine-x86_32', true)
		os.setenv('WINEDEBUG', '-all', true)
		os.setenv('QEMU_STRACE', '1', true)
		println('HWTEST WINE32 starting the console executable with direct serial output')
		run_workload(['/usr/bin/wine32', '/usr/share/wine/vinix-wine-smoke32.exe'])!
		println('HWTEST WINE32 console executable exited successfully, waiting for the server')
		run_workload(['/usr/bin/wineserver32', '-w'])!
		return error('diagnostic run complete; run the normal smoke for qualification')
	} $else {
		return run_workload(['/usr/bin/wine-smoke32'])
	}
}

fn runtime() ! {
	setup_display()!
	mut server := os.new_process('/usr/bin/Xvfb')
	server.set_args([display, '-screen', '0', '800x600x24', '-nolisten', 'tcp', '-auth', authority])
	server.run()
	defer {
		if server.is_alive() {
			server.signal_term()
			server.wait()
		}
		server.close()
	}
	deadline := time.sys_mono_now() + 10 * time.second
	for !x11auth.socket_matches(c'/', &char(display.str), 0, 0) {
		if !server.is_alive() || time.sys_mono_now() >= deadline {
			return error('Xvfb did not start its local display')
		}
		time.sleep(100 * time.millisecond)
	}
	println('HWTEST WINE X11 READY')
	mut failed := []string{}
	println('HWTEST WINE running /usr/bin/wine-smoke')
	run_workload(['/usr/bin/wine-smoke']) or { failed << err.msg() }
	println('HWTEST WINE running /usr/bin/wine-smoke32')
	wine32() or { failed << err.msg() }
	if failed.len > 0 { return error(failed.join(', ')) }
}

fn main() {
	println('HWTEST START signed-wine-runtime')
	runtime() or {
		println('HWTEST FAIL signed-wine-runtime: ${err}')
		C.reboot(0x4321fedc)
		return
	}
	println('HWTEST PASS signed-wine-runtime')
	C.reboot(0x4321fedc)
}
