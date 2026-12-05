// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import crypto.sha256
import json2
import os
import tools.packages.pkgcore
import tools.releasesignature
import tools.releaseversion

const repository = 'vinixorg/vinix'
const previous_repository = 'vlang/vinix'
const usage = 'Usage\n  vinix-system-update review DIRECTORY ALLOWED_SIGNERS ARCH INSTALLED_TAG EXPECTED_TAG EXPECTED_COMMIT\n  vinix-system-update check FINGERPRINT DIRECTORY ALLOWED_SIGNERS ARCH INSTALLED_TAG EXPECTED_TAG EXPECTED_COMMIT\n  vinix-system-update stage FINGERPRINT DIRECTORY ALLOWED_SIGNERS ARCH INSTALLED_TAG EXPECTED_TAG EXPECTED_COMMIT NEW_CACHE_DIR\n  vinix-system-update select-media FINGERPRINT MEDIA_DIR ALLOWED_SIGNERS ARCH REVIEW_BASE_TAG EXPECTED_TAG EXPECTED_COMMIT\n  vinix-system-update boot-challenge\n  vinix-system-update check-boot FINGERPRINT MEDIA_DIR ALLOWED_SIGNERS ARCH REVIEW_BASE_TAG EXPECTED_TAG EXPECTED_COMMIT CHALLENGE RECEIPT\n  vinix-system-update check-installed FINGERPRINT CACHE_DIR ALLOWED_SIGNERS ARCH REVIEW_BASE_TAG EXPECTED_TAG EXPECTED_COMMIT CHALLENGE ESP_PARTUUID RECEIPT [--slot-uuids DISK_UUID ROOT_PARTUUID]\n  vinix-system-update check-installed-ssh FINGERPRINT CACHE_DIR ALLOWED_SIGNERS ARCH REVIEW_BASE_TAG EXPECTED_TAG EXPECTED_COMMIT CHALLENGE ESP_PARTUUID FLEET_INVENTORY HOST [--slot-uuids DISK_UUID ROOT_PARTUUID]\n  vinix-system-update check-installed-ready FINGERPRINT CACHE_DIR ALLOWED_SIGNERS ARCH REVIEW_BASE_TAG EXPECTED_TAG EXPECTED_COMMIT CHALLENGE ESP_PARTUUID PREVIOUS_BOOT_ID RECEIPT [--slot-uuids DISK_UUID ROOT_PARTUUID]\n  vinix-system-update check-installed-ready-ssh FINGERPRINT CACHE_DIR ALLOWED_SIGNERS ARCH REVIEW_BASE_TAG EXPECTED_TAG EXPECTED_COMMIT CHALLENGE ESP_PARTUUID PREVIOUS_BOOT_ID FLEET_INVENTORY HOST READINESS_SECONDS [--slot-uuids DISK_UUID ROOT_PARTUUID]\n  vinix-system-update check-installed-health FINGERPRINT CACHE_DIR ALLOWED_SIGNERS ARCH REVIEW_BASE_TAG EXPECTED_TAG EXPECTED_COMMIT BOOT_CHALLENGE ESP_PARTUUID PREVIOUS_BOOT_ID READY_RECEIPT HEALTH_CHALLENGE HEALTH_RECEIPT [--slot-uuids DISK_UUID ROOT_PARTUUID]\n  vinix-system-update observe-installed-health FINGERPRINT CACHE_DIR ALLOWED_SIGNERS ARCH REVIEW_BASE_TAG EXPECTED_TAG EXPECTED_COMMIT BOOT_CHALLENGE ESP_PARTUUID PREVIOUS_BOOT_ID READY_RECEIPT FLEET_INVENTORY HOST [--slot-uuids DISK_UUID ROOT_PARTUUID]\n  vinix-system-update observe-installed-health-ssh FINGERPRINT CACHE_DIR ALLOWED_SIGNERS ARCH REVIEW_BASE_TAG EXPECTED_TAG EXPECTED_COMMIT BOOT_CHALLENGE ESP_PARTUUID PREVIOUS_BOOT_ID FLEET_INVENTORY HOST READINESS_SECONDS [--slot-uuids DISK_UUID ROOT_PARTUUID]\n  vinix-system-update confirm-managed-trial FINGERPRINT CACHE_DIR ALLOWED_SIGNERS x86_64 REVIEW_BASE_TAG EXPECTED_TAG EXPECTED_COMMIT VM_STATE READY_RECEIPT FLEET_INVENTORY HOST\n  vinix-system-update confirm-managed-trial-ssh FINGERPRINT CACHE_DIR ALLOWED_SIGNERS x86_64 REVIEW_BASE_TAG EXPECTED_TAG EXPECTED_COMMIT VM_STATE FLEET_INVENTORY HOST\n  vinix-system-update stage-healthy-promotion FINGERPRINT CACHE_DIR ALLOWED_SIGNERS x86_64 REVIEW_BASE_TAG EXPECTED_TAG EXPECTED_COMMIT BOOT_CHALLENGE ESP_PARTUUID PREVIOUS_BOOT_ID READY_RECEIPT FLEET_INVENTORY HOST PROMOTION_FINGERPRINT OVMF_VARS CURRENT_ESP NEW_VARS [--slot-uuids DISK_UUID ROOT_PARTUUID]\n  vinix-system-update select-healthy-promotion FINGERPRINT CACHE_DIR ALLOWED_SIGNERS x86_64 REVIEW_BASE_TAG EXPECTED_TAG EXPECTED_COMMIT BOOT_CHALLENGE ESP_PARTUUID PREVIOUS_BOOT_ID READY_RECEIPT FLEET_INVENTORY HOST PROMOTION_FINGERPRINT TEMPLATE_BANK EXPECTED_TEMPLATE_SHA256 CURRENT_ESP [--slot-uuids DISK_UUID ROOT_PARTUUID]\n  vinix-system-update compare-images ALLOWED_SIGNERS BEFORE_CACHE BEFORE_REVIEW BEFORE_FINGERPRINT AFTER_CACHE AFTER_REVIEW AFTER_FINGERPRINT\n  vinix-system-update export-image-changes ALLOWED_SIGNERS BEFORE_CACHE BEFORE_REVIEW BEFORE_FINGERPRINT AFTER_CACHE AFTER_REVIEW AFTER_FINGERPRINT\n  vinix-system-update compare-packages ALLOWED_SIGNERS BEFORE_CACHE BEFORE_REVIEW BEFORE_FINGERPRINT AFTER_CACHE AFTER_REVIEW AFTER_FINGERPRINT\n  vinix-system-update export-package-changes ALLOWED_SIGNERS BEFORE_CACHE BEFORE_REVIEW BEFORE_FINGERPRINT AFTER_CACHE AFTER_REVIEW AFTER_FINGERPRINT\n'

struct Request {
	directory     string
	signers       string
	architecture  string
	installed_tag string
	expected_tag  string
	commit        string
}

struct Asset {
	name   string @[required]
	bytes  u64    @[required]
	sha256 string @[required]
}

struct Source {
	repository string @[required]
	commit     string @[required]
}

struct Image {
	iso                    Asset  @[required]
	installed_release      string @[required]
	signed_package_receipt ?Asset
}

// The versioned release inventory carries additional fields for provenance.
// This reviewer consumes the target identity and complete-asset bindings.
struct Inventory {
	format       int    @[required]
	tag          string @[required]
	channel      string @[required]
	architecture string @[required]
	source       Source @[required]
	image        Image  @[required]
}

struct Candidate {
	repository       string
	architecture     string
	installed_tag    string
	candidate_tag    string
	channel          string
	source_commit    string
	checksums_sha256 string
	signers_sha256   string
	image            Asset
	inventory        Asset
	package_receipt  ?Asset @[omitempty]
}

struct Review {
	format      int = 1
	candidate   Candidate
	fingerprint string
}

fn target_suffix(architecture string) !string {
	return match architecture {
		'x86_64' { 'amd64' }
		'aarch64' { 'arm64' }
		else { error('target architecture must be x86_64 or aarch64') }
	}
}

fn verify_metadata(directory string, name string, verified releasesignature.VerifiedChecksums) !(string, Asset) {
	digest := verified.digest(name) or { return error('${name} is missing from the signed checksums') }
	content := pkgcore.read_metadata(os.join_path(directory, name))!
	if sha256.hexhash(content) != digest {
		return error('${name} differs from the signed checksums')
	}
	return content, Asset{name, u64(content.len), digest}
}

fn verify_package_receipt(request Request, name string, declared Asset, iso Asset, checksums releasesignature.VerifiedChecksums) !string {
	if declared.name != name {
		return error('the image inventory names a different package receipt')
	}
	content, asset := verify_metadata(request.directory, name, checksums)!
	if asset != declared { return error('the package receipt differs from the image inventory') }
	receipt := json2.decode[pkgcore.IsoPackageReceipt](content) or { return error('invalid release package receipt') }
	if receipt.format != 1 || receipt.iso_sha256 != iso.sha256
		|| receipt.architecture != request.architecture {
		return error('package receipt belongs to a different image or architecture')
	}
	return content
}

fn review_candidate_inventory(request Request) !(Review, string, string) {
	suffix := target_suffix(request.architecture)!
	installed := releaseversion.parse(request.installed_tag)!
	version := releaseversion.parse(request.expected_tag)!
	if version.channel != installed.channel {
		return error('the candidate belongs to a different release channel')
	}
	if !version.newer_than(installed) {
		return error('the candidate must be newer than the installed release')
	}
	checksums_path := os.join_path(request.directory, 'SHA256SUMS')
	signature_path := os.join_path(request.directory, releasesignature.signature_name)
	mut signed_repository := repository
	checksums := releasesignature.verify_checksums(repository, request.expected_tag, request.commit,
		checksums_path, signature_path, request.signers) or {
		signed_repository = previous_repository
		releasesignature.verify_checksums(previous_repository, request.expected_tag, request.commit,
			checksums_path, signature_path, request.signers)!
	}
	text, manifest := verify_metadata(request.directory, 'vinix-image-${suffix}.json', checksums)!
	inventory := json2.decode[Inventory](text) or { return error('invalid release image inventory') }
	if inventory.format != 1 || inventory.tag != request.expected_tag || inventory.channel != version.channel
		|| inventory.architecture != request.architecture || inventory.source.repository != signed_repository
		|| inventory.source.commit != request.commit || inventory.image.installed_release != request.expected_tag {
		return error('image inventory does not identify the expected release and target architecture')
	}
	image := inventory.image.iso
	image_name := 'vinix-${suffix}.iso'
	digest := checksums.digest(image_name) or { return error('${image_name} is missing from the signed checksums') }
	if image.name != image_name || image.bytes == 0 || image.sha256 != digest {
		return error('image inventory and signed ISO checksum disagree')
	}
	receipt_name := 'vinix-packages-${suffix}.json'
	mut packages := ''
	if declared := inventory.image.signed_package_receipt {
		packages = verify_package_receipt(request, receipt_name, declared, image, checksums)!
	} else if _ := checksums.digest(receipt_name) {
		return error('the image inventory omits the signed package receipt')
	}
	candidate := Candidate{
		repository:       signed_repository
		architecture:     request.architecture
		installed_tag:    request.installed_tag
		candidate_tag:    request.expected_tag
		channel:          version.channel
		source_commit:    request.commit
		checksums_sha256: checksums.checksums_sha256
		signers_sha256:   checksums.signers_sha256
		image:            image
		inventory:        manifest
		package_receipt:  inventory.image.signed_package_receipt
	}
	return Review{
		candidate:   candidate
		fingerprint: sha256.hexhash('Vinix system update review v1\n' + json2.encode(candidate))
	}, text, packages
}

fn review_candidate_metadata(request Request) !Review {
	result, _, _ := review_candidate_inventory(request)!
	return result
}

fn review(request Request) !Review {
	result := review_candidate_metadata(request)!
	image := result.candidate.image
	if !pkgcore.verified_file(os.join_path(request.directory, image.name), pkgcore.Payload{
		sha256: image.sha256
		bytes:  image.bytes
	}) {
		return error('ISO bytes or length differ from the signed release inventory')
	}
	return result
}

fn confirm_review(result Review, fingerprint string) ! {
	if result.fingerprint != fingerprint {
		return error('system update review fingerprint differs')
	}
}

const explicit_installed_target_commands = ['check-installed', 'check-installed-ssh',
	'check-installed-ready', 'check-installed-ready-ssh', 'check-installed-health',
	'observe-installed-health', 'observe-installed-health-ssh', 'stage-healthy-promotion',
	'select-healthy-promotion']!

fn run(args []string) ! {
	if args.len == 0 || args == ['--help'] {
		print(usage)
		return
	}
	if args == ['boot-challenge'] {
		println(new_boot_challenge()!)
		return
	}
	if args[0] in ['compare-images', 'export-image-changes', 'compare-packages', 'export-package-changes'] {
		if args.len != 8 { return error(usage) }
		before := ApprovedImage{args[2], args[3], args[4]}
		after := ApprovedImage{args[5], args[6], args[7]}
		report := match args[0] {
			'compare-images' { json2.encode(compare_images(args[1], before, after)!) }
			'export-image-changes' { json2.encode(compare_images(args[1], before, after)!.counts()) }
			'export-package-changes' { json2.encode(compare_packages(args[1], before, after)!.counts()) }
			else { json2.encode(compare_packages(args[1], before, after)!) }
		}
		println(report)
		return
	}
	count := match args[0] {
		'review' { 7 }
		'check', 'select-media' { 8 }
		'stage' { 9 }
		'check-boot' { 10 }
	'check-installed', 'confirm-managed-trial-ssh' { 11 }
		'check-installed-ready', 'check-installed-ssh' { 12 }
		'confirm-managed-trial' { 12 }
		'check-installed-health', 'check-installed-ready-ssh', 'observe-installed-health', 'observe-installed-health-ssh' { 14 }
		'stage-healthy-promotion', 'select-healthy-promotion' { 18 }
		else { return error(usage) }
	}
	explicit_target := args[0] in explicit_installed_target_commands
	if args.len < count || (!explicit_target && args.len != count) { return error(usage) }
	approving := args[0] != 'review'
	if approving && !pkgcore.digest_valid(args[1]) {
		return error('invalid update review fingerprint')
	}
	values := args[if approving { 2 } else { 1 }..count]
	request := Request{values[0], values[1], values[2], values[3], values[4], values[5]}
	target := if explicit_target {
		parse_installed_target(values[6], values[7], args[count..])!
	} else {
		InstalledTarget{}
	}
	if args[0] in ['stage', 'select-media', 'check-installed-ssh', 'check-installed-ready-ssh', 'observe-installed-health', 'observe-installed-health-ssh', 'confirm-managed-trial', 'confirm-managed-trial-ssh', 'stage-healthy-promotion', 'select-healthy-promotion'] {
		os.signal_opt(.int, stop_update_stage)!
		os.signal_opt(.term, stop_update_stage)!
	}
	if args[0] == 'check-boot' {
		println(json2.encode(check_boot(request, args[1], values[6], values[7])!))
		return
	}
	if args[0] == 'check-installed' {
		println(json2.encode(check_installed(request, args[1], target, values[8])!))
		return
	}
	if args[0] == 'check-installed-ssh' {
		println(json2.encode(check_installed_ssh(request, args[1], target,
			values[8], values[9])!))
		return
	}
	if args[0] == 'check-installed-ready' {
		println(json2.encode(check_installed_ready(request, args[1], target,
			values[8], values[9])!))
		return
	}
	if args[0] == 'check-installed-ready-ssh' {
		println(json2.encode(check_installed_ready_ssh(request, args[1], target,
			values[8], values[9], values[10], values[11])!))
		return
	}
	if args[0] == 'check-installed-health' {
		println(json2.encode(check_installed_health(request, args[1], target,
			values[8], values[9], values[10], values[11])!))
		return
	}
	if args[0] == 'observe-installed-health' {
		println(json2.encode(observe_installed_health(request, args[1], target,
			values[8], values[9], values[10], values[11])!))
		return
	}
	if args[0] == 'confirm-managed-trial' {
		println(json2.encode(confirm_managed_trial(request, args[1], values[6], values[7],
			values[8], values[9])!))
		return
	}
	if args[0] == 'observe-installed-health-ssh' {
		println(json2.encode(observe_installed_health_ssh(request, args[1], target,
			values[8], values[9], values[10], values[11])!))
		return
	}
	if args[0] == 'confirm-managed-trial-ssh' {
		println(json2.encode(confirm_managed_trial_ssh(request, args[1], values[6], values[7], values[8])!))
		return
	}
	if args[0] == 'stage-healthy-promotion' {
		firmware := PromotionRequest{values[12], values[13], values[14], values[15]}
		println(json2.encode(stage_healthy_promotion(request, args[1], target,
			values[8], values[9], values[10], values[11], firmware)!))
		return
	}
	if args[0] == 'select-healthy-promotion' {
		firmware := PromotionSelectionRequest{values[12], values[13], values[14], values[15]}
		println(json2.encode(select_healthy_promotion(request, args[1], target,
			values[8], values[9], values[10], values[11], firmware)!))
		return
	}
	if args[0] == 'select-media' {
		println(json2.encode(select_media(request, args[1], update_stage_stopped)!))
		return
	}
	if args[0] == 'stage' {
		result := stage(request, args[1], values[6], update_stage_stopped)!
		println(json2.encode(result))
		return
	}
	result := review(request)!
	if approving { confirm_review(result, args[1])! }
	println(json2.encode(result))
}

fn main() {
	run(os.args[1..]) or {
		eprintln('vinix-system-update: ${err}')
		exit(1)
	}
}
