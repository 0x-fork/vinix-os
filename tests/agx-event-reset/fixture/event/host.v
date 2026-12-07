// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
@[has_globals]
module event

import klock
import drm.syncobj

#include <sanitizer/asan_interface.h>
fn C.__asan_address_is_poisoned(voidptr) int

__global higher_half = u64(0)
__global test_driver voidptr
__global test_firmware voidptr
__global reset_calls int
__global init_waits int

fn retire_test_backing() {
	reset_event_manager()
	unsafe { C.free(test_driver); C.free(test_firmware) }
	test_driver = unsafe { nil }; test_firmware = unsafe { nil }; reset_calls++
}
fn release_init_lock() { init_waits++; gpu_event_mgr.lock.release() }
fn initialize_test_backing() {
	assert !event_manager_ready()
	test_driver = unsafe { C.calloc(128, sizeof(u32)) }
	test_firmware = unsafe { C.calloc(128, sizeof(u32)) }
	assert test_driver != unsafe { nil } && test_firmware != unsafe { nil }
	assert configure_event_manager(0x10000, u64(test_driver), 0x20000, u64(test_firmware))
}
fn run_reset_case(method int, target u32) {
	initialize_test_backing()
	for i := u32(0); i <= target; i++ { assert (reserve_stamp() or { panic('slot') }) == i }
	value := advance_stamp(target) or { panic('value') }
	mut fence := syncobj.DmaFence{}
	gpu_event_mgr.set_fence(target, &fence)
	driver := test_driver; firmware := test_firmware; before := reset_calls
	klock.before_once(&gpu_event_mgr.lock, retire_test_backing)
	match method {
		0 { assert reserve_stamp() == none, 'allocation must recheck readiness after reset wins the lock' }
		1 { assert advance_stamp(target) == none }
		2 { assert !stamp_completed(target) }
		3 { scan_all_completions() }
		4 { assert !retain_stamp(target) }
		5 { release_stamp(target) }
		6 { gpu_event_mgr.set_fence(target, &fence) }
		7 { gpu_event_mgr.set_expected(target, value) }
		8 { assert driver_stamp_address(target) == 0, 'address query must serialize with reset' }
		9 { assert firmware_stamp_address(target) == 0, 'address query must serialize with reset' }
		10 { assert !event_manager_ready(), 'readiness query must serialize with reset' }
		11 { assert !stamp_value_completed(target, value) }
		12 { gpu_event_mgr.cancel_value(target, value) }
		else { panic('method') }
	}
	assert reset_calls == before + 1 && !gpu_event_mgr.lock.is_held()
	assert !gpu_event_mgr.initialized && gpu_event_mgr.stamp_phys == 0 && gpu_event_mgr.fw_stamp_phys == 0
	assert C.__asan_address_is_poisoned(driver) != 0 && C.__asan_address_is_poisoned(firmware) != 0
	for state in gpu_event_mgr.stamps {
		assert !state.in_use && !state.armed && state.references == 0 && state.fence == unsafe { nil }, 'reset metadata must remain empty after a waiting operation returns'
	}
	assert fence.signals == 0 && reserve_stamp() == none && advance_stamp(target) == none
}

fn check_active_configuration() {
	initialize_test_backing()
	slot := reserve_stamp() or { panic('slot') }
	value := advance_stamp(slot) or { panic('value') }
	mut fence := syncobj.DmaFence{}
	gpu_event_mgr.set_fence(slot, &fence)
	driver := test_driver; firmware := test_firmware
	mut replacement_driver := [128]u32{init: 0x55555555}
	mut replacement_firmware := [128]u32{init: 0xaaaaaaaa}
	assert !configure_event_manager(0x30000, u64(&replacement_driver), 0x40000, u64(&replacement_firmware)), 'configuration must not replace an initialized manager'
	assert gpu_event_mgr.stamp_phys == u64(driver) && gpu_event_mgr.fw_stamp_phys == u64(firmware)
	assert gpu_event_mgr.stamps[slot].value == value && gpu_event_mgr.stamps[slot].fence == &fence
	for i in 0 .. 128 { assert replacement_driver[i] == 0x55555555 && replacement_firmware[i] == 0xaaaaaaaa }
	unsafe { (&u32(driver))[slot] = value }
	assert stamp_completed(slot) && fence.signals == 1
	retire_test_backing()
}

fn check_configuration_waiter() {
	assert !event_manager_ready()
	test_driver = unsafe { C.calloc(128, sizeof(u32)) }
	test_firmware = unsafe { C.calloc(128, sizeof(u32)) }
	before := init_waits
	gpu_event_mgr.lock.acquire()
	klock.wait_once(&gpu_event_mgr.lock, release_init_lock)
	assert configure_event_manager(0x10000, u64(test_driver), 0x20000, u64(test_firmware))
	assert init_waits == before + 1 && !gpu_event_mgr.lock.is_held(), 'configuration must acquire the existing event lock'
	for i in 0 .. 128 { assert unsafe { (&u32(test_driver))[i] } == u32(i) << 24 && unsafe { (&u32(test_firmware))[i] } == 0 }
	retire_test_backing()
}

pub fn check_reset_races(selected int) {
	mut cases := 0
	for method in 0 .. 15 {
		if selected >= 0 && selected != method { continue }
		for _ in 0 .. 16 {
			if method == 13 { check_active_configuration(); cases++ }
			else if method == 14 { check_configuration_waiter(); cases++ }
			else { for target in [u32(0), 127]! { run_reset_case(method, target); cases++ } }
		}
	}
	println('AGX event reset: ' + cases.str() + ' deterministic reset/free, active-configuration and existing-lock cases passed')
}
