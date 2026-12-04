// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os

#include <arpa/inet.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>

struct C.in_addr {
mut:
	s_addr u32
}

struct C.sockaddr_in {
mut:
	sin_family u16
	sin_port   u16
	sin_addr   C.in_addr
}

struct C.pollfd {
mut:
	fd      int
	events  i16
	revents i16
}

fn C.socket(int, int, int) int
fn C.bind(int, voidptr, u32) int
fn C.getsockname(int, voidptr, &u32) int
fn C.htonl(u32) u32
fn C.sendto(int, voidptr, uint, int, voidptr, u32) i64
fn C.recvfrom(int, voidptr, uint, int, voidptr, voidptr) i64
fn C.poll(&C.pollfd, uint, int) int

@[c: 'pread']
fn C.system_io_fixture_pread(int, voidptr, uint, i64) i64

@[c: 'pwrite']
fn C.system_io_fixture_pwrite(int, voidptr, uint, i64) i64

const system_io_disk_label = 'VINIX-SYSTEM-IO-FIXTURE'
const system_io_disk_bytes = 4096
const system_io_udp_bytes = 256

struct ObservedSystemIo {
	version                int @[required]
	elapsed_ms             u64 @[required]
	disk_read_bytes        u64 @[required]
	disk_write_bytes       u64 @[required]
	network_received_bytes u64 @[required]
	network_sent_bytes     u64 @[required]
}

fn system_io_fixture_disk() !int {
	for path in ['/dev/vda', '/dev/sd0', '/dev/sda', '/dev/hd0'] {
		fd := C.open(path.str, C.O_RDWR | C.O_CLOEXEC, 0)
		if fd < 0 { continue }
		mut first_block := [system_io_disk_bytes]u8{}
		if C.system_io_fixture_pread(fd, &first_block[0], uint(first_block.len), 0) == first_block.len
			&& unsafe { tos(&first_block[0], system_io_disk_label.len) } == system_io_disk_label {
			return fd
		}
		C.close(fd)
	}
	return error('system I/O fixture disk is missing')
}

fn system_io_disk_transfer(fd int) ! {
	mut block := [system_io_disk_bytes]u8{}
	if C.system_io_fixture_pread(fd, &block[0], uint(block.len), 1024 * 1024) != block.len {
		return error('read the system I/O fixture disk')
	}
	block[0] = 0x5a
	if C.system_io_fixture_pwrite(fd, &block[0], uint(block.len), 2 * 1024 * 1024) != block.len {
		return error('write the system I/O fixture disk')
	}
}

fn system_io_network_transfer() ! {
	receiver := C.socket(C.AF_INET, C.SOCK_DGRAM, 0)
	if receiver < 0 { return error('open system I/O receiver') }
	defer { C.close(receiver) }
	sender := C.socket(C.AF_INET, C.SOCK_DGRAM, 0)
	if sender < 0 { return error('open system I/O sender') }
	defer { C.close(sender) }
	mut address := C.sockaddr_in{ sin_family: u16(C.AF_INET), sin_addr: C.in_addr{ s_addr: C.htonl(0x7f000001) } }
	mut length := u32(sizeof(C.sockaddr_in))
	if C.bind(receiver, voidptr(&address), length) != 0
		|| C.getsockname(receiver, voidptr(&address), &length) != 0 {
		return error('bind system I/O loopback receiver')
	}
	mut packet := [system_io_udp_bytes]u8{}
	packet[0] = 0x42
	if C.sendto(sender, &packet[0], uint(packet.len), 0, voidptr(&address), length) != packet.len {
		return error('send system I/O loopback bytes')
	}
	mut pending := C.pollfd{ fd: receiver, events: i16(C.POLLIN) }
	mut received := [system_io_udp_bytes]u8{}
	if C.poll(&pending, 1, 1000) != 1 || C.recvfrom(receiver, &received[0], uint(received.len), 0,
		unsafe { nil }, unsafe { nil }) != received.len || received != packet {
		return error('receive system I/O loopback bytes')
	}
}

fn raw_system_io() ![4]u64 {
	mut file := os.open('/proc/activity_io')!
	defer { file.close() }
	mut buffer := [512]u8{}
	count := file.read_into_ptr(&buffer[0], buffer.len)!
	if count <= 0 || count >= buffer.len || buffer[count - 1] != `\n` {
		return error('incomplete system I/O fixture counters')
	}
	mut raw := map[string]u64{}
	for line in unsafe { tos(&buffer[0], count) }.split_into_lines() {
		if line == '' { continue }
		key, value := line.split_once(': ') or { return error('invalid system I/O fixture row') }
		raw[key] = value.u64()
	}
	mut counters := [4]u64{}
	for index, key in ['disk_read_bytes', 'disk_write_bytes', 'net_recv_bytes', 'net_send_bytes']! {
		counters[index] = raw[key] or { return error('missing fixture counter ${key}') }
	}
	return counters
}

fn check_system_io_sample(executable string, args []string, disk int) ! {
	before := raw_system_io()!
	mut sampler := os.new_process(executable)
	defer { close_observer(mut sampler) }
	sampler.set_redirect_stdio()
	sampler.set_args(args)
	sampler.run()
	wait_for_diagnostics_sleep(mut sampler)!
	system_io_network_transfer()!
	if disk >= 0 { system_io_disk_transfer(disk)! }
	sampler.wait()
	if sampler.code != 0 {
		return error('system I/O measurement failed: ${sampler.stderr_slurp()}')
	}
	output := sampler.stdout_slurp()
	reading := json2.decode[ObservedSystemIo](output, strict: true)!
	if reading.version != 1 || reading.elapsed_ms < 2900 || json2.encode(reading) + '\n' != output {
		return error('unexpected system I/O measurement: ${output}')
	}
	after := raw_system_io()!
	disk_minimum := if disk >= 0 { u64(system_io_disk_bytes) } else { u64(0) }
	minimum := [disk_minimum, disk_minimum, u64(system_io_udp_bytes), u64(system_io_udp_bytes)]!
	values := [reading.disk_read_bytes, reading.disk_write_bytes, reading.network_received_bytes,
		reading.network_sent_bytes]!
	for index, value in values {
		if after[index] < before[index] || value > after[index] - before[index] || value < minimum[index] {
			return error('system I/O measurement disagrees with procfs or its workload: ${output}')
		}
	}
}

fn test_system_io_report_guest() ! {
	disk := system_io_fixture_disk()!
	defer { C.close(disk) }
	check_system_io_sample(program, ['system-io-json', '3'], disk)!
	child := C.fork()
	if child == 0 {
		C.close(disk)
		if C.setgid(1000) != 0 || C.setuid(1000) != 0 || C.geteuid() != 1000
			|| C.prctl(C.PR_SET_DUMPABLE, 1, 0, 0, 0) != 0 {
			C._exit(1)
			return
		}
		check_system_io_sample(admin_program, ['diagnostics', 'system-io-json', '3'], -1) or {
			report(err.msg())
			C._exit(1)
			return
		}
		C._exit(0)
		return
	}
	mut status := 0
	if child < 0 || C.waitpid(child, &status, 0) != child || status != 0 {
		return error('ordinary system I/O check failed')
	}
	if !run(admin_program, ['help', 'diagnostics']).output.contains('diagnostics system-io-json SECONDS') {
		return error('administrative help omitted system I/O diagnostics')
	}
	for invalid in [run(program, ['system-io-json', '0']), run(admin_program,
		['diagnostics', 'system-io-json', '3', '/tmp/activity_io'])] {
		if invalid.exit_code == 0 || invalid.output.contains('{') {
			return error('system I/O command accepted invalid arguments')
		}
	}
	report('HWTEST SYSTEM IO REPORT PASS physical disk, loopback payload and ordinary access')
}
