// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os

fn test_secure_boot_reads_a_non_seekable_stream() {
	directory := run(['mktemp', '-d', os.join_path(os.temp_dir(), 'vinix-efi-test.XXXXXXXX')])!.trim_space()
	defer { os.rmdir_all(directory) or { panic(err) } }
	path := os.join_path(directory, 'SecureBoot')
	run(['mkfifo', path])!
	writer := spawn os.write_bytes(path, [u8(6), 0, 0, 0, 0])
	check_secure_boot(path)!
	writer.wait()!
	os.rm(path)!
	for record in [[u8(6), 0, 0, 0, 1], [u8(6), 0, 0, 0], [u8(6), 0, 0, 0, 0, 0]] {
		os.write_bytes(path, record)!
		if _ := check_secure_boot(path) {
			assert false, 'accepted an enabled or malformed Secure Boot record'
		}
	}
}

fn test_gap_aligns_and_preserves_existing_partitions() {
	table := PartitionTable{
		firstlba:   34
		lastlba:    20_000_000
		partitions: [
			Partition{ start: 12_000_000, size: 2_000_000 },
			Partition{ start: 2048, size: 8193 },
		]
	}
	start, size := gap(table)!
	assert start == 12288
	assert start + size == 12_000_000
}

fn test_gap_rejects_a_partition_outside_the_usable_range() {
	table := PartitionTable{
		firstlba:   34
		lastlba:    30_000_000
		partitions: [Partition{ start: 29_999_999, size: 500 }]
	}
	if _, _ := gap(table) {
		assert false, 'accepted an out-of-bounds partition'
	}
}

fn test_prepared_slot_uuid_encoding() {
	value := '12345678-9abc-def0-1357-2468ace02468'
	marker := slot_marker(value, InstallPlan{
		esp:    Partition{ uuid: value }
		system: Partition{ uuid: value }
	})!
	assert marker == 'vinix-iso-partition-v1-' + 'def09abc123456786824e0ac68245713'.repeat(3)
}

// The integration test takes a prepared bundle and creates its own disk.
// Keep the sparse disk in a caller-owned test directory for a QEMU boot check.
fn test_install_from_linux_preserves_neighbor() {
	bundle := os.getenv('VINIX_THINKPAD_TEST_BUNDLE')
	if bundle == '' {
		return
	}
	assert os.geteuid() == 0
	work := os.getenv('VINIX_THINKPAD_TEST_STATE')
	assert os.is_dir(work)
	verify_install(bundle, work)!
}

fn verify_install(bundle string, work string) ! {
	image := os.join_path(work, 'disk.raw')
	assert !os.exists(image)
	run(['truncate', '-s', '4384M', image])!
	run(['sgdisk', '--clear', '--new=1:2048:17407', '--typecode=1:8300', '--change-name=1:Existing OS',
		image])!
	sentinel := 'Keep this existing partition data.\n'
	mut file := os.open_file(image, 'r+')!
	file.seek(2048 * 512 + 4096, .start)!
	file.write_string(sentinel)!
	file.close()
	disk := run(['losetup', '--find', '--show', '--partscan', image])!.trim_space()
	defer { run(['losetup', '--detach', disk]) or { panic(err) } }
	original := partition_table(disk)!
	assert original.partitions.len == 1
	index := install_partitions(disk, original.id, bundle)!
	assert index == 2
	installed := partition_table(disk)!
	assert installed.partitions[0] == original.partitions[0]
	for name in ['dev', 'proc', 'tmp', 'run'] {
		status := run(['debugfs', '-R', 'stat /${name}', installed.partitions[2].node])!
		assert status.contains('Type: directory')
	}
	file = os.open(image)!
	assert file.read_bytes_at(sentinel.len, 2048 * 512 + 4096).bytestr() == sentinel
	file.close()
	if _ := install_partitions(disk, original.id, bundle) {
		assert false, 'accepted a second install over the existing Vinix system'
	}
}
