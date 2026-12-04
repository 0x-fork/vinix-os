// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module networkinterfaces

import encoding.binary
import encoding.hex

const tcp_table_limit = 64 * 1024

pub struct TcpListenerInventory {
pub:
	version   int = 1
	listeners []TcpListener
}

pub struct TcpListener {
pub:
	family  string
	address string
	port    u16
	binding string
}

pub struct TcpListenerCounts {
pub:
	version int = 1
	ipv4    TcpBindingCounts
	ipv6    TcpBindingCounts
}

pub struct TcpBindingCounts {
pub mut:
	wildcard int
	loopback int
	specific int
}

enum TcpBinding {
	wildcard
	loopback
	specific
}

struct TcpListenerEndpoint {
	address []u8
	port    u16
}

pub fn read_tcp_listener_inventory() !TcpListenerInventory {
	ipv4, ipv6 := read_tcp_listener_tables()!
	mut listeners := tcp_listener_rows(ipv4, true)!
	listeners << tcp_listener_rows(ipv6, false)!
	return TcpListenerInventory{listeners: listeners}
}

pub fn read_tcp_listener_counts() !TcpListenerCounts {
	ipv4, ipv6 := read_tcp_listener_tables()!
	return TcpListenerCounts{
		ipv4: tcp_listener_counts(ipv4)
		ipv6: tcp_listener_counts(ipv6)
	}
}

fn read_tcp_listener_tables() !([]TcpListenerEndpoint, []TcpListenerEndpoint) {
	return read_tcp_listener_table('/proc/net/tcp', false)!, read_tcp_listener_table('/proc/net/tcp6', true)!
}

fn read_tcp_listener_table(path string, ipv6 bool) ![]TcpListenerEndpoint {
	text := read_network_proc_file(path, tcp_table_limit, 'TCP socket table exceeds the size limit') or {
		return error('${path}: ${err.msg()}')
	}
	return parse_tcp_listeners(text, ipv6) or { return error('${path}: ${err.msg()}') }
}

fn parse_tcp_endpoint(field string, ipv6 bool) !([]u8, u16) {
	address, port := field.split_once(':') or { return error('invalid TCP socket endpoint') }
	address_size := if ipv6 { 16 } else { 4 }
	mut bytes := decode_tcp_hex(address, address_size) or { return error('invalid TCP socket address') }
	port_bytes := decode_tcp_hex(port, 2) or { return error('invalid TCP socket port') }
	// Procfs prints address words in host order. The supported Vinix targets
	// are little-endian, so restore network byte order for each 32-bit word.
	for offset := 0; offset < bytes.len; offset += 4 {
		word := binary.big_endian_u32_at(bytes, offset)
		binary.little_endian_put_u32_at(mut bytes, word, offset)
	}
	return bytes, binary.big_endian_u16(port_bytes)
}

fn decode_tcp_hex(field string, size int) ![]u8 {
	if field.len != size * 2 { return error('invalid TCP field width') }
	bytes := hex.decode(field)!
	if bytes.len != size { return error('unexpected TCP field prefix') }
	return bytes
}

fn tcp_binding(address []u8) TcpBinding {
	if address.all(it == 0) { return .wildcard }
	if address.len == 4 {
		return if address[0] == 127 { .loopback } else { .specific }
	}
	if address[..8].all(it == 0) {
		third := binary.big_endian_u32(address[8..12])
		last := binary.big_endian_u32(address[12..])
		if (third == 0 && last == 1) || (third == 0xffff && address[12] == 127) {
			return .loopback
		}
	}
	return .specific
}

fn parse_tcp_listeners(text string, ipv6 bool) ![]TcpListenerEndpoint {
	lines := text.split_into_lines()
	if lines.len == 0 || !text.ends_with('\n') { return error('incomplete TCP socket table') }
	header := lines[0].fields()
	if header.len < 4 || header[0] != 'sl' || header[1] != 'local_address'
		|| header[2] !in ['rem_address', 'remote_address']! || header[3] != 'st' {
		return error('invalid TCP socket table header')
	}
	mut listeners := []TcpListenerEndpoint{}
	for line in lines[1..] {
		fields := line.fields()
		if fields.len < 10 || fields[0].len < 2 || !fields[0].ends_with(':') {
			return error('invalid TCP socket row')
		}
		address, port := parse_tcp_endpoint(fields[1], ipv6)!
		parse_tcp_endpoint(fields[2], ipv6)!
		state := decode_tcp_hex(fields[3], 1) or { return error('invalid TCP socket state') }
		if state[0] != 0x0a { continue }
		if port == 0 { return error('TCP listener has no local port') }
		listeners << TcpListenerEndpoint{address: address, port: port}
	}
	return listeners
}

fn tcp_listener_counts(endpoints []TcpListenerEndpoint) TcpBindingCounts {
	mut counts := TcpBindingCounts{}
	for endpoint in endpoints {
		match tcp_binding(endpoint.address) {
			.wildcard { counts.wildcard++ }
			.loopback { counts.loopback++ }
			.specific { counts.specific++ }
		}
	}
	return counts
}

fn tcp_listener_rows(endpoints []TcpListenerEndpoint, ipv4 bool) ![]TcpListener {
	family := if ipv4 { 'ipv4' } else { 'ipv6' }
	mut rows := []TcpListener{cap: endpoints.len}
	for endpoint in endpoints {
		rows << TcpListener{
			family:  family
			address: numeric_address(endpoint.address, ipv4)!
			port:    endpoint.port
			binding: tcp_binding(endpoint.address).str()
		}
	}
	rows.sort_with_compare(fn (a &TcpListener, b &TcpListener) int {
		if a.port != b.port { return int(a.port) - int(b.port) }
		return compare_strings(a.address, b.address)
	})
	return rows
}
