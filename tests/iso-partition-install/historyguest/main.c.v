// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os
import serialcore as _

#include <grp.h>
#include <sys/reboot.h>
#include <sys/wait.h>

fn C.fork() int
fn C.setgroups(int, voidptr) int
fn C.setgid(u32) int
fn C.setuid(u32) int
fn C.waitpid(int, &int, int) int
fn C._exit(int)
fn C.sync()
fn C.reboot(int) int

const prefix = 'VINIX INSTALLED ZSH:'
const home = '/home/history-test'

fn check_history() !string {
	mounts := os.read_lines('/proc/mounts')!
	if !mounts.any(it.starts_with('/dev/root / ext2 ')) {
		return 'LIVE ROOT'
	}
	if !os.exists(home) {
		mut accounts := os.open_append('/etc/passwd')!
		accounts.writeln('history-test:x:1000:1000:History test:${home}:/bin/sh')!
		accounts.close()
		os.mkdir_all('/home')!
		os.mkdir(home, mode: 0o700)!
		os.chown(home, 1000, 1000)!
		return 'INSTALLED ROOT'
	}
	if (os.stat(home)!).dev != (os.stat('/')!).dev {
		return error('the test home is outside the installed root')
	}
	pid := C.fork()
	if pid < 0 {
		return error('could not start a shell as the test user')
	}
	if pid == 0 {
		if C.setgroups(0, unsafe { nil }) != 0 || C.setgid(1000) != 0 || C.setuid(1000) != 0 {
			C._exit(1)
		}
		os.setenv('HOME', home, true)
		os.setenv('TMPDIR', home, true)
		os.setenv('USER', 'history-test', true)
		os.setenv('PATH', '/bin:/usr/bin', true)
		code := os.system_args(['/usr/libexec/witty-history-test', '/usr/bin/witty', '--history'])
		C._exit(if code == 0 { 0 } else { 1 })
	}
	mut status := 0
	if C.waitpid(pid, &status, 0) != pid || status != 0 {
		return error('the fresh account could not recall persisted Witty history')
	}
	return 'PASS'
}

fn main() {
	result := check_history() or {
		eprintln('${prefix} FAIL ${err}')
		C.reboot(C.RB_POWER_OFF)
		return
	}
	C.sync()
	println('${prefix} ${result}')
	C.reboot(C.RB_POWER_OFF)
}
