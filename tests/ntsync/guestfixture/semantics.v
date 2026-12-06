// SPDX-License-Identifier: GPL-2.0-or-later
module guestfixture

fn test_semaphore() bool {
	domain := open_domain()
	if domain < 0 { return false }
	defer { C.close(domain) }
	sem := make_sem(domain, 2, 3)
	zero := make_sem(domain, 0, 0)
	if sem < 0 || zero < 0 { return false }
	defer { C.close(sem); C.close(zero) }
	mut invalid := Sem{count: 4, max: 3}
	mut overflow := u32(4)
	if !check(C.fcntl(sem, C.F_GETFD) == C.FD_CLOEXEC, c'created descriptors have close-on-exec')
		|| !call(domain, create_sem, &invalid, -1, C.EINVAL, c'count exceeds semaphore maximum')
		|| !sem_state(sem, 2, 3)
		|| !wait_one(domain, sem, 1, 0) || !sem_state(sem, 1, 3)
		|| !wait_one(domain, sem, 2, 0) || !sem_state(sem, 0, 3)
		|| !wait_one(domain, sem, 3, C.ETIMEDOUT)
		|| !release(sem, 0, 0) || !release(sem, 3, 0)
		|| !call(sem, sem_release, &overflow, -1, C.EOVERFLOW, c'semaphore overflow')
		|| !check(overflow == 4, c'overflow preserves release argument')
		|| !sem_state(sem, 3, 3)
		|| !wait_one(domain, zero, 4, C.ETIMEDOUT) || !release(zero, 0, 0) { return false }
	wide := make_sem(domain, ~u32(0) - 1, ~u32(0))
	if wide < 0 { return false }
	defer { C.close(wide) }
	overflow = 1
	return release(wide, 1, ~u32(0) - 1)
		&& call(wide, sem_release, &overflow, -1, C.EOVERFLOW, c'32-bit semaphore overflow')
		&& sem_state(wide, ~u32(0), ~u32(0))
}

fn test_mutex() bool {
	domain := open_domain()
	if domain < 0 { return false }
	defer { C.close(domain) }
	mutex := make_mutex(domain, 0, 0)
	saturated := make_mutex(domain, 99, ~u32(0))
	if mutex < 0 || saturated < 0 { return false }
	defer { C.close(mutex); C.close(saturated) }
	mut invalid := Mutex{owner: 0, count: 1}
	if !call(domain, create_mutex, &invalid, -1, C.EINVAL, c'owned count requires owner') { return false }
	invalid = Mutex{owner: 1, count: 0}
	if !call(domain, create_mutex, &invalid, -1, C.EINVAL, c'owner requires owned count')
		|| !mutex_state(mutex, 0, 0, false)
		|| !wait_one(domain, mutex, 42, 0) || !mutex_state(mutex, 42, 1, false)
		|| !wait_one(domain, mutex, 42, 0) || !mutex_state(mutex, 42, 2, false)
		|| !wait_one(domain, mutex, 43, C.ETIMEDOUT) { return false }
	invalid = Mutex{owner: 43, count: 0xfeedface}
	if !call(mutex, mutex_unlock, &invalid, -1, C.EPERM, c'wrong mutex unlock owner')
		|| !check(invalid.count == 0xfeedface, c'failed unlock preserves output') { return false }
	invalid.owner = 0
	if !call(mutex, mutex_unlock, &invalid, -1, C.EINVAL, c'zero mutex unlock owner')
		|| !unlock(mutex, 42, 2) || !mutex_state(mutex, 42, 1, false)
		|| !unlock(mutex, 42, 1) || !mutex_state(mutex, 0, 0, false)
		|| !wait_one(domain, saturated, 99, C.ETIMEDOUT)
		|| !unlock(saturated, 99, ~u32(0))
		|| !wait_one(domain, saturated, 99, 0) { return false }
	mut owner := u32(0)
	if !call(mutex, mutex_kill, &owner, -1, C.EINVAL, c'zero killed owner')
		|| !wait_one(domain, mutex, 42, 0) { return false }
	owner = 43
	if !call(mutex, mutex_kill, &owner, -1, C.EPERM, c'wrong killed owner') { return false }
	owner = 42
	if !call(mutex, mutex_kill, &owner, 0, 0, c'kill mutex owner')
		|| !mutex_state(mutex, 0, 0, true) || !mutex_state(mutex, 0, 0, true) { return false }
	invalid.owner = 42
	return call(mutex, mutex_unlock, &invalid, -1, C.EPERM, c'unlock abandoned mutex')
		&& wait_one(domain, mutex, 77, C.EOWNERDEAD) && mutex_state(mutex, 77, 1, false)
		&& unlock(mutex, 77, 1)
}

fn test_event() bool {
	domain := open_domain()
	if domain < 0 { return false }
	defer { C.close(domain) }
	manual := make_event(domain, 7, 9)
	auto := make_event(domain, 0, 2)
	if manual < 0 || auto < 0 { return false }
	defer { C.close(manual); C.close(auto) }
	if !event_state(manual, 1, 1) || !event_state(auto, 0, 1)
		|| !wait_one(domain, manual, 1, 0) || !wait_one(domain, manual, 2, 0)
		|| !event_state(manual, 1, 1) || !event_op(manual, event_reset, 1)
		|| !event_op(manual, event_reset, 0) || !wait_one(domain, manual, 3, C.ETIMEDOUT)
		|| !wait_one(domain, auto, 1, 0) || !event_state(auto, 0, 0)
		|| !wait_one(domain, auto, 1, C.ETIMEDOUT)
		|| !event_op(auto, event_set, 0) || !event_op(auto, event_set, 1)
		|| !event_op(auto, event_reset, 1) || !event_state(auto, 0, 0) { return false }
	// With no queued waiters, pulse leaves either event reset, including an
	// event which was already signaled before the pulse.
	return event_op(manual, event_pulse, 0) && event_state(manual, 1, 0)
		&& event_op(auto, event_set, 0) && event_op(auto, event_pulse, 1)
		&& event_state(auto, 0, 0)
}

fn test_waits() bool {
	domain := open_domain()
	if domain < 0 { return false }
	defer { C.close(domain) }
	sem := make_sem(domain, 1, 3)
	mutex := make_mutex(domain, 10, 1)
	auto := make_event(domain, 0, 1)
	alert := make_event(domain, 0, 1)
	if sem < 0 || mutex < 0 || auto < 0 || alert < 0 { return false }
	defer { C.close(sem); C.close(mutex); C.close(auto); C.close(alert) }
	mut objects := [u32(sem), u32(mutex), u32(auto)]!
	if !wait_for(domain, wait_all, &objects[0], 3, 20, 0, 0, 0, C.ETIMEDOUT, untouched_index)
		|| !sem_state(sem, 1, 3) || !event_state(auto, 0, 1)
		|| !unlock(mutex, 10, 1)
		|| !wait_for(domain, wait_all, &objects[0], 3, 20, u32(alert), 0, 0, 0, 0)
		|| !sem_state(sem, 0, 3) || !event_state(auto, 0, 0)
		|| !mutex_state(mutex, 20, 1, false) || !event_state(alert, 0, 1)
		|| !wait_for(domain, wait_all, &objects[0], 3, 20, u32(alert), 0, 0, 0, 3)
		|| !mutex_state(mutex, 20, 1, false) || !event_state(alert, 0, 0) { return false }
	// WAIT_ANY chooses the earliest available entry; an alert is last.
	if !release(sem, 2, 0) || !event_op(auto, event_set, 0) || !event_op(alert, event_set, 0)
		|| !wait_for(domain, wait_any, &objects[0], 3, 30, u32(alert), 0, 0, 0, 0)
		|| !sem_state(sem, 1, 3) || !event_state(auto, 0, 1) || !event_state(alert, 0, 1) { return false }
	mut duplicate := [u32(sem), u32(sem)]!
	if !wait_for(domain, wait_any, &duplicate[0], 2, 1, 0, 0, 0, 0, 0)
		|| !sem_state(sem, 0, 3)
		|| !wait_for(domain, wait_any, &objects[0], 3, 30, u32(alert), 0, 0, 0, 2)
		|| !wait_for(domain, wait_any, &objects[0], 3, 30, u32(alert), 0, 0, 0, 3)
		|| !event_state(alert, 0, 0) { return false }
	// Abandonment reports EOWNERDEAD after atomically acquiring every member.
	mut owner := u32(20)
	if !call(mutex, mutex_kill, &owner, 0, 0, c'kill wait-all member')
		|| !release(sem, 1, 0) || !event_op(auto, event_set, 0)
		|| !wait_for(domain, wait_all, &objects[0], 3, 31, 0, 0, 0, C.EOWNERDEAD, 0)
		|| !sem_state(sem, 0, 3) || !event_state(auto, 0, 0)
		|| !mutex_state(mutex, 31, 1, false) { return false }
	// Current Linux permits a same-domain semaphore in the alert slot. It
	// acquires that object using its normal semantics when the alert wins.
	if !release(sem, 1, 0)
		|| !wait_for(domain, wait_any, unsafe { nil }, 0, 1, u32(sem), 0, 0, 0, 0)
		|| !sem_state(sem, 0, 3)
		|| !event_op(alert, event_set, 0)
		|| !wait_for(domain, wait_all, unsafe { nil }, 0, 1, u32(alert), 0, 0, 0, 0)
		|| !event_state(alert, 0, 1) { return false }
	return wait_for(domain, wait_any, unsafe { nil }, 0, 1, 0, 0, 0, C.ETIMEDOUT, untouched_index)
		&& wait_for(domain, wait_all, unsafe { nil }, 0, 1, 0, 0, 0, 0, 0)
}

fn test_validation() bool {
	unsafe {
	domain := open_domain()
	other := open_domain()
	if domain < 0 || other < 0 { return false }
	defer { C.close(domain); C.close(other) }
	sem := make_sem(domain, 1, 1)
	event := make_event(domain, 1, 1)
	foreign := make_event(other, 1, 1)
	ordinary := C.open(c'/dev/null', C.O_RDWR)
	alias := C.dup(event)
	control_alias := C.dup(domain)
	if sem < 0 || event < 0 || foreign < 0 || ordinary < 0 || alias < 0 || control_alias < 0 { return false }
	defer { C.close(sem); C.close(event); C.close(foreign); C.close(ordinary); C.close(alias); C.close(control_alias) }
	mut out := [u32(0), u32(0)]!
	if !call(domain, 0, &out[0], -1, C.ENOTTY, c'unknown domain ioctl')
		|| !call(event, 0, &out[0], -1, C.ENOTTY, c'unknown object ioctl')
		|| !call(event, sem_read, &out[0], -1, C.EINVAL, c'wrong object type read')
		|| !call(sem, event_set, &out[0], -1, C.EINVAL, c'wrong object type transition')
		|| !wait_one(control_alias, event, 1, 0) { return false }
	mut objects := [u32(event), u32(alias)]!
	if !wait_for(domain, wait_all, &objects[0], 2, 1, 0, 0, 0, C.EINVAL, untouched_index)
		|| !wait_for(domain, wait_any, &objects[0], 2, 1, 0, 0, 0, 0, 0)
		|| !wait_for(domain, wait_all, &objects[0], 1, 1, u32(alias), 0, 0, C.EINVAL, untouched_index)
		|| !wait_for(domain, wait_any, &objects[0], 1, 1, u32(alias), 0, 0, 0, 0) { return false }
	for invalid in [i32(-1), ordinary, domain, foreign]! {
		objects[0] = u32(invalid)
		if !wait_for(domain, wait_any, &objects[0], 1, 1, 0, 0, 0, C.EINVAL, untouched_index)
			|| !wait_for(domain, wait_all, &objects[0], 1, 1, 0, 0, 0, C.EINVAL, untouched_index)
			|| !wait_for(domain, wait_any, unsafe { nil }, 0, 1, u32(invalid), 0, 0, C.EINVAL, untouched_index) { return false }
	}
	objects[0] = u32(event)
	mut args := Wait{objs: u64(&objects[0]), count: 1, owner: 0}
	if !call(domain, wait_any, &args, -1, C.EINVAL, c'zero wait owner') { return false }
	args.owner = 1
	args.pad = 1
	if !call(domain, wait_any, &args, -1, C.EINVAL, c'nonzero wait padding') { return false }
	args.pad = 0
	args.flags = 2
	if !call(domain, wait_all, &args, -1, C.EINVAL, c'unknown wait flags') { return false }
	args.flags = 0
	args.count = 65
	args.objs = 1
	if !call(domain, wait_any, &args, -1, C.EINVAL, c'too many wait objects before copy') { return false }
	args.count = 1
	if !call(domain, wait_any, &args, -1, C.EFAULT, c'bad wait object array')
		|| !call(domain, wait_all, voidptr(1), -1, C.EFAULT, c'bad wait structure')
		|| !call(domain, create_sem, voidptr(1), -1, C.EFAULT, c'bad create structure') { return false }
	// Boundary at the public maximum, including the separately allowed alert.
	mut many := [64]u32{}
	mut made := 0
	defer { for i in 0 .. made { C.close(i32(many[i])) } }
	for i in 0 .. 64 {
		fd := make_event(domain, 1, 1)
		if fd < 0 { return false }
		many[i] = u32(fd)
		made++
	}
	return wait_for(domain, wait_all, &many[0], 64, 1, u32(event), 0, 0, 0, 0)
		&& wait_for(domain, wait_any, &many[0], 64, 1, u32(event), 0, 0, 0, 0)
	}
}

fn test_faults() bool {
	unsafe {
		domain := open_domain()
		if domain < 0 { return false }
		defer { C.close(domain) }
		sem := make_sem(domain, 1, 3)
		mutex := make_mutex(domain, 7, 2)
		event := make_event(domain, 0, 0)
		if sem < 0 || mutex < 0 || event < 0 { return false }
		defer { C.close(sem); C.close(mutex); C.close(event) }
		page := C.sysconf(C._SC_PAGESIZE)
		if page <= 0 { return false }
		memory := C.mmap(nil, u64(page * 2), C.PROT_READ | C.PROT_WRITE, C.MAP_PRIVATE | C.MAP_ANONYMOUS, -1, 0)
		if !check(memory != voidptr(-1), c'allocate fault boundary') { return false }
		defer { C.munmap(memory, u64(page * 2)) }
		if !check(C.mprotect(voidptr(u64(memory) + u64(page)), u64(page), C.PROT_NONE) == 0, c'guard page') { return false }
		// An incomplete 8-byte input must not create an object.
		short := voidptr(u64(memory) + u64(page) - 4)
		if !call(domain, create_event, short, -1, C.EFAULT, c'create spans inaccessible page') { return false }
		object := &u32(C.alloca(sizeof(u32)))
		*object = u32(sem)
		mut request := &Wait(memory)
		*request = Wait{objs: u64(object), count: 1}
		if !check(C.mprotect(memory, u64(page), C.PROT_READ) == 0, c'read-only wait structure')
			|| !call(domain, wait_any, request, -1, C.EFAULT, c'wait acquisition precedes copyout fault')
			|| !sem_state(sem, 0, 3) { return false }
		if !check(C.mprotect(memory, u64(page), C.PROT_READ | C.PROT_WRITE) == 0, c'restore writable structure') { return false }
		*(&u32(memory)) = 2
		if !check(C.mprotect(memory, u64(page), C.PROT_READ) == 0, c'read-only release')
			|| !call(sem, sem_release, memory, -1, C.EFAULT, c'release mutation precedes copyout fault')
			|| !sem_state(sem, 2, 3) { return false }
		if !check(C.mprotect(memory, u64(page), C.PROT_READ | C.PROT_WRITE) == 0, c'restore writable unlock') { return false }
		*(&Mutex(memory)) = Mutex{owner: 7, count: 0x12345678}
		if !check(C.mprotect(memory, u64(page), C.PROT_READ) == 0, c'read-only unlock')
			|| !call(mutex, mutex_unlock, memory, -1, C.EFAULT, c'unlock mutation precedes copyout fault')
			|| !mutex_state(mutex, 7, 1, false)
			|| !call(event, event_set, voidptr(1), -1, C.EFAULT, c'set mutation precedes copyout fault')
			|| !event_state(event, 0, 1)
			|| !call(event, event_reset, voidptr(1), -1, C.EFAULT, c'reset mutation precedes copyout fault')
			|| !event_state(event, 0, 0)
			|| !call(sem, sem_read, voidptr(1), -1, C.EFAULT, c'bad read output') { return false }
		return true
	}
}

fn test_timeouts() bool {
	unsafe {
	domain := open_domain()
	if domain < 0 { return false }
	defer { C.close(domain) }
	sem := make_sem(domain, 0, 1)
	if sem < 0 { return false }
	defer { C.close(sem) }
	mut object := u32(sem)
	for realtime in [false, true]! {
		clock := if realtime { i32(C.CLOCK_REALTIME) } else { i32(C.CLOCK_MONOTONIC) }
		flags := if realtime { u32(1) } else { u32(0) }
		for operation in [wait_any, wait_all]! {
			before := now(C.CLOCK_MONOTONIC)
			deadline := now(clock) + 20000000
			if !wait_for(domain, operation, &object, 1, 1, 0, deadline, flags, C.ETIMEDOUT, untouched_index) { return false }
			elapsed := now(C.CLOCK_MONOTONIC) - before
			if !check(elapsed >= 10000000 && elapsed < 3000000000, c'absolute timeout and clock selection') { return false }
		}
		if !wait_for(domain, wait_any, unsafe { nil }, 0, 1, 0, now(clock) + 20000000,
			flags, C.ETIMEDOUT, untouched_index) { return false }
	}
	return release(sem, 1, 0) && wait_one(domain, sem, 1, 0)
	}
}
