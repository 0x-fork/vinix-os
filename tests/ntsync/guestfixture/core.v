// SPDX-License-Identifier: GPL-2.0-or-later
// The wire layout and outcomes are shared by Linux and Vinix. No kernel
// implementation is imported into this userspace test.
@[has_globals]
module guestfixture

#include <alloca.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

fn C.alloca(u64) voidptr
fn C.open(&char, i32, ...) i32
fn C.close(i32) i32
fn C.dup(i32) i32
fn C.dup2(i32, i32) i32
fn C.fcntl(i32, i32, ...) i32
fn C.ioctl(i32, u64, ...) i32
fn C.__errno_location() &i32
fn C.clock_gettime(i32, &C.timespec) i32
fn C.usleep(u32) i32
fn C.pread(i32, voidptr, u64, i64) i64
fn C.printf(&char, ...) i32
fn C.puts(&char) i32
fn C.fflush(voidptr) i32
fn C.strcmp(&char, &char) i32
fn C.sscanf(&char, &char, ...) i32
fn C.memcmp(voidptr, voidptr, u64) i32
fn C.getpid() i32
fn C.pause() i32
fn C.sysconf(i32) i64
fn C.mmap(voidptr, u64, i32, i32, i32, i64) voidptr
fn C.mprotect(voidptr, u64, i32) i32
fn C.munmap(voidptr, u64) i32
fn C.pthread_create(&C.pthread_t, voidptr, fn (voidptr) voidptr, voidptr) i32
fn C.pthread_join(C.pthread_t, voidptr) i32
fn C.pthread_kill(C.pthread_t, i32) i32
fn C.sigaction(i32, &C.sigaction, &C.sigaction) i32
fn C.sigemptyset(&C.sigset_t) i32
fn C.__atomic_fetch_add(&i32, i32, i32) i32
fn C.__atomic_load_n(&i32, i32) i32
fn C.__atomic_store_n(&i32, i32, i32)

@[typedef]
struct C.pthread_t {}
@[typedef]
struct C.sigset_t {}
struct C.sigaction {
mut:
	sa_handler fn (i32) = unsafe { nil }
	sa_mask C.sigset_t
	sa_flags i32
}
struct C.timespec {
mut:
	tv_sec i64
	tv_nsec i64
}

const create_sem = u64(0x40084e80)
const sem_release = u64(0xc0044e81)
const wait_any = u64(0xc0284e82)
const wait_all = u64(0xc0284e83)
const create_mutex = u64(0x40084e84)
const mutex_unlock = u64(0xc0084e85)
const mutex_kill = u64(0x40044e86)
const create_event = u64(0x40084e87)
const event_set = u64(0x80044e88)
const event_reset = u64(0x80044e89)
const event_pulse = u64(0x80044e8a)
const sem_read = u64(0x80084e8b)
const mutex_read = u64(0x80084e8c)
const event_read = u64(0x80084e8d)
const untouched_index = u32(0xfeedbeef)
const infinite_timeout = ~u64(0)

struct Sem {
mut:
	count u32
	max u32
}
struct Mutex {
mut:
	owner u32
	count u32
}
struct Event {
mut:
	manual u32
	signaled u32
}
struct Wait {
mut:
	timeout u64
	objs u64
	count u32
	index u32 = untouched_index
	flags u32
	owner u32 = 123
	alert u32
	pad u32
}

__global (
	checks u64
	failures u64
	device &char = c'/dev/ntsync'
)

fn check(value bool, name &char) bool {
	checks++
	if !value {
		failures++
		C.printf(c'NTSYNC FAIL: %s\n', name)
		unsafe { C.fflush(nil) }
	}
	return value
}

fn call(fd i32, request u64, argument voidptr, result i32, error i32, name &char) bool {
	unsafe {
		errno_address := C.__errno_location()
		*errno_address = 0
		actual := C.ioctl(fd, request, argument)
		err := *C.__errno_location()
		checks++
		if actual != result || err != error {
			failures++
			C.printf(c'NTSYNC FAIL: %s ioctl=%lx fd=%d result=%d errno=%d expected=%d/%d\n',
				name, request, fd, actual, err, result, error)
			C.fflush(nil)
			return false
		}
		return true
	}
}

fn open_domain() i32 {
	fd := C.open(device, C.O_RDONLY | C.O_CLOEXEC)
	check(fd >= 0, c'open synchronization domain')
	return fd
}

fn make_sem(domain i32, count u32, maximum u32) i32 {
	mut args := Sem{count: count, max: maximum}
	fd := C.ioctl(domain, create_sem, &args)
	check(fd >= 0, c'create semaphore')
	return fd
}

fn make_mutex(domain i32, owner u32, count u32) i32 {
	mut args := Mutex{owner: owner, count: count}
	fd := C.ioctl(domain, create_mutex, &args)
	check(fd >= 0, c'create mutex')
	return fd
}

fn make_event(domain i32, manual u32, signaled u32) i32 {
	mut args := Event{manual: manual, signaled: signaled}
	fd := C.ioctl(domain, create_event, &args)
	check(fd >= 0, c'create event')
	return fd
}

fn sem_state(fd i32, count u32, maximum u32) bool {
	mut value := Sem{count: 0xdeadbeef, max: 0xdeadbeef}
	return call(fd, sem_read, &value, 0, 0, c'read semaphore')
		&& check(value.count == count && value.max == maximum, c'semaphore state')
}

fn mutex_state(fd i32, owner u32, count u32, abandoned bool) bool {
	mut value := Mutex{owner: 0xdeadbeef, count: 0xdeadbeef}
	return call(fd, mutex_read, &value, if abandoned { -1 } else { 0 },
		if abandoned { C.EOWNERDEAD } else { 0 }, c'read mutex')
		&& check(value.owner == owner && value.count == count, c'mutex state')
}

fn event_state(fd i32, manual u32, signaled u32) bool {
	mut value := Event{manual: 0xdeadbeef, signaled: 0xdeadbeef}
	return call(fd, event_read, &value, 0, 0, c'read event')
		&& check(value.manual == manual && value.signaled == signaled, c'event state')
}

fn event_op(fd i32, operation u64, previous u32) bool {
	mut output := u32(0xdeadbeef)
	return call(fd, operation, &output, 0, 0, c'event transition')
		&& check(output == previous, c'event transition returns old state')
}

fn release(fd i32, amount u32, previous u32) bool {
	mut output := amount
	return call(fd, sem_release, &output, 0, 0, c'release semaphore')
		&& check(output == previous, c'semaphore release returns old count')
}

fn unlock(fd i32, owner u32, previous u32) bool {
	mut value := Mutex{owner: owner, count: 0xdeadbeef}
	return call(fd, mutex_unlock, &value, 0, 0, c'unlock mutex')
		&& check(value.owner == owner && value.count == previous, c'unlock changes only count output')
}

fn now(clock i32) u64 {
	mut time := C.timespec{}
	if C.clock_gettime(clock, &time) != 0 { return 0 }
	return u64(time.tv_sec) * 1000000000 + u64(time.tv_nsec)
}

fn wait_for(domain i32, operation u64, objects &u32, count u32, owner u32, alert u32,
	timeout u64, flags u32, error i32, index u32) bool {
	mut args := Wait{timeout: timeout, objs: u64(objects), count: count, owner: owner,
		alert: alert, flags: flags}
	before := args
	if !call(domain, operation, &args, if error == 0 { 0 } else { -1 }, error, c'wait') { return false }
	if !check(args.index == index, c'wait index') { return false }
	args.index = before.index
	return check(C.memcmp(&args, &before, sizeof(Wait)) == 0, c'wait writes only index')
}

fn wait_one(domain i32, fd i32, owner u32, error i32) bool {
	mut object := u32(fd)
	return wait_for(domain, wait_any, &object, 1, owner, 0, 0, 0, error,
		if error == 0 || error == C.EOWNERDEAD { u32(0) } else { untouched_index })
}

fn group(name &char, action fn () bool) bool {
	start := checks
	before := failures
	good := action()
	if !good && failures == before { check(false, name) }
	C.printf(c'NTSYNC GROUP: %s checks=%lu failures=%lu\n', name, checks - start, failures - before)
	unsafe { C.fflush(nil) }
	return good && failures == before
}

@[export: 'main']
pub fn run(argc i32, argv &&char) i32 {
	unsafe {
		mut reference := false
		mut pause_after := true
		mut index := 1
		for index < argc {
			if C.strcmp(argv[index], c'--reference') == 0 { reference = true; pause_after = false }
			else if C.strcmp(argv[index], c'--guest-reference') == 0 { reference = true }
			else if C.strcmp(argv[index], c'--device') == 0 && index + 1 < argc { index++; device = argv[index] }
			else { C.puts(c'NTSYNC FAIL: invalid fixture argument'); return 2 }
			index++
		}
		if C.getpid() == 1 {
			serial := C.open(c'/dev/com1', C.O_WRONLY)
			if serial >= 0 { C.dup2(serial, 1); C.dup2(serial, 2); if serial > 2 { C.close(serial) } }
		}
		if !check(sizeof(Sem) == 8 && sizeof(Mutex) == 8 && sizeof(Event) == 8 && sizeof(Wait) == 40,
			c'Linux wire structure sizes') { return 1 }
		// Stop at the first failed group. In particular, an unsuccessful
		// concurrent group must terminate the process before another group
		// could reuse the outstanding workers' argument storage.
		mut good := group(c'semaphore', test_semaphore)
			&& group(c'mutex', test_mutex)
			&& group(c'event', test_event)
			&& group(c'waits-and-alerts', test_waits)
			&& group(c'validation', test_validation)
			&& group(c'copy-faults', test_faults)
			&& group(c'timeouts', test_timeouts)
			&& group(c'concurrency', test_concurrency)
			&& group(c'close-lifetime', test_close_lifetime)
			&& group(c'mutex-contention', test_contention)
			&& group(c'churn', test_churn)
		if good && !reference { good = group(c'retained-storage', test_storage) }
		C.printf(c'NTSYNC RESULT: checks=%lu failures=%lu\n', checks, failures)
		C.puts(if good && failures == 0 { c'NTSYNC CONFORMANCE: PASS' } else { c'NTSYNC CONFORMANCE: FAIL' })
		C.fflush(nil)
		if !good || failures != 0 { return 1 }
		if pause_after { for { C.pause() } }
	}
	return 0
}
