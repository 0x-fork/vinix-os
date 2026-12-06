// SPDX-License-Identifier: GPL-2.0-or-later
module bootinit

// Linux PID 1 for the reference boot. The test remains a separate, unchanged
// ELF: the same probe can be run directly or installed as Vinix's init.
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

fn C.open(&char, i32, ...) i32
fn C.close(i32) i32
fn C.dup2(i32, i32) i32
fn C.mkdir(&char, u32) i32
fn C.mount(&char, &char, &char, usize, voidptr) i32
fn C.syscall(isize, ...) isize
fn C.fork() i32
fn C.getpid() i32
fn C.execv(&char, &&char) i32
fn C.waitpid(i32, &i32, i32) i32
fn C._exit(i32)
fn C.__errno_location() &i32
fn C.printf(&char, ...) i32
fn C.puts(&char) i32
fn C.fflush(voidptr) i32
fn C.sync()
fn C.reboot(i32) i32
fn C.pause() i32

fn finish(passed bool, stage &char, error i32) {
	if passed {
		C.puts(c'NTSYNC REFERENCE BOOT: PASS')
	} else {
		C.printf(c'NTSYNC REFERENCE BOOT: FAIL stage=%s errno_or_status=%d\n', stage, error)
	}
	unsafe { C.fflush(nil) }
	C.sync()
	C.reboot(C.RB_POWER_OFF)
	for { C.pause() }
}

fn mount_fs(source &char, target &char, kind &char) bool {
	result := unsafe { C.mount(source, target, kind, 0, nil) }
	return result == 0 || unsafe { *C.__errno_location() == C.EBUSY }
}

@[export: 'main']
pub fn run() i32 {
	unsafe {
		if C.getpid() != 1 {
			C.puts(c'NTSYNC REFERENCE BOOT: FAIL stage=requires-pid1 errno_or_status=0')
			return 1
		}
		C.mkdir(c'/dev', 0o755)
		C.mkdir(c'/proc', 0o755)
		C.mkdir(c'/tmp', 0o1777)
		if !mount_fs(c'devtmpfs', c'/dev', c'devtmpfs') {
			finish(false, c'mount-devtmpfs', *C.__errno_location())
		}
		console := C.open(c'/dev/console', C.O_RDWR | C.O_NOCTTY)
		if console < 0 { finish(false, c'open-console', *C.__errno_location()) }
		for descriptor in 0 .. 3 { C.dup2(console, descriptor) }
		if console > 2 { C.close(console) }
		C.puts(c'NTSYNC REFERENCE BOOT: START')
		if !mount_fs(c'proc', c'/proc', c'proc') {
			finish(false, c'mount-proc', *C.__errno_location())
		}

		mut device := C.open(c'/dev/ntsync', C.O_RDONLY | C.O_CLOEXEC)
		if device < 0 {
			module_fd := C.open(c'/ntsync.ko', C.O_RDONLY | C.O_CLOEXEC)
			if module_fd < 0 { finish(false, c'open-ntsync-module', *C.__errno_location()) }
			result := C.syscall(C.SYS_finit_module, module_fd, c'', 0)
			module_error := *C.__errno_location()
			C.close(module_fd)
			if result != 0 && module_error != C.EEXIST {
				finish(false, c'finit-module', module_error)
			}
			device = C.open(c'/dev/ntsync', C.O_RDONLY | C.O_CLOEXEC)
			if device < 0 { finish(false, c'open-ntsync', *C.__errno_location()) }
		}
		C.close(device)
		C.puts(c'NTSYNC REFERENCE BOOT: DRIVER READY')
		C.fflush(nil)

		child := C.fork()
		if child < 0 { finish(false, c'fork-probe', *C.__errno_location()) }
		if child == 0 {
			arguments := [&char(c'/ntsync-test'), &char(c'--reference'), &char(nil)]!
			C.execv(arguments[0], &arguments[0])
			C.printf(c'NTSYNC REFERENCE BOOT: FAIL stage=exec-probe errno_or_status=%d\n',
				*C.__errno_location())
			C.fflush(nil)
			C._exit(127)
		}
		mut status := i32(0)
		for {
			waited := C.waitpid(child, &status, 0)
			if waited == child { break }
			if waited < 0 && *C.__errno_location() == C.EINTR { continue }
			finish(false, c'wait-probe', *C.__errno_location())
		}
		// A zero raw wait status means a normal exit with status zero; signal
		// termination and every nonzero exit are failures.
		finish(status == 0, c'probe-exit', status)
	}
	return 1
}
