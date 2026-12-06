// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import disklayout as layout
import os

const secure_boot = '/sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c'
const efi_loader = '\\EFI\\BOOT\\BOOTX64.EFI'

fn main() {
	if os.args.len != 4 {
		eprintln('usage: install /dev/DISK DISK_UUID BUNDLE_DIRECTORY')
		exit(2)
	}
	apply(os.args[1], os.args[2].to_upper(), os.abs_path(os.args[3])) or {
		eprintln('ThinkPad deployment: ${err}')
		exit(1)
	}
}

fn run(args []string) !string {
	result := os.exec(args)
	if result.exit_code != 0 {
		return error('${args[0]} failed (${result.exit_code}): ${result.output.trim_space()}')
	}
	return result.output
}

fn check_platform() ! {
	if os.geteuid() != 0 {
		return error('run the installer as a Linux administrator with sudo')
	}
	if run(['uname', '-sm'])!.trim_space() != 'Linux x86_64'
		|| os.read_file('/sys/firmware/efi/fw_platform_size')!.trim_space() != '64' {
		return error('boot the target into Linux x86_64 in 64-bit UEFI mode')
	}
	check_secure_boot(secure_boot)!
}

fn check_secure_boot(path string) ! {
	mut file := os.open(path)!
	defer { file.close() }
	// efivarfs rejects seeks. Read the four attribute bytes and the flag
	// directly, with room for one more byte to reject malformed records.
	mut state := []u8{len: 6}
	if file.read(mut state)! != 5 || state[4] != 0 {
		return error('the Vinix EFI loader requires Secure Boot to be off')
	}
}

fn boot_order(output string) ![]string {
	for line in output.split_into_lines() {
		if line.starts_with('BootOrder: ') {
			return line.all_after('BootOrder: ').trim_space().to_upper().split(',')
		}
	}
	return error('could not read the existing UEFI boot order')
}

fn register_boot(disk string, index int, esp_uuid string, before []string) ! {
	current := run(['efibootmgr', '-v'])!
	if boot_order(current)! != before {
		return error('the UEFI boot order changed during installation')
	}
	run(['efibootmgr', '--create', '--index', before.len.str(), '--disk', disk, '--part', index.str(),
		'--label', 'Vinix', '--loader', efi_loader])!
	firmware := run(['efibootmgr', '-v'])!
	after := boot_order(firmware)!
	if after.len != before.len + 1 || after[..before.len] != before {
		return error('could not verify that Vinix was appended to the existing UEFI boot order')
	}
	prefix := 'boot' + after.last().to_lower() + '*'
	for entry in firmware.to_lower().split_into_lines() {
		if entry.starts_with(prefix) && entry.contains(esp_uuid.to_lower())
			&& entry.contains(efi_loader.to_lower()) {
			println('Vinix UEFI entry Boot${after.last()} is ready. Select Vinix from the F12 boot menu.')
			return
		}
	}
	return error('the new UEFI entry did not resolve to the Vinix EFI partition')
}

fn stage_payload(bundle string, work string, marker string, sectors u64) ! {
	root := work + '/root'
	os.mkdir(root)!
	println('Preparing the installed filesystem before changing the GPT...')
	run(['tar', '--extract', '--gzip', '--no-same-owner', '--preserve-permissions',
		'--delay-directory-restore', '--file', bundle + '/initramfs.tar.gz', '--directory', root])!
	// The ISO installer creates these mount points before unpacking the image.
	for name in ['dev', 'proc', 'tmp', 'run'] {
		path := root + '/' + name
		if !os.exists(path) && !os.is_link(path) {
			os.mkdir(path)!
			os.chmod(path, if name == 'tmp' { 0o1777 } else { 0o755 })!
		}
		if os.lstat(path)!.get_filetype() != .directory {
			return error('the ISO mount point /${name} must be a directory')
		}
	}
	for name in ['.vinix-image-id', 'sbin/init'] {
		if os.lstat(root + '/' + name)!.get_filetype() != .regular {
			return error('the ISO has no regular ${name}')
		}
	}
	if !os.is_executable(root + '/sbin/init') {
		return error('the ISO init program is not executable')
	}
	source_id := root + '/.vinix-source-image-id'
	if os.exists(source_id) || os.is_link(source_id) {
		return error('the ISO contains the reserved installed source marker')
	}
	os.mv(root + '/.vinix-image-id', source_id)!
	os.chmod(source_id, 0o644)!
	os.write_file(root + '/.vinix-image-id', marker)!
	os.chmod(root + '/.vinix-image-id', 0o644)!

	system := work + '/system.ext2'
	run(['truncate', '-s', (sectors * layout.sector_bytes).str(), system])!
	run(['mkfs.ext2', '-q', '-F', '-b', '4096', '-I', '128', '-m', '0', '-L', 'vinix', '-O',
		'filetype,sparse_super,large_file,^resize_inode,^dir_index,^ext_attr,^has_journal,^extent,^64bit,^metadata_csum',
		'-d', root, system])!
	run(['e2fsck', '-fn', system])!
	os.rmdir_all(root)!

	template := work + '/boot-template'
	run(['sh', '-c', 'exec gzip -dc "$1" > "$2"', 'gzip', bundle + '/install-disk.gz', template])!
	if os.file_size(template) != layout.root_start * layout.sector_bytes {
		return error('the ISO install-disk template has an unexpected size')
	}
	esp := work + '/esp.fat'
	run(['dd', 'if=' + template, 'of=' + esp, 'bs=512', 'skip=${layout.esp_start}',
		'count=${esp_sectors}', 'status=none'])!
	run(['fsck.fat', '-n', esp])!
	os.rm(template)!
}

fn write_image(image string, part Partition) ! {
	println('Writing ${part.name} to ${part.node}...')
	run(['dd', 'if=' + image, 'of=' + part.node, 'bs=4M', 'conv=fsync', 'status=none'])!
	run(['cmp', '-n', (part.size * layout.sector_bytes).str(), image, part.node])!
}

fn install_partitions(disk string, disk_uuid string, bundle string) !int {
	sys := '/sys/class/block/' + os.file_name(disk)
	if disk != '/dev/' + os.file_name(disk) || os.real_path(disk) != disk
		|| os.stat(disk)!.get_filetype() != .block_device || os.exists(sys + '/partition') {
		return error('select a canonical whole-disk device such as /dev/nvme0n1')
	}
	table := partition_table(disk)!
	sectors := run(['blockdev', '--getsz', disk])!.trim_space().u64()
	if table.label != 'gpt' || table.id != disk_uuid || table.sectorsize != layout.sector_bytes
		|| sectors < layout.min_disk_bytes / layout.sector_bytes
		|| table.lastlba >= layout.table_lba(sectors, true) {
		return error('disk UUID or 512-byte GPT geometry does not match the intended device')
	}
	check_gpt(disk, sectors, false)!
	plan := plan_install(disk, table)!
	println('${disk} ${disk_uuid}\n${plan.esp.node} starts at LBA ${plan.esp.start}, ${plan.esp.size} sectors')
	println('${plan.system.node} starts at LBA ${plan.system.start}, ${plan.system.size} sectors')

	work := run(['mktemp', '-d', '/var/tmp/vinix-install-work.XXXXXXXX'])!.trim_space()
	defer { os.rmdir_all(work) or { eprintln('Could not remove ${work}: ${err}') } }
	stage_payload(bundle, work, slot_marker(disk_uuid, plan)!, plan.system.size)!

	// Keep a restorable copy outside the scratch directory, even if an install
	// is interrupted after the GPT changes.
	gpt_save := run(['mktemp', '-d', '/var/tmp/vinix-gpt-backup.XXXXXXXX'])!.trim_space()
	os.write_file(gpt_save + '/partition-table.sfdisk', run(['sfdisk', '--dump', disk])!)!
	println('Original partition table saved in ${gpt_save}/partition-table.sfdisk')
	pair := append_partitions(disk, table, plan, sectors, work)!
	expose_partition(disk, plan.esp, pair.esp.index + 1)!
	expose_partition(disk, plan.system, pair.root.index + 1)!
	write_image(work + '/system.ext2', plan.system)!
	write_image(work + '/esp.fat', plan.esp)!
	println('Verified Vinix EFI PARTUUID ${plan.esp.uuid} and system PARTUUID ${plan.system.uuid}.')
	return pair.esp.index + 1
}

fn apply(disk string, disk_uuid string, bundle string) ! {
	check_platform()!
	for command in ['sfdisk', 'lsblk', 'blockdev', 'partx', 'udevadm', 'tar', 'gzip', 'truncate',
		'mkfs.ext2', 'e2fsck', 'dd', 'cmp', 'fsck.fat', 'efibootmgr'] {
		os.find_abs_path_of_executable(command)!
	}
	order := boot_order(run(['efibootmgr'])!)!
	index := install_partitions(disk, disk_uuid, bundle)!
	table := partition_table(disk)!
	for part in table.partitions {
		if part.node == partition_path(disk, index) {
			register_boot(disk, index, part.uuid, order)!
			return
		}
	}
	return error('could not resolve the installed EFI partition')
}
