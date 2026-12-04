// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import desktop.activityhistory
import desktop.activityproc
import os
import time

#include <arpa/inet.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/reboot.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

struct C.in_addr {
mut:
	s_addr u32
}

struct C.sockaddr_in {
mut:
	sin_family u16
	sin_addr   C.in_addr
}

struct C.pollfd {
mut:
	fd     int
	events i16
}

fn C.reboot(int) int
fn C.setgid(u32) int
fn C.setuid(u32) int
fn C.waitpid(int, &int, int) int
fn C.socket(int, int, int) int
fn C.bind(int, voidptr, u32) int
fn C.getsockname(int, voidptr, &u32) int
fn C.htonl(u32) u32
fn C.sendto(int, voidptr, usize, int, voidptr, u32) isize
fn C.recvfrom(int, voidptr, usize, int, voidptr, voidptr) isize
fn C.poll(&C.pollfd, usize, int) int

const serial_device = $if arm64 { c'/dev/console' } $else { c'/dev/com1' }
const payload_bytes = 384

fn report(line string) {
	fd := C.open(serial_device, C.O_WRONLY | C.O_CLOEXEC, 0)
	text := line + '\n'
	C.write(if fd >= 0 { fd } else { 1 }, text.str, u32(text.len))
	if fd >= 0 { C.close(fd) }
}

fn self_identity() !u64 {
	status := activityproc.process_status(os.read_file('/proc/self/status')!)
	return status.accounting_id or { return error('missing process accounting ID') }
}

fn self_network_totals() ![2]u64 {
	text := os.read_file('/proc/self/io')!
	received := activityhistory.field(text, 'net_recv_bytes') or { return error('missing net_recv_bytes') }
	sent := activityhistory.field(text, 'net_send_bytes') or { return error('missing net_send_bytes') }
	return [received, sent]!
}

fn transfer_payload() ! {
	receiver := C.socket(C.AF_INET, C.SOCK_DGRAM, 0)
	if receiver < 0 { return error('could not open the loopback receiver') }
	defer { C.close(receiver) }
	sender := C.socket(C.AF_INET, C.SOCK_DGRAM, 0)
	if sender < 0 { return error('could not open the loopback sender') }
	defer { C.close(sender) }
	mut address := C.sockaddr_in{
		sin_family: u16(C.AF_INET)
		sin_addr:   C.in_addr{s_addr: C.htonl(0x7f000001)}
	}
	mut length := u32(sizeof(C.sockaddr_in))
	if C.bind(receiver, &address, length) != 0 || C.getsockname(receiver, &address, &length) != 0 {
		return error('could not bind the loopback receiver')
	}
	mut packet := [payload_bytes]u8{}
	packet[0] = 0x42
	if C.sendto(sender, &packet[0], packet.len, 0, &address, length) != packet.len {
		return error('could not send the loopback payload')
	}
	mut ready := C.pollfd{fd: receiver, events: i16(C.POLLIN)}
	mut received := [payload_bytes]u8{}
	if C.poll(&ready, 1, 1000) != 1 || C.recvfrom(receiver, &received[0], received.len, 0,
		unsafe { nil }, unsafe { nil }) != received.len || received != packet {
		return error('could not receive the exact loopback payload')
	}
}

fn run_worker() ! {
	if C.setgid(1000) != 0 || C.setuid(1000) != 0 || C.geteuid() != 1000 {
		return error('could not drop worker credentials')
	}
	identity := self_identity()!
	if identity == 0 { return error('missing nonzero accounting ID') }
	before := self_network_totals()!
	transfer_payload()!
	after := self_network_totals()!
	if after != [before[0] + payload_bytes, before[1] + payload_bytes]! || self_identity()! != identity {
		return error('unexpected worker counters ${before} -> ${after}')
	}
	time.sleep(30 * time.millisecond)
	if self_network_totals()! != after { return error('idle process gained network bytes') }
	foreign := os.read_file('/proc/1/io') or { '' }
	if foreign.contains('net_recv_bytes:') || foreign.contains('net_send_bytes:') {
		return error('ordinary reader saw another process’s network counters')
	}
}

fn run() ! {
	before := self_network_totals()!
	pid := C.fork()
	if pid < 0 { return error('could not fork ordinary worker') }
	if pid == 0 {
		run_worker() or {
			report('HWTEST FAIL process-network-io worker ${err}')
			exit(1)
		}
		exit(0)
	}
	mut status := 0
	if C.waitpid(pid, &status, 0) != pid || status != 0 { return error('ordinary worker failed') }
	if self_network_totals()! != before { return error('worker network bytes leaked into the parent counters') }
	report('HWTEST INFO ordinary worker received and sent 384 loopback payload bytes')
	report('HWTEST INFO idle counters stayed unchanged and foreign process remained private')
}

fn main() {
	report('HWTEST START process-network-io')
	run() or {
		report('HWTEST FAIL process-network-io ${err}')
		C.reboot(C.RB_POWER_OFF)
		exit(1)
	}
	report('HWTEST PASS process-network-io')
	C.reboot(C.RB_POWER_OFF)
}
