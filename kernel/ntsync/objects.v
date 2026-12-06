// SPDX-License-Identifier: GPL-2.0-only
// NT object semantics adapted from Linux; see abi.v for attribution.
module ntsync

import errno
import usercopy

struct OperationScratch {
mut:
	sem   SemArgs
	mutex MutexArgs
	event EventArgs
	word  u32
}

fn failed(code u64) ?int {
	errno.set(code)
	return none
}

// Output faults do not roll back object changes or successful acquisitions.
// In particular SET/RESET/PULSE have no input payload to validate beforehand.
fn write_word(address u64, value u32) ?int {
	word := unsafe { &u32(C.__builtin_alloca(sizeof(u32))) }
	unsafe { *word = value }
	if !usercopy.copy_to_user(address, word, sizeof(u32)) { return failed(errno.efault) }
	return 0
}

fn (mut this NtsyncResource) ioctl(_handle voidptr, request u64, argp voidptr) ?int {
	address := u64(argp)
	if this.kind == .domain { return this.domain_ioctl(request, address) }
	if this.kind == .device { return failed(errno.enotty) }
	match request {
		sem_release { return this.release_semaphore(address) }
		mutex_unlock { return this.unlock_mutex(address) }
		mutex_kill { return this.kill_mutex(address) }
		event_set, event_reset, event_pulse { return this.change_event(request, address) }
		sem_read, mutex_read, event_read { return this.read_state(request, address) }
		else { return failed(errno.enotty) }
	}
}

fn (mut this NtsyncResource) domain_ioctl(request u64, address u64) ?int {
	mut input := unsafe { &OperationScratch(C.__builtin_alloca(sizeof(OperationScratch))) }
	match request {
		create_sem {
			if !usercopy.copy_from_user(&input.sem, address, sizeof(SemArgs)) {
				return failed(errno.efault)
			}
			if input.sem.count > input.sem.max { return failed(errno.einval) }
			return new_object(this, .semaphore, input.sem.count, input.sem.max)
		}
		create_mutex {
			if !usercopy.copy_from_user(&input.mutex, address, sizeof(MutexArgs)) {
				return failed(errno.efault)
			}
			if (input.mutex.owner == 0) != (input.mutex.count == 0) { return failed(errno.einval) }
			return new_object(this, .mutex, input.mutex.owner, input.mutex.count)
		}
		create_event {
			if !usercopy.copy_from_user(&input.event, address, sizeof(EventArgs)) {
				return failed(errno.efault)
			}
			return new_object(this, .event, input.event.manual, input.event.signaled)
		}
		wait_any, wait_all { return this.wait_objects(request == wait_all, address) }
		else { return failed(errno.enotty) }
	}
}

fn (mut this NtsyncResource) release_semaphore(address u64) ?int {
	mut input := unsafe { &u32(C.__builtin_alloca(sizeof(u32))) }
	if !usercopy.copy_from_user(input, address, sizeof(u32)) { return failed(errno.efault) }
	if this.kind != .semaphore { return failed(errno.einval) }
	mut domain := this.domain
	domain.l.acquire()
	previous := this.count
	if *input > this.maximum - this.count {
		domain.l.release()
		return failed(errno.eoverflow)
	}
	this.count += *input
	this.wake_locked()
	domain.l.release()
	return write_word(address, previous)
}

fn (mut this NtsyncResource) unlock_mutex(address u64) ?int {
	mut input := unsafe { &MutexArgs(C.__builtin_alloca(sizeof(MutexArgs))) }
	if !usercopy.copy_from_user(input, address, sizeof(MutexArgs)) { return failed(errno.efault) }
	if input.owner == 0 || this.kind != .mutex { return failed(errno.einval) }
	mut domain := this.domain
	domain.l.acquire()
	if this.owner != input.owner {
		domain.l.release()
		return failed(errno.eperm)
	}
	previous := this.count
	this.count--
	if this.count == 0 { this.owner = 0 }
	// A same-owner waiter can acquire after UINT_MAX recursion falls even
	// when the mutex is still owned. Every successful unlock rechecks queues.
	this.wake_locked()
	domain.l.release()
	return write_word(address + 4, previous)
}

fn (mut this NtsyncResource) kill_mutex(address u64) ?int {
	mut owner := unsafe { &u32(C.__builtin_alloca(sizeof(u32))) }
	if !usercopy.copy_from_user(owner, address, sizeof(u32)) { return failed(errno.efault) }
	if *owner == 0 || this.kind != .mutex { return failed(errno.einval) }
	mut domain := this.domain
	domain.l.acquire()
	if this.owner != *owner {
		domain.l.release()
		return failed(errno.eperm)
	}
	this.owner = 0
	this.count = 0
	this.owner_dead = true
	this.wake_locked()
	domain.l.release()
	return 0
}

fn (mut this NtsyncResource) change_event(request u64, address u64) ?int {
	if this.kind != .event { return failed(errno.einval) }
	mut domain := this.domain
	domain.l.acquire()
	previous := u32(this.signaled)
	if request == event_reset {
		this.signaled = false
	} else {
		this.signaled = true
		// Selection and acquisition happen before a pulse clears its transient
		// state. The awakened thread never has to race to consume that state.
		this.wake_locked()
		if request == event_pulse { this.signaled = false }
	}
	domain.l.release()
	return write_word(address, previous)
}

fn (mut this NtsyncResource) read_state(request u64, address u64) ?int {
	mut output := unsafe { &OperationScratch(C.__builtin_alloca(sizeof(OperationScratch))) }
	mut domain := this.domain
	match request {
		sem_read {
			if this.kind != .semaphore { return failed(errno.einval) }
			domain.l.acquire()
			output.sem.count = this.count
			output.sem.max = this.maximum
			domain.l.release()
			if !usercopy.copy_to_user(address, &output.sem, sizeof(SemArgs)) {
				return failed(errno.efault)
			}
		}
		mutex_read {
			if this.kind != .mutex { return failed(errno.einval) }
			domain.l.acquire()
			output.mutex.owner = this.owner
			output.mutex.count = this.count
			dead := this.owner_dead
			domain.l.release()
			if !usercopy.copy_to_user(address, &output.mutex, sizeof(MutexArgs)) {
				return failed(errno.efault)
			}
			if dead { return failed(errno.eownerdead) }
		}
		event_read {
			if this.kind != .event { return failed(errno.einval) }
			domain.l.acquire()
			output.event.manual = u32(this.manual)
			output.event.signaled = u32(this.signaled)
			domain.l.release()
			if !usercopy.copy_to_user(address, &output.event, sizeof(EventArgs)) {
				return failed(errno.efault)
			}
		}
		else { return failed(errno.enotty) }
	}
	return 0
}
