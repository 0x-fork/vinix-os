// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import tools.packages.pkgcore
import tools.packages.pkgprotocol

// The existing image review authenticates the receipt and binds its target.
// Require the selection fields before using it as a comparison input.
struct PackageSelection {
	configuration_sha256 string                @[required]
	deployment_sha256    string                @[required]
	applications         []string              @[required]
	publishers           []ReceiptPublisherPin @[required]
}

struct ReceiptPublisherPin {
	id              string @[required]
	public_key      string @[required]
	sequence        u64    @[required]
	index_sha256    string @[required]
	payload_bytes   u64    @[required]
	reviewed_origin string @[omitempty]
}

struct ReceiptDigestPair {
	before string
	after  string
}

struct ReceiptApplications {
	added   []string
	removed []string
}

struct ReceiptPublisherChange {
	id     string
	before ReceiptPublisherPin
	after  ReceiptPublisherPin
}

struct ReceiptPublishers {
mut:
	added   []ReceiptPublisherPin
	removed []ReceiptPublisherPin
	changed []ReceiptPublisherChange
}

struct PackageComparison {
	format               int = 1
	before               Review
	after                Review
	configuration_sha256 ReceiptDigestPair
	deployment_sha256    ReceiptDigestPair
	applications         ReceiptApplications
	publishers           ReceiptPublishers
}

struct PackageChangeCounts {
	format                int = 1
	applications_added    int
	applications_removed  int
	publishers_added      int
	publishers_removed    int
	publishers_changed    int
	configuration_changed bool
	deployment_changed    bool
}

fn (comparison PackageComparison) counts() PackageChangeCounts {
	return PackageChangeCounts{
		applications_added:    comparison.applications.added.len
		applications_removed:  comparison.applications.removed.len
		publishers_added:      comparison.publishers.added.len
		publishers_removed:    comparison.publishers.removed.len
		publishers_changed:    comparison.publishers.changed.len
		configuration_changed: comparison.configuration_sha256.before != comparison.configuration_sha256.after
		deployment_changed:    comparison.deployment_sha256.before != comparison.deployment_sha256.after
	}
}

fn read_package_selection(text string) !PackageSelection {
	if text == '' { return error('no signed package receipt') }
	receipt := json2.decode[PackageSelection](text) or { return error('invalid signed package selection') }
	if !pkgcore.digest_valid(receipt.configuration_sha256) {
		return error('invalid signed package configuration digest')
	}
	if (receipt.deployment_sha256 != '' || receipt.applications.len != 0)
		&& !pkgcore.digest_valid(receipt.deployment_sha256) {
		return error('invalid signed package deployment digest')
	}
	mut applications := map[string]bool{}
	for id in receipt.applications {
		if !pkgcore.identifier(id) || id in applications {
			return error('invalid or duplicate signed application ID')
		}
		applications[id] = true
	}
	mut publishers := map[string]bool{}
	for publisher in receipt.publishers {
		if !pkgcore.identifier(publisher.id) || publisher.id in publishers
			|| publisher.sequence == 0 || !pkgcore.digest_valid(publisher.index_sha256)
			|| !pkgcore.digest_valid(publisher.public_key)
			|| (publisher.reviewed_origin != '' && (!publisher.reviewed_origin.starts_with('https://')
				|| !pkgprotocol.valid_repository_url(publisher.reviewed_origin))) {
			return error('invalid or duplicate signed publisher pin')
		}
		publishers[publisher.id] = true
	}
	return receipt
}

fn compare_receipt_applications(before []string, after []string) ReceiptApplications {
	mut previous := map[string]bool{}
	mut current := map[string]bool{}
	for id in before { previous[id] = true }
	for id in after { current[id] = true }
	mut added := after.filter(it !in previous)
	mut removed := before.filter(it !in current)
	added.sort()
	removed.sort()
	return ReceiptApplications{added, removed}
}

fn compare_receipt_publishers(before []ReceiptPublisherPin, after []ReceiptPublisherPin) ReceiptPublishers {
	mut previous := map[string]ReceiptPublisherPin{}
	mut current := map[string]ReceiptPublisherPin{}
	for publisher in before { previous[publisher.id] = publisher }
	for publisher in after { current[publisher.id] = publisher }
	mut result := ReceiptPublishers{}
	for id, publisher in previous {
		next := current[id] or {
			result.removed << publisher
			continue
		}
		if publisher != next {
			result.changed << ReceiptPublisherChange{id, publisher, next}
		}
	}
	for id, publisher in current {
		if id !in previous { result.added << publisher }
	}
	result.added.sort(a.id < b.id)
	result.removed.sort(a.id < b.id)
	result.changed.sort(a.id < b.id)
	return result
}

fn compare_package_receipts(before ReviewedMedia, after ReviewedMedia) !PackageComparison {
	check_image_comparison_scope(before.review.candidate, after.review.candidate)!
	previous := read_package_selection(before.package_receipt) or { return error('before image: ${err.msg()}') }
	current := read_package_selection(after.package_receipt) or { return error('after image: ${err.msg()}') }
	return PackageComparison{
		before:               before.review
		after:                after.review
		configuration_sha256: ReceiptDigestPair{previous.configuration_sha256, current.configuration_sha256}
		deployment_sha256:    ReceiptDigestPair{previous.deployment_sha256, current.deployment_sha256}
		applications:         compare_receipt_applications(previous.applications, current.applications)
		publishers:           compare_receipt_publishers(previous.publishers, current.publishers)
	}
}

fn compare_packages(signers string, before ApprovedImage, after ApprovedImage) !PackageComparison {
	old := open_approved_image(signers, before) or { return error('before image: ${err.msg()}') }
	defer { old.close() }
	new := open_approved_image(signers, after) or { return error('after image: ${err.msg()}') }
	defer { new.close() }
	result := compare_package_receipts(old, new)!
	check_comparison_media(old, before.cache, new, after.cache)!
	return result
}
