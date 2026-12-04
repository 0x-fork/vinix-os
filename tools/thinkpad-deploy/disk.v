// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import disklayout as layout
import encoding.binary
import encoding.hex
import json2
import os

const esp_type = 'C12A7328-F81F-11D2-BA4B-00A0C93EC93B'
const linux_type = '0FC63DAF-8483-4772-8E79-3D69D8477DE4'
const esp_sectors = layout.esp_bytes / layout.sector_bytes
const alignment = u64(2048)

struct DiskInfo {
	partitiontable PartitionTable
}

struct PartitionTable {
	label      string
	id         string
	firstlba   u64
	lastlba    u64
	sectorsize u64
	partitions []Partition
}

struct Partition {
	node  string
	start u64
	size  u64
	type  string
	uuid  string
	name  string
	attrs string
}

struct InstallPlan {
	esp    Partition
	system Partition
}

fn partition_table(disk string) !PartitionTable {
	info := json2.decode[DiskInfo](run(['sfdisk', '--json', disk])!)!
	return info.partitiontable
}

fn check_gpt(disk string, sectors u64, pair_required bool) !layout.PreparedPair {
	mut file := os.open(disk)!
	defer { file.close() }
	// Read the same raw layout the kernel uses, including both GPT copies.
	front := file.read_bytes_at(int(34 * layout.sector_bytes), 0)
	back := file.read_bytes_at(int(33 * layout.sector_bytes),
		layout.table_lba(sectors, true) * layout.sector_bytes)
	if front.len != 34 * 512 || back.len != 33 * 512 {
		return error('short read of the GPT on ${disk}')
	}
	unsafe {
		mut mbr := [512]u8{}
		C.memcpy(&mbr[0], &front[0], 512)
		primary := &layout.Header(&front[512])
		table := &layout.Table(&front[1024])
		backup := &layout.Header(&back[32 * 512])
		mirror := &layout.Table(&back[0])
		if !layout.plain_protective_mbr(&mbr, sectors)
			|| !layout.valid_shared_table(*primary, table, *backup, mirror, sectors) {
			return error('expected matching 128-entry GPT copies and a protective MBR on ${disk}')
		}
		if pair_required {
			return layout.prepared_pair(*primary, table, *backup, mirror, sectors) or {
				error('the resulting GPT does not identify a Vinix partition pair')
			}
		}
	}
	return layout.PreparedPair{}
}

fn gap(table PartitionTable) !(u64, u64) {
	mut sorted := table.partitions.clone()
	sorted.sort(a.start < b.start)
	mut cursor := table.firstlba
	mut best_start := u64(0)
	mut best_size := u64(0)
	for index in 0 .. sorted.len + 1 {
		limit := if index < sorted.len { sorted[index].start } else { table.lastlba + 1 }
		if limit < cursor || limit > table.lastlba + 1 {
			return error('partition extents overlap or exceed the GPT usable range')
		}
		aligned := (cursor + alignment - 1) / alignment * alignment
		if limit > aligned && limit - aligned > best_size {
			best_start = aligned
			best_size = limit - aligned
		}
		if index < sorted.len {
			size := sorted[index].size
			if size == 0 || size > table.lastlba + 1 - limit {
				return error('invalid partition size in GPT')
			}
			cursor = limit + size
		}
	}
	if best_size < esp_sectors + layout.min_disk_bytes / layout.sector_bytes {
		return error('Vinix needs a contiguous 64 MiB EFI partition and at least 4 GiB for the system')
	}
	return best_start, best_size
}

fn partition_path(disk string, number int) string {
	separator := if disk[disk.len - 1].is_digit() { 'p' } else { '' }
	return '${disk}${separator}${number}'
}

fn plan_install(disk string, table PartitionTable) !InstallPlan {
	for part in table.partitions {
		if part.name in ['Vinix Boot', 'Vinix System', 'Vinix Btrfs'] {
			return error('a primary Vinix installation already occupies a partition on ${disk}')
		}
	}
	start, count := gap(table)!
	mut available := []string{}
	existing := table.partitions.map(it.node)
	for number in 1 .. 129 {
		path := partition_path(disk, number)
		if path !in existing {
			available << path
		}
		if available.len == 2 {
			break
		}
	}
	if available.len != 2 {
		return error('the GPT has fewer than two free partition entries')
	}
	return InstallPlan{
		esp:    Partition{
			node:  available[0]
			start: start
			size:  esp_sectors
			type:  esp_type
			uuid:  new_uuid()!
			name:  'Vinix Boot'
		}
		system: Partition{
			node:  available[1]
			start: start + esp_sectors
			size:  count - esp_sectors
			type:  linux_type
			uuid:  new_uuid()!
			name:  'Vinix System'
		}
	}
}

fn new_uuid() !string {
	return os.read_file('/proc/sys/kernel/random/uuid')!.trim_space().to_upper()
}

fn gpt_guid(value string) !layout.Guid {
	bytes := hex.decode(value.replace('-', ''))!
	if bytes.len != 16 {
		return error('invalid GPT UUID')
	}
	// GPT stores the first three UUID fields in little-endian byte order.
	variant := [bytes[3], bytes[2], bytes[1], bytes[0], bytes[5], bytes[4], bytes[7], bytes[6]]!
	return layout.Guid{
		low:  binary.little_endian_u64(variant[..])
		high: binary.little_endian_u64(bytes[8..])
	}
}

fn slot_marker(disk string, plan InstallPlan) !string {
	mut marker := 'vinix-iso-partition-v1-'
	for value in [disk, plan.esp.uuid, plan.system.uuid] {
		id := gpt_guid(value)!
		marker += id.low.hex_full() + id.high.hex_full()
	}
	return marker
}

fn append_partitions(disk string, table PartitionTable, plan InstallPlan, sectors u64, work string) !layout.PreparedPair {
	if partition_table(disk)! != table {
		return error('the GPT changed during staging')
	}
	check_gpt(disk, sectors, false)!
	spec := os.join_path(work, 'append.sfdisk')
	mut lines := []string{}
	for p in [plan.esp, plan.system] {
		lines << '${p.node} : start=${p.start}, size=${p.size}, type=${p.type}, uuid=${p.uuid}, name="${p.name}"'
	}
	os.write_file(spec, lines.join('\n') + '\n')!
	run(['sh', '-c',
		'exec sfdisk --append --no-reread --no-tell-kernel --lock=yes --wipe=never --wipe-partitions=never "$1" < "$2"',
		'sfdisk', disk, spec])!
	after := partition_table(disk)!
	expected := [plan.esp, plan.system]
	if after.id != table.id || after.firstlba != table.firstlba || after.lastlba != table.lastlba
		|| after.partitions.len != table.partitions.len + expected.len
		|| table.partitions.any(it !in after.partitions) || expected.any(it !in after.partitions) {
		return error('GPT after partitioning differs from the planned layout')
	}
	return check_gpt(disk, sectors, true)
}

fn expose_partition(disk string, part Partition, index int) ! {
	sys := '/sys/class/block/${os.file_name(part.node)}'
	mut add_error := ''
	if !os.exists(sys + '/partition') {
		run(['partx', '--add', '--nr', index.str(), disk]) or { add_error = err.msg() }
	}
	// A kernel or udev rescan can register the partition before partx does.
	// In that case use the existing device only after checking its identity.
	run(['udevadm', 'settle'])!
	if !os.exists(sys + '/partition') && add_error != '' {
		return error(add_error)
	}
	if os.stat(part.node)!.get_filetype() != .block_device
		|| os.read_file(sys + '/start')!.trim_space().u64() != part.start
		|| os.read_file(sys + '/size')!.trim_space().u64() != part.size
		|| run(['lsblk', '--nodeps', '--noheadings', '--output', 'PARTUUID', part.node])!.trim_space().to_upper() != part.uuid
		|| run(['lsblk', '--noheadings', '--output', 'MOUNTPOINTS', part.node])!.trim_space() != '' {
		return error('the new partition ${part.node} is mounted or has unexpected geometry')
	}
}
