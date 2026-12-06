// SPDX-License-Identifier: GPL-2.0-or-later
module guestfixture

struct Slabs {
mut:
	sizes [32]u64
	live [32]u64
	rows i32
	large u64
}

fn churn_cycle() bool {
	unsafe {
		domain := open_domain()
		if domain < 0 { return false }
		sem := make_sem(domain, 0, 1)
		mutex := make_mutex(domain, 42, 1)
		event := make_event(domain, 0, 1)
		alias := C.dup(sem)
		if sem < 0 || mutex < 0 || event < 0 || alias < 0 { return false }
		mut fds := [u32(sem), u32(mutex), u32(event)]!
		mut owner := u32(42)
		good := wait_for(domain, wait_any, &fds[0], 1, 7, 0, now(C.CLOCK_MONOTONIC) + 1000000,
			0, C.ETIMEDOUT, untouched_index)
			&& wait_for(domain, wait_all, &fds[0], 3, 7, 0, 0, 0, C.ETIMEDOUT, untouched_index)
			&& event_state(event, 0, 1) && release(alias, 1, 0)
			&& call(mutex, mutex_kill, &owner, 0, 0, c'churn abandon owner')
			&& wait_for(domain, wait_all, &fds[0], 3, 7, 0, 0, 0, C.EOWNERDEAD, 0)
			&& unlock(mutex, 7, 1)
		C.close(domain)
		// The final objects outlive the domain descriptor and remain usable.
		retained := sem_state(alias, 0, 1) && event_state(event, 0, 0)
			&& mutex_state(mutex, 0, 0, false)
		C.close(sem); C.close(mutex); C.close(event); C.close(alias)
		return good && retained
	}
}

fn test_churn() bool {
	for _ in 0 .. 128 { if !churn_cycle() { return false } }
	return true
}

fn slab_snapshot(fd i32, target &Slabs) bool {
	unsafe {
		mut snapshot := &Slabs(target)
		*snapshot = Slabs{}
		mut data := [8192]char{}
		length := C.pread(fd, &data[0], sizeof(data) - 1, 0)
		if length <= 0 || length >= i64(sizeof(data)) { return false }
		data[int(length)] = 0
		mut position := 0
		mut large_seen := false
		for position < int(length) {
			mut size := u64(0)
			mut duplicate := u64(0)
			mut live := u64(0)
			mut pages := u64(0)
			if C.sscanf(&data[position], c'size-%lu %lu %lu %lu', &size, &duplicate, &live, &pages) == 4 {
				if snapshot.rows >= 32 || size != duplicate { return false }
				snapshot.sizes[snapshot.rows] = size
				snapshot.live[snapshot.rows] = live
				snapshot.rows++
			} else if C.sscanf(&data[position], c'large - - %lu', &snapshot.large) == 1 {
				large_seen = true
			}
			for position < int(length) && data[position] != char(10) { position++ }
			position++
		}
		return snapshot.rows > 0 && large_seen
	}
}

fn test_storage() bool {
	unsafe {
	observer := C.open(c'/proc/slabinfo', C.O_RDONLY | C.O_CLOEXEC)
	if !check(observer >= 0, c'open Vinix slab counters') { return false }
	defer { C.close(observer) }
	for _ in 0 .. 32 { if !churn_cycle() { return false } }
	// The native filesystem delays reclamation for its existing grace period.
	C.usleep(13000000)
	before := &Slabs(C.alloca(sizeof(Slabs)))
	after := &Slabs(C.alloca(sizeof(Slabs)))
	if !check(slab_snapshot(observer, before), c'baseline slab snapshot') { return false }
	for _ in 0 .. 200 { if !churn_cycle() { return false } }
	C.usleep(13000000)
	if !check(slab_snapshot(observer, after), c'final slab snapshot') { return false }
	mut good := check(before.rows == after.rows && before.large == after.large, c'churn large allocations remain flat')
	for i in 0 .. int(before.rows) {
		C.printf(c'NTSYNC SLAB: size=%lu before=%lu after=%lu cycles=200\n', before.sizes[i], before.live[i], after.live[i])
		good = check(before.sizes[i] == after.sizes[i] && before.live[i] == after.live[i], c'churn slab class remains flat') && good
	}
	C.printf(c'NTSYNC STORAGE: big_pages=%lu/%lu cycles=200\n', before.large, after.large)
	return good
	}
}
