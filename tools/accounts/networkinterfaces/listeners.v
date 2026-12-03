// SPDX-License-Identifier: GPL-2.0-or-later
module networkinterfaces

import encoding.binary
import encoding.hex

const tcp_table_limit = 64 * 1024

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

pub fn read_tcp_listener_counts() !TcpListenerCounts {
	return TcpListenerCounts{
		ipv4: count_tcp_listeners('/proc/net/tcp', false)!
		ipv6: count_tcp_listeners('/proc/net/tcp6', true)!
	}
}

fn count_tcp_listeners(path string, ipv6 bool) !TcpBindingCounts {
	text := read_network_proc_file(path, tcp_table_limit, 'TCP socket table exceeds the size limit') or {
		return error('${path}: ${err.msg()}')
	}
	return parse_tcp_listeners(text, ipv6) or { return error('${path}: ${err.msg()}') }
}

fn parse_tcp_endpoint(field string, ipv6 bool) !([]u8, u16) {
	address, port := field.split_once(':') or { return error('invalid TCP socket endpoint') }
	address_size := if ipv6 { 16 } else { 4 }
	bytes := decode_tcp_hex(address, address_size) or { return error('invalid TCP socket address') }
	port_bytes := decode_tcp_hex(port, 2) or { return error('invalid TCP socket port') }
	return bytes, binary.big_endian_u16(port_bytes)
}

fn decode_tcp_hex(field string, size int) ![]u8 {
	if field.len != size * 2 { return error('invalid TCP field width') }
	bytes := hex.decode(field)!
	if bytes.len != size { return error('unexpected TCP field prefix') }
	return bytes
}

fn tcp_binding(address []u8) TcpBinding {
	// Procfs prints each 32-bit address word in host order. Both supported
	// Vinix architectures are little-endian, so an IPv4 word ends at byte 3.
	if address.all(it == 0) { return .wildcard }
	if address.len == 4 {
		return if address[3] == 127 { .loopback } else { .specific }
	}
	if address[..8].all(it == 0) {
		third := binary.big_endian_u32(address[8..12])
		last := binary.big_endian_u32(address[12..])
		if (third == 0 && last == 0x01000000) || (third == 0xffff0000 && address[15] == 127) {
			return .loopback
		}
	}
	return .specific
}

fn parse_tcp_listeners(text string, ipv6 bool) !TcpBindingCounts {
	lines := text.split_into_lines()
	if lines.len == 0 || !text.ends_with('\n') { return error('incomplete TCP socket table') }
	header := lines[0].fields()
	if header.len < 4 || header[0] != 'sl' || header[1] != 'local_address'
		|| header[2] !in ['rem_address', 'remote_address']! || header[3] != 'st' {
		return error('invalid TCP socket table header')
	}
	mut counts := TcpBindingCounts{}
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
		match tcp_binding(address) {
			.wildcard { counts.wildcard++ }
			.loopback { counts.loopback++ }
			.specific { counts.specific++ }
		}
	}
	return counts
}
