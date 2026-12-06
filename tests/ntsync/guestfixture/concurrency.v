// SPDX-License-Identifier: GPL-2.0-or-later
module guestfixture

struct Job {
mut:
	domain i32
	operation u64 = wait_any
	objects [4]u32
	count u32 = 1
	owner u32 = 100
	alert u32
	timeout u64
	entered i32
	done i32
	result i32 = -99
	error i32 = -99
	index u32 = untouched_index
}

struct JobPair {
mut:
	items [2]Job
}

fn wait_worker(argument voidptr) voidptr {
	unsafe {
		mut job := &Job(argument)
		mut args := Wait{timeout: job.timeout, objs: u64(&job.objects[0]), count: job.count,
			owner: job.owner, alert: job.alert}
		C.__atomic_store_n(&job.entered, 1, 5)
		errno_address := C.__errno_location()
		*errno_address = 0
		job.result = C.ioctl(job.domain, job.operation, &args)
		job.error = *C.__errno_location()
		job.index = args.index
		C.__atomic_store_n(&job.done, 1, 5)
		return nil
	}
}

fn start_job(handle &C.pthread_t, job &Job) bool {
	if !check(C.pthread_create(handle, unsafe { nil }, wait_worker, job) == 0, c'create wait thread') { return false }
	for _ in 0 .. 3000 {
		if C.__atomic_load_n(&job.entered, 5) != 0 { break }
		C.usleep(1000)
	}
	return check(C.__atomic_load_n(&job.entered, 5) == 1, c'wait thread entered')
}

fn join_job(handle C.pthread_t, job &Job, error i32, index u32) bool {
	if !check(C.pthread_join(handle, unsafe { nil }) == 0, c'join wait thread') { return false }
	return check(job.result == if error == 0 { 0 } else { -1 }
		&& job.error == error && job.index == index, c'wait thread result/error/index')
}

fn wait_done(job &Job) bool {
	for _ in 0 .. 3000 {
		if C.__atomic_load_n(&job.done, 5) != 0 { return true }
		C.usleep(1000)
	}
	return check(false, c'signaled waiter did not finish')
}

fn signal_handler(_ i32) {}

fn test_concurrency() bool {
	unsafe {
		domain := open_domain()
		if domain < 0 { return false }
		defer { C.close(domain) }
		mut action := C.sigaction{sa_handler: signal_handler}
		C.sigemptyset(&action.sa_mask)
		if !check(C.sigaction(C.SIGUSR1, &action, nil) == 0, c'install interrupt handler without restart') { return false }
		// Pulse with queued waiters: manual wakes both; auto wakes exactly one.
		for manual in [u32(0), u32(1)]! {
			event := make_event(domain, manual, 0)
			if event < 0 { return false }
			mut threads := [2]C.pthread_t{}
			mut jobs := &JobPair(C.alloca(sizeof(JobPair)))
			*jobs = JobPair{}
			for i in 0 .. 2 {
				jobs.items[i] = Job{domain: domain, objects: [u32(event), u32(0), u32(0), u32(0)]!, timeout: now(C.CLOCK_MONOTONIC) + 5000000000}
				if !start_job(&threads[i], &jobs.items[i]) { return false }
			}
			C.usleep(50000)
			if !check(C.__atomic_load_n(&jobs.items[0].done, 5) + C.__atomic_load_n(&jobs.items[1].done, 5) == 0, c'event waiters block before pulse')
				|| !event_op(event, event_pulse, 0) { return false }
			wanted := if manual != 0 { 2 } else { 1 }
			for _ in 0 .. 3000 {
				if C.__atomic_load_n(&jobs.items[0].done, 5) + C.__atomic_load_n(&jobs.items[1].done, 5) >= wanted { break }
				C.usleep(1000)
			}
			C.usleep(20000)
			if !check(C.__atomic_load_n(&jobs.items[0].done, 5) + C.__atomic_load_n(&jobs.items[1].done, 5) == wanted, c'pulse wakes correct waiter count')
				|| !event_state(event, manual, 0) { return false }
			if manual == 0 && !event_op(event, event_set, 0) { return false }
			for i in 0 .. 2 { if !join_job(threads[i], &jobs.items[i], 0, 0) { return false } }
			C.close(event)
		}
		// A saturated recursive mutex can become acquirable without becoming
		// unowned: unlocking one level must wake a queued same-owner wait.
		saturated := make_mutex(domain, 99, ~u32(0))
		if saturated < 0 { return false }
		mut saturated_thread := C.pthread_t{}
		mut saturated_job := &Job(C.alloca(sizeof(Job)))
		*saturated_job = Job{domain: domain, owner: 99,
			objects: [u32(saturated), u32(0), u32(0), u32(0)]!, timeout: now(C.CLOCK_MONOTONIC) + 5000000000}
		if !start_job(&saturated_thread, saturated_job) { return false }
		C.usleep(50000)
		if !check(C.__atomic_load_n(&saturated_job.done, 5) == 0, c'saturated mutex blocks same owner')
			|| !unlock(saturated, 99, ~u32(0))
			|| !join_job(saturated_thread, saturated_job, 0, 0)
			|| !mutex_state(saturated, 99, ~u32(0), false) { return false }
		C.close(saturated)
		abandoned := make_mutex(domain, 99, 2)
		if abandoned < 0 { return false }
		mut abandoned_thread := C.pthread_t{}
		mut abandoned_job := &Job(C.alloca(sizeof(Job)))
		*abandoned_job = Job{domain: domain, owner: 100,
			objects: [u32(abandoned), u32(0), u32(0), u32(0)]!, timeout: now(C.CLOCK_MONOTONIC) + 5000000000}
		if !start_job(&abandoned_thread, abandoned_job) { return false }
		C.usleep(50000)
		mut dead_owner := u32(99)
		if !call(abandoned, mutex_kill, &dead_owner, 0, 0, c'kill owner with queued waiter')
			|| !join_job(abandoned_thread, abandoned_job, C.EOWNERDEAD, 0)
			|| !mutex_state(abandoned, 100, 1, false) { return false }
		C.close(abandoned)
		sem := make_sem(domain, 0, 2)
		event := make_event(domain, 0, 0)
		alert := make_event(domain, 0, 0)
		if sem < 0 || event < 0 || alert < 0 { return false }
		defer { C.close(sem); C.close(event); C.close(alert) }
		mut handle := C.pthread_t{}
		mut job := &Job(C.alloca(sizeof(Job)))
		*job = Job{domain: domain, operation: wait_all, count: 2,
			objects: [u32(sem), u32(event), u32(0), u32(0)]!, timeout: now(C.CLOCK_MONOTONIC) + 5000000000}
		if !start_job(&handle, job) { return false }
		C.usleep(50000)
		if !event_op(event, event_pulse, 0) || !release(sem, 1, 0) { return false }
		C.usleep(20000)
		if !check(C.__atomic_load_n(&job.done, 5) == 0, c'wait-all ignores pulse while another object is missing')
			|| !sem_state(sem, 1, 2) || !event_op(event, event_set, 0)
			|| !join_job(handle, job, 0, 0) || !sem_state(sem, 0, 2)
			|| !event_state(event, 0, 0) { return false }
		// Alert wakes both wait kinds without consuming any ordinary member.
		for operation in [wait_any, wait_all]! {
			*job = Job{domain: domain, operation: operation, objects: [u32(sem), u32(0), u32(0), u32(0)]!,
				alert: u32(alert), timeout: now(C.CLOCK_MONOTONIC) + 5000000000}
			if !start_job(&handle, job) { return false }
			C.usleep(20000)
			if !event_op(alert, event_set, 0) || !join_job(handle, job, 0, 1)
				|| !sem_state(sem, 0, 2) || !event_state(alert, 0, 0) { return false }
		}
		// The signal interrupts an infinite wait and preserves the output index.
		for operation in [wait_any, wait_all]! {
			*job = Job{domain: domain, operation: operation, objects: [u32(sem), u32(0), u32(0), u32(0)]!, timeout: infinite_timeout}
			if !start_job(&handle, job) { return false }
			C.usleep(50000)
			// Repeat delivery until completion, covering a signal that arrives
			// just before the worker has actually entered the blocking ioctl.
			for _ in 0 .. 3000 {
				if C.__atomic_load_n(&job.done, 5) != 0 { break }
				C.pthread_kill(handle, C.SIGUSR1)
				C.usleep(1000)
			}
			if !check(C.__atomic_load_n(&job.done, 5) == 1, c'interrupt infinite waiter')
				|| !join_job(handle, job, C.EINTR, untouched_index) { return false }
		}
		// Exercise arrival before, during and after queue insertion. Exactly
		// one semaphore unit must be transferred in each schedule.
		for round in 0 .. 100 {
			*job = Job{domain: domain, objects: [u32(sem), u32(0), u32(0), u32(0)]!, timeout: now(C.CLOCK_MONOTONIC) + 3000000000}
			if round % 3 == 0 && !release(sem, 1, 0) { return false }
			if !start_job(&handle, job) { return false }
			if round % 3 == 2 { C.usleep(1000) }
			if round % 3 != 0 && !release(sem, 1, 0) { return false }
			if !join_job(handle, job, 0, 0) || !sem_state(sem, 0, 2) { return false }
		}
		return true
	}
}

fn test_close_lifetime() bool {
	unsafe {
		// Waits pin the domain and their objects, independently of all the
		// descriptor numbers from which they were looked up.
		for operation in [wait_any, wait_all]! {
			domain := open_domain()
			if domain < 0 { return false }
			event := make_event(domain, 0, 0)
			if event < 0 { C.close(domain); return false }
			alias := C.dup(event)
			if !check(alias >= 0, c'alias blocked wait member') { return false }
			mut handle := C.pthread_t{}
			mut job := &Job(C.alloca(sizeof(Job)))
			*job = Job{domain: domain, operation: operation, objects: [u32(event), u32(0), u32(0), u32(0)]!, timeout: now(C.CLOCK_MONOTONIC) + 5000000000}
			if !start_job(&handle, job) { return false }
			C.usleep(50000)
			if !check(C.close(domain) == 0 && C.close(event) == 0, c'close domain and member during wait') { return false }
			// Reuse the now-free descriptor numbers with unrelated resources.
			first := C.open(c'/dev/null', C.O_RDONLY)
			second := open_domain()
			if first < 0 || second < 0 { return false }
			if !event_op(alias, event_set, 0) || !wait_done(job)
				|| !join_job(handle, job, 0, 0) { return false }
			C.close(first); C.close(second); C.close(alias)
		}
		// With no descriptor left that could signal the object, the pinned
		// object remains alive until the pending wait reaches its deadline.
		domain := open_domain()
		event := make_event(domain, 0, 0)
		if domain < 0 || event < 0 { return false }
		mut handle := C.pthread_t{}
		mut job := &Job(C.alloca(sizeof(Job)))
		*job = Job{domain: domain, objects: [u32(event), u32(0), u32(0), u32(0)]!, timeout: now(C.CLOCK_MONOTONIC) + 150000000}
		if !start_job(&handle, job) { return false }
		C.usleep(50000)
		C.close(event); C.close(domain)
		return join_job(handle, job, C.ETIMEDOUT, untouched_index)
	}
}

struct Contender {
mut:
	domain i32
	mutex i32
	owner u32
	value &i32 = unsafe { nil }
	start &i32 = unsafe { nil }
	bad i32
}

fn contend(argument voidptr) voidptr {
	unsafe {
		mut worker := &Contender(argument)
		for C.__atomic_load_n(worker.start, 5) == 0 { C.usleep(100) }
		mut object := u32(worker.mutex)
		for i in 0 .. 10000 {
			mut args := Wait{timeout: now(C.CLOCK_MONOTONIC) + 10000000000, objs: u64(&object), count: 1, owner: worker.owner}
			if C.ioctl(worker.domain, wait_any, &args) != 0 || args.index != 0 { worker.bad = 1; return nil }
			previous := *worker.value
			if i % 97 == 0 { C.usleep(1) }
			*worker.value = previous + 1
			mut released := Mutex{owner: worker.owner}
			if C.ioctl(worker.mutex, mutex_unlock, &released) != 0 || released.count != 1 { worker.bad = 2; return nil }
		}
		return nil
	}
}

fn test_contention() bool {
	unsafe {
		domain := open_domain()
		if domain < 0 { return false }
		defer { C.close(domain) }
		mutex := make_mutex(domain, 0, 0)
		if mutex < 0 { return false }
		defer { C.close(mutex) }
		mut counter := i32(0)
		mut start := i32(0)
		mut threads := [4]C.pthread_t{}
		mut workers := [4]Contender{}
		for i in 0 .. 4 {
			workers[i] = Contender{domain: domain, mutex: mutex, owner: u32(i + 1), value: &counter, start: &start}
			if !check(C.pthread_create(&threads[i], nil, contend, &workers[i]) == 0, c'start mutex contender') { return false }
		}
		C.__atomic_store_n(&start, 1, 5)
		mut good := true
		for i in 0 .. 4 {
			good = check(C.pthread_join(threads[i], nil) == 0 && workers[i].bad == 0, c'join mutex contender') && good
		}
		C.printf(c'NTSYNC CONTENTION: threads=4 rounds=10000 counter=%d\n', counter)
		return check(counter == 40000, c'mutex protects shared increments') && mutex_state(mutex, 0, 0, false) && good
	}
}
