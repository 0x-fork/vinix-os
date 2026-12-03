// SPDX-License-Identifier: GPL-2.0-or-later
@[has_globals]
module syspower

import aarch64.cpu
import aarch64.smp
import apple.speakers
import apple.wifi
import devcore
import errno
import file
import gpu.agx.driver as agx
import katomic
import lib
import memory
import pagecache
import sched
import security
import stat
import time

const warm_pending = u64(-1)
const warm_read_chunk = u64(1024 * 1024)

__global (
	warm_supported bool
	warm_qemu bool
	warm_loaded bool
	warm_image memory.WarmImage
	warm_result u64
)

pub fn configure_warmboot(qemu bool, m1 bool, native_display bool) {
	warm_qemu = qemu
	// DCP can adopt a firmware-owned DART. Until its live mappings can be
	// retired, starting that transport rules out reusing old kernel RAM.
	warm_supported = (qemu || (m1 && !native_display)) && cpu_locals.len <= memory.warm_max_cpus
}

fn begin_warm_transition() bool {
	return katomic.cas(mut &syspower_transition, transition_idle, transition_shutdown)
}

pub fn load_warm_kernel(fdnum int, unload bool) u64 {
	if !warm_supported { return errno.eopnotsupp }
	if !begin_warm_transition() { return errno.ebusy }
	defer { katomic.store(mut &syspower_transition, transition_idle) }
	if unload {
		if warm_loaded {
			warm_image.release()
			warm_loaded = false
		}
		return 0
	}
	mut fd := file.fd_from_fdnum(unsafe { nil }, fdnum) or { return errno.get() }
	defer { fd.unref() }
	if !stat.isreg(fd.handle.resource.stat.mode) { return errno.einval }
	size := fd.handle.resource.stat.size
	if size < 64 || u64(size) > memory.warm_max_file { return errno.enoexec }
	length := u64(size)
	pages := lib.div_roundup(length, page_size)
	physical := memory.pmm_alloc_nozero_fallible(pages)
	if physical == unsafe { nil } { return errno.enomem }
	defer { memory.pmm_free(physical, pages) }
	address := u64(physical) + higher_half
	mut offset := u64(0)
	for offset < length {
		count := if length - offset > warm_read_chunk { warm_read_chunk } else { length - offset }
		read, err := file.pread_pinned_descriptor(mut fd, voidptr(address + offset),
			count, i64(offset), false)
		if err != 0 { return err }
		if read == 0 || read > count { return errno.enoexec }
		offset += read
	}
	raw := unsafe { voidptr(address).vbytes(int(length)) }
	status := u64(0)
	prepared := memory.prepare_warm_image(raw, cpu_locals.len, unsafe { &status }) or { return status }
	if warm_loaded { warm_image.release() }
	warm_image = prepared
	warm_loaded = true
	return 0
}

pub fn execute_warm_kernel() u64 {
	if !warm_supported { return errno.eopnotsupp }
	if !begin_warm_transition() { return errno.ebusy }
	defer { katomic.store(mut &syspower_transition, transition_idle) }
	if !warm_loaded { return errno.enoent }
	// Keep Limine's original BSP. The caller may be pinned to any CPU.
	mut worker := sched.try_new_kernel_thread(voidptr(warm_worker), unsafe { nil }) or {
		return errno.enomem
	}
	worker.affinity_mask = 1
	katomic.store(mut &warm_result, warm_pending)
	if !sched.enqueue_thread(worker, false) {
		sched.discard_unstarted_thread(worker)
		return errno.ebusy
	}
	for katomic.load(&warm_result) == warm_pending {
		devcore.sleep_ms(10)
	}
	return katomic.load(&warm_result)
}

fn warm_worker(_ voidptr) {
	// New kernel threads start with interrupts masked.
	cpu.interrupt_toggle(true)
	katomic.store(mut &warm_result, warm_handoff())
	sched.dequeue_and_die()
}

fn warm_enter_ap(number u64) {
	warm_image.enter(number, smp.warm_ap_record(number))
}

fn warm_handoff() u64 {
	if !warm_image.map_bridge() { return errno.enomem }
	defer { memory.unmap_warm_bridge() }
	if !devcore.pause_pci_hotplug() { return errno.ebusy }
	defer { devcore.resume_pci_hotplug() }
	devcore.freeze_bindings()
	defer { devcore.thaw_bindings() }
	sched.freeze_userspace()
	defer { sched.thaw_userspace() }
	devcore.sleep_ms(freeze_settle_ms)
	if security.securelevel() > 0 { return errno.eperm }
	if !pagecache.sync_all() { return errno.eio }
	if !warm_qemu {
		if !agx.stop_for_warmboot() || !speakers.stop_for_warmboot() || !platform_prepare() {
			return errno.eio
		}
	}
	now := time.clock_now(time.clock_type_realtime) or { return errno.eio }
	warm_image.set_boot_time(now.tv_sec)

	cpu.interrupt_toggle(false)
	if !sched.park_warm_aps() {
		cpu.interrupt_toggle(true)
		return errno.etimedout
	}
	cpu.write_cntv_ctl_el0(0)
	// There are no old driver calls after this point. Keep the old memory
	// intact if a controller cannot confirm its DMA has stopped.
	stopped := if warm_qemu {
		devcore.reset_virtio_mmio(memory.get_hhdm_offset()) && devcore.disable_pci_bus_mastering()
	} else {
		wifi.stop_for_warmboot()
	}
	if !stopped {
		C.kprintf(c'WARMBOOT: device did not stop; halting with old memory intact\n')
		platform_halt()
	}
	smp.rearm_warm_aps()
	sched.commit_warm_aps(warm_enter_ap)
	started := cpu.read_cntvct_el0()
	for number in 1 .. cpu_locals.len {
		for !warm_image.ap_entered(u64(number)) {
			if cpu.read_cntvct_el0() - started >= cpu.read_cntfrq_el0() * 2 {
				C.kprintf(c'WARMBOOT: secondary bridge timed out; halting with old memory intact\n')
				platform_halt()
			}
		}
	}
	C.kprintf(c'WARMBOOT: CPUs parked and DMA stopped; entering replacement\n')
	warm_image.enter(0, unsafe { nil })
	return errno.eio
}
