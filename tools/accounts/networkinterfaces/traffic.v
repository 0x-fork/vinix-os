// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module networkinterfaces

import os
import strconv

const traffic_limit = 64 * 1024

pub struct TrafficInventory {
pub:
	version    int = 1
	interfaces []TrafficInterface
}

pub struct TrafficInterface {
pub:
	name     string
	receive  ReceiveCounters
	transmit TransmitCounters
}

pub struct ReceiveCounters {
pub:
	bytes      u64
	packets    u64
	errors     u64
	dropped    u64
	fifo       u64
	frame      u64
	compressed u64
	multicast  u64
}

pub struct TransmitCounters {
pub:
	bytes      u64
	packets    u64
	errors     u64
	dropped    u64
	fifo       u64
	collisions u64
	carrier    u64
	compressed u64
}

pub fn read_traffic() !TrafficInventory {
	return read_traffic_file('/proc/net/dev')
}

fn traffic_in_link_order(links []Interface, traffic TrafficInventory) ?[]TrafficInterface {
	if traffic.interfaces.len != links.len { return none }
	mut by_name := map[string]TrafficInterface{}
	for row in traffic.interfaces {
		by_name[row.name] = row
	}
	mut ordered := []TrafficInterface{cap: links.len}
	for link in links {
		row := by_name[link.name] or { return none }
		by_name.delete(link.name)
		ordered << row
	}
	return ordered
}

fn read_traffic_file(path string) !TrafficInventory {
	return parse_traffic(read_network_proc_file(path, traffic_limit,
		'network traffic snapshot exceeds the size limit')!)
}

fn read_network_proc_file(path string, limit int, size_error string) !string {
	mut file := os.open(path)!
	defer { file.close() }
	mut buffer := []u8{len: limit + 1}
	mut received := 0
	for received < buffer.len {
		mut rest := unsafe { buffer[received..] }
		count := file.read(mut rest) or {
			if err is os.Eof { break }
			return err
		}
		if count == 0 { break }
		received += count
	}
	if received > limit {
		return error(size_error)
	}
	return buffer[..received].bytestr()
}

fn valid_traffic_name(name string) bool {
	if name.len == 0 || name.len > 15 || name in ['.', '..'] { return false }
	for ch in name {
		if ch <= 32 || ch >= 127 || ch in [`:`, `/`]! { return false }
	}
	return true
}

fn parse_traffic(text string) !TrafficInventory {
	lines := text.split_into_lines()
	if !text.ends_with('\n') || lines.len < 2
		|| lines[0].split('|').map(it.trim_space()) != ['Inter-', 'Receive', 'Transmit'] {
		return error('invalid /proc/net/dev header or incomplete snapshot')
	}
	columns := lines[1].split('|')
	if columns.len != 3 || columns[0].trim_space() != 'face'
		|| columns[1].fields() != ['bytes', 'packets', 'errs', 'drop', 'fifo', 'frame', 'compressed',
			'multicast']
		|| columns[2].fields() != ['bytes', 'packets', 'errs', 'drop', 'fifo', 'colls', 'carrier',
			'compressed'] {
		return error('unexpected /proc/net/dev counter columns')
	}
	mut seen := map[string]bool{}
	mut interfaces := []TrafficInterface{}
	for line in lines[2..] {
		delimiter := line.index(':') or { return error('invalid /proc/net/dev interface row') }
		name := line[..delimiter].trim_space()
		fields := line[delimiter + 1..].fields()
		if !valid_traffic_name(name) || name in seen || fields.len != 16 {
			return error('invalid or duplicate /proc/net/dev interface row')
		}
		mut counters := [16]u64{}
		for index, field in fields {
			for ch in field {
				if ch < `0` || ch > `9` { return error('invalid /proc/net/dev counter') }
			}
			counters[index] = strconv.parse_uint(field, 10, 64) or {
				return error('invalid /proc/net/dev counter')
			}
		}
		seen[name] = true
		interfaces << TrafficInterface{
			name:     name
			receive:  ReceiveCounters{
				bytes:      counters[0]
				packets:    counters[1]
				errors:     counters[2]
				dropped:    counters[3]
				fifo:       counters[4]
				frame:      counters[5]
				compressed: counters[6]
				multicast:  counters[7]
			}
			transmit: TransmitCounters{
				bytes:      counters[8]
				packets:    counters[9]
				errors:     counters[10]
				dropped:    counters[11]
				fifo:       counters[12]
				collisions: counters[13]
				carrier:    counters[14]
				compressed: counters[15]
			}
		}
	}
	return TrafficInventory{ interfaces: interfaces }
}
