// SPDX-License-Identifier: GPL-2.0-only
// Vinix resource integration for the NTsync interface; see abi.v for provenance.
module ntsync

import errno
import event.eventstruct
import file
import fs
import katomic
import kbudget
import klock
import memory
import proc
import resource
import stat

enum Kind {
	device
	domain
	semaphore
	mutex
	event
}

// A device open owns a domain. Objects retain that domain independently of
// its original descriptor; dup, fork and SCM_RIGHTS retain ordinary open
// descriptions. The domain's lock protects every object's state and queue,
// making a multi-object acquisition one transaction without lock ordering.
struct NtsyncResource {
mut:
	stat       stat.Stat
	refcount   int
	l          klock.Lock
	event      eventstruct.Event
	status     int = 0x145 // Linux's default poll mask, without a poll callback.
	can_mmap   bool
	box        &resource.Resource = unsafe { nil }
	charge     kbudget.Charge
	kind       Kind
	domain     &NtsyncResource = unsafe { nil }
	count      u32
	maximum    u32
	owner      u32
	owner_dead bool
	manual     bool
	signaled   bool
	any_head   &WaitEntry = unsafe { nil }
	any_tail   &WaitEntry = unsafe { nil }
	all_head   &WaitEntry = unsafe { nil }
	all_tail   &WaitEntry = unsafe { nil }
}

fn allocate_resource(kind Kind) ?&NtsyncResource {
	bytes := u64(sizeof(NtsyncResource) + sizeof(resource.Resource)) * 2
	charge := proc.reserve_kernel(.file, bytes)?
	allocation := memory.malloc_packed_fallible(sizeof(NtsyncResource))
	if allocation == unsafe { nil } {
		kbudget.release(charge)
		errno.set(errno.enomem)
		return none
	}
	mut object := unsafe { &NtsyncResource(allocation) }
	unsafe { *object = NtsyncResource{ kind: kind, charge: charge } }
	box := memory.malloc_packed_fallible(sizeof(resource.Resource))
	if box == unsafe { nil } {
		memory.free(allocation)
		kbudget.release(charge)
		errno.set(errno.enomem)
		return none
	}
	// Reinterpret the pointer slot, rather than boxing the box pointer itself.
	unsafe { *(&voidptr(&object.box)) = box }
	unsafe { *object.box = resource.Resource(object) }
	object.stat.mode = stat.ifchr | 0o600
	object.stat.blksize = 4096
	return object
}

fn (mut this NtsyncResource) open(_flags int) ?&resource.Resource {
	if this.kind != .device { return this.box }
	mut domain := allocate_resource(.domain)?
	domain.stat = this.stat
	// The file constructor takes the initial reference, including its failure
	// paths. No independently reachable lookup can see this fresh domain yet.
	return domain.box
}

fn (this &NtsyncResource) no_byte_io() {}

fn (mut this NtsyncResource) mmap(_handle voidptr, _page u64, _flags int) voidptr {
	return unsafe { nil }
}

fn (mut this NtsyncResource) read(_handle voidptr, _buf voidptr, _loc u64, _count u64) ?i64 {
	errno.set(errno.einval)
	return none
}

fn (mut this NtsyncResource) write(_handle voidptr, _buf voidptr, _loc u64, _count u64) ?i64 {
	errno.set(errno.einval)
	return none
}

fn (mut this NtsyncResource) grow(_handle voidptr, _new_size u64) ? {
	errno.set(errno.einval)
	return none
}

fn (mut this NtsyncResource) link(_handle voidptr) ? {}

fn (mut this NtsyncResource) unlink(_handle voidptr) ? {}

fn (mut this NtsyncResource) unref(_handle voidptr) ? {
	this.release()
}

fn (mut this NtsyncResource) release() {
	if katomic.dec(mut &this.refcount) || this.kind == .device { return }
	// Every queued waiter owns a reference to each object. Its links are
	// removed under the domain lock before releasing those references, so no
	// producer can retain a pointer into a released wait frame or object.
	mut domain := this.domain
	charge := this.charge
	memory.free(voidptr(this.box))
	memory.free(voidptr(this))
	kbudget.release(charge)
	if domain != unsafe { nil } { domain.release() }
}

fn (mut this NtsyncResource) retain() {
	katomic.inc(mut &this.refcount)
}

fn new_object(domain &NtsyncResource, kind Kind, first u32, second u32) ?int {
	mut reservation := file.FdReservation{}
	file.reserve_fd(unsafe { nil }, unsafe { &reservation })?
	defer { file.cancel_fd_reservation(unsafe { &reservation }) }
	mut object := allocate_resource(kind)?
	object.domain = unsafe { domain }
	mut parent := unsafe { domain }
	parent.retain()
	match kind {
		.semaphore {
			object.count = first
			object.maximum = second
		}
		.mutex {
			object.owner = first
			object.count = second
		}
		.event {
			object.manual = first != 0
			object.signaled = second != 0
		}
		else {}
	}
	mut res := object.box
	// This helper takes the first object reference and releases it on every
	// construction/publication failure, also returning the domain and charge.
	return file.fdnum_create_from_reserved_resource(unsafe { &reservation }, mut res,
		resource.o_rdwr | resource.o_cloexec)
}

fn retain_object(domain &NtsyncResource, number int) ?&NtsyncResource {
	mut descriptor := file.fd_from_fdnum(unsafe { nil }, number) or {
		errno.set(errno.einval)
		return none
	}
	defer { descriptor.unref() }
	mut res := descriptor.handle.resource
	if descriptor.handle.flags & resource.o_path == 0 {
		if mut res is NtsyncResource {
			if (res.kind == .semaphore || res.kind == .mutex || res.kind == .event)
				&& voidptr(res.domain) == voidptr(domain) {
				res.retain()
				return unsafe { res }
			}
		}
	}
	errno.set(errno.einval)
	return none
}

pub fn initialise() {
	// The devtmpfs node and its one interface box live for the whole boot.
	mut device := &NtsyncResource{ kind: .device }
	device.stat.mode = stat.ifchr | 0o666
	device.stat.blksize = 4096
	device.stat.rdev = resource.create_dev_id()
	device.box = &resource.Resource(unsafe { device })
	fs.devtmpfs_add_device(device.box, 'ntsync')
}
