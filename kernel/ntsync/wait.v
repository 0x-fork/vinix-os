// SPDX-License-Identifier: GPL-2.0-only
// NT wait semantics adapted from Linux; see abi.v for attribution.
module ntsync

import errno
import event
import event.eventstruct
import katomic
import kbudget
import memory
import proc
import time
import usercopy

// Queue links belong to one syscall, not to a userspace thread ID. NT owner
// IDs are opaque u32 values and can legitimately be shared by callers.
struct WaitEntry {
mut:
	waiter   &Waiter         = unsafe { nil }
	object   &NtsyncResource = unsafe { nil }
	previous &WaitEntry      = unsafe { nil }
	next     &WaitEntry      = unsafe { nil }
	index    u32
	all      bool
	linked   bool
}

struct Waiter {
mut:
	owner      u32
	count      int
	total      int
	complete   bool
	owner_dead bool
	index      u32
	event      eventstruct.Event
	entries    [max_wait_objects]WaitEntry
}

struct FdList {
mut:
	// Linux's fd vector uses signed 32-bit integers even when V's native int
	// is wider. Widen only after importing the exact wire representation.
	numbers [max_wait_count]i32
}

struct WaitEvents {
mut:
	items [2]&eventstruct.Event
}

fn (this &NtsyncResource) available_locked(owner u32) bool {
	return match this.kind {
		.semaphore { this.count != 0 }
		.mutex { (this.owner == 0 || this.owner == owner) && this.count < ~u32(0) }
		.event { this.signaled }
		else { false }
	}
}

// Caller first checks availability while holding the common domain lock.
// Return whether the acquisition consumed an abandoned mutex state.
fn (mut this NtsyncResource) acquire_locked(owner u32) bool {
	match this.kind {
		.semaphore { this.count-- }
		.mutex {
			dead := this.owner_dead
			this.owner_dead = false
			this.owner = owner
			this.count++
			return dead
		}
		.event {
			if !this.manual { this.signaled = false }
		}
		else {}
	}
	return false
}

fn complete_locked(mut waiter Waiter, index u32, dead bool) {
	waiter.index = index
	waiter.owner_dead = dead
	waiter.complete = true
	// Trigger while the domain lock still pins the borrowed queue/frame. The
	// successful acquisition is committed even if the waiter is interrupted,
	// times out, or faults while copying its index back to userspace.
	event.trigger(mut waiter.event, false)
}

fn try_all_locked(mut waiter Waiter) {
	if waiter.complete { return }
	for i in 0 .. waiter.count {
		if !waiter.entries[i].object.available_locked(waiter.owner) { return }
	}
	mut dead := false
	for i in 0 .. waiter.count {
		mut object := waiter.entries[i].object
		abandoned := object.acquire_locked(waiter.owner)
		dead = dead || abandoned
	}
	complete_locked(mut waiter, 0, dead)
}

fn (mut this NtsyncResource) wake_any_locked() {
	mut entry := this.any_head
	for entry != unsafe { nil } {
		mut waiter := entry.waiter
		if !waiter.complete && this.available_locked(waiter.owner) {
			dead := this.acquire_locked(waiter.owner)
			complete_locked(mut waiter, entry.index, dead)
		}
		entry = entry.next
	}
}

fn (mut this NtsyncResource) wake_locked() {
	// NTsync gives an eligible wait-all first access to each signaled object.
	// All normal entries are distinct; an alert is on the any queue instead.
	mut entry := this.all_head
	for entry != unsafe { nil } {
		mut waiter := entry.waiter
		try_all_locked(mut waiter)
		entry = entry.next
	}
	this.wake_any_locked()
}

fn append_locked(mut entry WaitEntry) {
	mut object := entry.object
	entry.previous = if entry.all { object.all_tail } else { object.any_tail }
	if entry.previous != unsafe { nil } { entry.previous.next = unsafe { &entry } }
	if entry.all {
		if object.all_head == unsafe { nil } { object.all_head = unsafe { &entry } }
		object.all_tail = unsafe { &entry }
	} else {
		if object.any_head == unsafe { nil } { object.any_head = unsafe { &entry } }
		object.any_tail = unsafe { &entry }
	}
	entry.linked = true
}

fn unlink_locked(mut entry WaitEntry) {
	if !entry.linked { return }
	mut object := entry.object
	if entry.previous != unsafe { nil } {
		entry.previous.next = entry.next
	} else if entry.all {
		object.all_head = entry.next
	} else {
		object.any_head = entry.next
	}
	if entry.next != unsafe { nil } {
		entry.next.previous = entry.previous
	} else if entry.all {
		object.all_tail = entry.previous
	} else {
		object.any_tail = entry.previous
	}
	entry.previous = unsafe { nil }
	entry.next = unsafe { nil }
	entry.linked = false
}

fn free_waiter(waiter &Waiter, charge kbudget.Charge) {
	for i in 0 .. waiter.total {
		mut object := waiter.entries[i].object
		if object != unsafe { nil } { object.release() }
	}
	memory.free(voidptr(waiter))
	kbudget.release(charge)
}

fn interrupted() bool {
	task := proc.current_thread()
	return katomic.load(&task.must_exit) || proc.pending_signals(task) & ~task.masked_signals != 0
}

fn deadline_passed(timeout u64, realtime bool) bool {
	if timeout == ~u64(0) { return false }
	// Linux's ktime_t conversion is signed. Only UINT64_MAX means infinity;
	// the other values above INT64_MAX are already-expired negative deadlines.
	if i64(timeout) < 0 { return true }
	clock := if realtime { time.clock_type_realtime } else { time.clock_type_monotonic }
	now := time.clock_now(clock) or { return true }
	seconds := i64(timeout / 1000000000)
	nanoseconds := i64(timeout % 1000000000)
	return now.tv_sec > seconds || (now.tv_sec == seconds && now.tv_nsec >= nanoseconds)
}

fn sleep_waiter(mut waiter Waiter, timer &time.Timer, timeout u64, realtime bool) u64 {
	// A pending signal is checked before an expired deadline, as in Linux.
	// The caller still resolves a simultaneously committed acquisition first.
	if interrupted() { return proc.interrupted_errno }
	if deadline_passed(timeout, realtime) { return errno.etimedout }
	mut storage := unsafe { &WaitEvents(C.__builtin_alloca(sizeof(WaitEvents))) }
	storage.items[0] = &waiter.event
	mut count := 1
	if timer != unsafe { nil } {
		storage.items[1] = &timer.event
		count = 2
	}
	mut events := unsafe { event.stack_list(&storage.items[0], count) }
	which := event.await(mut events, true) or { return proc.interrupted_errno }
	if which == 1 {
		if interrupted() { return proc.interrupted_errno }
		return errno.etimedout
	}
	return 0
}

fn (mut this NtsyncResource) wait_objects(all bool, address u64) ?int {
	mut args := unsafe { &WaitArgs(C.__builtin_alloca(sizeof(WaitArgs))) }
	if !usercopy.copy_from_user(args, address, sizeof(WaitArgs)) { return failed(errno.efault) }
	if args.pad != 0 || args.flags & ~wait_realtime != 0 || args.owner == 0
		|| args.count > max_wait_count {
		return failed(errno.einval)
	}
	mut descriptors := unsafe { &FdList(C.__builtin_alloca(sizeof(FdList))) }
	if !usercopy.copy_from_user(&descriptors.numbers[0], args.objs, u64(args.count) * sizeof(i32)) {
		return failed(errno.efault)
	}
	charge := proc.reserve_kernel(.scratch, u64(sizeof(Waiter)) * 2)?
	allocation := memory.malloc_packed_fallible(sizeof(Waiter))
	if allocation == unsafe { nil } {
		kbudget.release(charge)
		return failed(errno.enomem)
	}
	mut waiter := unsafe { &Waiter(allocation) }
	unsafe {
		*waiter = Waiter{
			owner: args.owner
			count: int(args.count)
			total: int(args.count) + if args.alert != 0 { 1 } else { 0 }
		}
	}
	defer { free_waiter(waiter, charge) }
	for i in 0 .. waiter.total {
		number := if i == waiter.count { int(i32(args.alert)) } else { int(descriptors.numbers[i]) }
		object := retain_object(this, number)?
		mut entry := unsafe { &waiter.entries[i] }
		entry.object = object
		entry.waiter = waiter
		entry.index = u32(i)
		entry.all = all && i < waiter.count
		if all {
			// Compare object identity, not fd numbers: dup aliases and an
			// alert alias are duplicates for wait-all too.
			for previous in 0 .. i {
				if voidptr(waiter.entries[previous].object) == voidptr(object) {
					return failed(errno.einval)
				}
			}
		}
	}
	mut timer := unsafe { &time.Timer(C.__builtin_alloca(sizeof(time.Timer))) }
	timed := args.timeout != ~u64(0) && i64(args.timeout) >= 0
	realtime := args.flags & wait_realtime != 0
	if timed {
		unsafe {
			*timer = time.Timer{
				index:             -1
				when:              time.TimeSpec{
					tv_sec:  i64(args.timeout / 1000000000)
					tv_nsec: i64(args.timeout % 1000000000)
				}
				absolute_realtime: realtime
			}
		}
		if realtime { timer.arm() } else { timer.arm_monotonic_deadline() }
	}
	defer { if timed { timer.disarm() } }
	this.l.acquire()
	for i in 0 .. waiter.total {
		mut entry := unsafe { &waiter.entries[i] }
		append_locked(mut entry)
	}
	if all {
		try_all_locked(mut waiter)
		if !waiter.complete && args.alert != 0 {
			mut alert := waiter.entries[waiter.count].object
			alert.wake_any_locked()
		}
	} else {
		// Existing normal objects always take priority over the alert. This
		// also makes the first duplicate index win in a wait-any request.
		for i in 0 .. waiter.total {
			if waiter.complete { break }
			mut object := waiter.entries[i].object
			object.wake_any_locked()
		}
	}
	ready := waiter.complete
	this.l.release()
	mut wait_error := u64(0)
	if !ready {
		wait_error = sleep_waiter(mut waiter, if timed { timer } else { unsafe { nil } }, args.timeout, realtime)
	}
	// A producer owns this same lock until after its event trigger. Removing
	// every link here synchronizes with all producers before the frame or its
	// object references can be freed, including close/timeout/signal races.
	this.l.acquire()
	for i in 0 .. waiter.total {
		mut entry := unsafe { &waiter.entries[i] }
		unlink_locked(mut entry)
	}
	complete := waiter.complete
	index := waiter.index
	dead := waiter.owner_dead
	this.l.release()
	if complete {
		write_word(address + 20, index)?
		if dead { return failed(errno.eownerdead) }
		return 0
	}
	if wait_error == 0 { wait_error = proc.interrupted_errno }
	return failed(wait_error)
}
