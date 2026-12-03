// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.diagnosticlog
import json2
import os
import tools.packages.pkgcore
import trialboot

struct InstalledCheck {
	format  int = 1
	review  Review
	receipt trialboot.InstalledReceipt
}

struct InstalledReadyCheck {
	format  int = 1
	review  Review
	receipt trialboot.InstalledReadyReceipt
}

struct InstalledHealthCheck {
	format  int = 1
	review  Review
	receipt trialboot.InstalledReadyReceipt
	health  diagnosticlog.DesktopHealthReceipt
}

struct InstalledTarget {
	challenge string
	esp       string
	disk      string
	root      string
}

fn verify_installed_receipt(receipt trialboot.InstalledReceipt, target InstalledTarget,
	architecture string, tag string, inventory string) ! {
	measurement := receipt.measurement
	if measurement.format != 1 || measurement.challenge != target.challenge {
		return error('installed boot receipt format or challenge differs')
	}
	if measurement.root != 'ext2' || measurement.architecture != architecture || measurement.release != tag {
		return error('installed boot receipt does not report the approved release and architecture')
	}
	slot := receipt.slot
	if !trialboot.valid_guid(slot.disk_guid) || !trialboot.valid_guid(slot.root_guid)
		|| slot.esp_guid != target.esp || slot.disk_guid == target.esp || slot.root_guid == target.esp
		|| slot.disk_guid == slot.root_guid {
		return error('installed boot receipt does not identify the expected EFI partition and prepared root')
	}
	if target.disk != '' && slot.disk_guid != target.disk {
		return error('installed boot receipt differs from the expected GPT disk UUID')
	}
	if target.root != '' && slot.root_guid != target.root {
		return error('installed boot receipt differs from the expected GPT root partition UUID')
	}
	verify_boot_members(measurement, inventory, 'installed boot')!
}

fn check_installed_measurement(request Request, fingerprint string, target InstalledTarget,
	receipt trialboot.InstalledReceipt) !InstalledCheck {
	media := open_installed_media(request, fingerprint)!
	defer { media.close() }
	return verify_installed_measurement(request, media, target, receipt)
}

fn parse_installed_target(challenge string, expected_esp string, options []string) !InstalledTarget {
	if !pkgcore.digest_valid(challenge) { return error('invalid expected installed boot challenge') }
	esp := expected_esp.to_lower()
	if !trialboot.valid_guid(esp) { return error('expected the EFI partition GPT UUID') }
	if options.len == 0 { return InstalledTarget{challenge: challenge, esp: esp} }
	if options.len != 3 || options[0] != '--slot-uuids' {
		return error('expected --slot-uuids DISK_UUID ROOT_PARTUUID after the command arguments')
	}
	disk := options[1].to_lower()
	root := options[2].to_lower()
	if !trialboot.valid_guid(disk) || !trialboot.valid_guid(root) || disk == root || disk == esp || root == esp {
		return error('expected distinct GPT disk, EFI partition and root partition UUIDs')
	}
	return InstalledTarget{challenge: challenge, esp: esp, disk: disk, root: root}
}

fn open_installed_media(request Request, fingerprint string) !ReviewedMedia {
	target_suffix(request.architecture)!
	if request.directory == '' || request.directory.contains('\x00') {
		return error('installed verification requires a private staged cache')
	}
	directory := C.open(request.directory.str, directory_flags)
	if directory < 0 { return error('cannot open installed image cache: ${os.last_error()}') }
	return review_staged_cache(directory, request.directory, request, fingerprint)
}

fn verify_installed_measurement(request Request, media ReviewedMedia, target InstalledTarget,
	receipt trialboot.InstalledReceipt) !InstalledCheck {
	verify_installed_receipt(receipt, target, request.architecture, request.expected_tag,
		media.inventory)!
	check_installed_media_stamp(media, request.directory)!
	return InstalledCheck{review: media.review, receipt: receipt}
}

fn check_installed_media_stamp(media ReviewedMedia, cache string) ! {
	stamp := media_iso_stamp(media.directory, media.image) or {
		return error('staged ISO changed during installed boot verification')
	}
	if stamp != media.stamp || !cache_name_matches(media.directory, C.AT_FDCWD, cache) {
		return error('staged cache changed during installed boot verification')
	}
}

fn check_installed(request Request, fingerprint string, target InstalledTarget,
	path string) !InstalledCheck {
	receipt := json2.decode[trialboot.InstalledReceipt](read_receipt_bytes(path)!) or {
		return error('invalid installed boot receipt')
	}
	return check_installed_measurement(request, fingerprint, target, receipt)
}

fn verify_ready_boot(receipt trialboot.InstalledReadyReceipt, previous_boot string) ! {
	if !diagnosticlog.valid_boot_id(previous_boot) {
		return error('expected the previous kernel boot UUID')
	}
	if receipt.format != 1 || receipt.condition != trialboot.desktop_ready_condition
		|| !diagnosticlog.valid_boot_id(receipt.boot_id) {
		return error('invalid installed readiness evidence')
	}
	if receipt.boot_id == previous_boot {
		return error('installed readiness receipt reports the previous boot UUID')
	}
}

fn read_installed_ready(path string, previous_boot string) !trialboot.InstalledReadyReceipt {
	receipt := json2.decode[trialboot.InstalledReadyReceipt](read_receipt_bytes(path)!) or {
		return error('invalid installed readiness receipt')
	}
	verify_ready_boot(receipt, previous_boot)!
	return receipt
}

fn check_installed_ready(request Request, fingerprint string, target InstalledTarget,
	previous_boot string, path string) !InstalledReadyCheck {
	receipt := read_installed_ready(path, previous_boot)!
	checked := check_installed_measurement(request, fingerprint, target,
		receipt.installed)!
	return InstalledReadyCheck{review: checked.review, receipt: receipt}
}

fn verify_installed_health(receipt diagnosticlog.DesktopHealthReceipt, ready trialboot.InstalledReadyReceipt,
	challenge string) ! {
	if !diagnosticlog.valid_health_challenge(challenge) || challenge == ready.installed.measurement.challenge {
		return error('expected a fresh desktop health challenge distinct from the boot challenge')
	}
	if receipt.format != 1 || receipt.challenge != challenge {
		return error('desktop health receipt format or challenge differs')
	}
	if receipt.boot_id != ready.boot_id {
		return error('desktop health and installed readiness receipts report different boot UUIDs')
	}
	match receipt.state {
		'responsive' {}
		'starting', 'stalled', 'unavailable' { return error('desktop health reported ${receipt.state}') }
		else { return error('unknown desktop health receipt state') }
	}
}

fn check_installed_health(request Request, fingerprint string, target InstalledTarget,
	previous_boot string, ready_path string, health_challenge string, health_path string) !InstalledHealthCheck {
	ready := read_installed_ready(ready_path, previous_boot)!
	health := json2.decode[diagnosticlog.DesktopHealthReceipt](read_receipt_bytes(health_path)!) or {
		return error('invalid desktop health receipt')
	}
	verify_installed_health(health, ready, health_challenge)!
	checked := check_installed_measurement(request, fingerprint, target, ready.installed)!
	return InstalledHealthCheck{review: checked.review, receipt: ready, health: health}
}
