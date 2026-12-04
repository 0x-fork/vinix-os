// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2

const package_configuration = 'a'.repeat(64)
const package_deployment = 'b'.repeat(64)
const package_compare_asset = Asset{'vinix.iso', 1, 'fixture'}
const package_compare_candidate = Candidate{
	architecture:   'aarch64'
	channel:        'preview'
	signers_sha256: 'fixture'
	image:          package_compare_asset
	inventory:      package_compare_asset
}

fn receipt_publisher(id string) ReceiptPublisherPin {
	return ReceiptPublisherPin{
		id:              id
		public_key:      'c'.repeat(64)
		sequence:        1
		index_sha256:    'd'.repeat(64)
		payload_bytes:   100
		reviewed_origin: 'https://fixture.example/packages'
	}
}

fn package_comparison_media(selection PackageSelection) ReviewedMedia {
	return ReviewedMedia{
		review:          Review{ candidate: package_compare_candidate }
		package_receipt: json2.encode(selection)
	}
}

fn test_package_receipt_comparison_orders_and_reverses_selection_changes() {
	stable := receipt_publisher('shared')
	old := receipt_publisher('tools')
	new := ReceiptPublisherPin{
		...old
		sequence:        2
		public_key:      'e'.repeat(64)
		index_sha256:    'f'.repeat(64)
		payload_bytes:   120
		reviewed_origin: 'https://next.example/packages'
	}
	old_only := receipt_publisher('deprecated')
	new_only := receipt_publisher('office')
	before := package_comparison_media(PackageSelection{
		configuration_sha256: package_configuration
		deployment_sha256:    package_deployment
		applications:         ['z.old', 'shared', 'a.old']
		publishers:           [old, stable, old_only]
	})
	after := package_comparison_media(PackageSelection{
		configuration_sha256: 'c'.repeat(64)
		deployment_sha256:    package_deployment
		applications:         ['z.new', 'a.new', 'shared']
		publishers:           [new_only, stable, new]
	})
	diff := compare_package_receipts(before, after)!
	assert diff.configuration_sha256 == ReceiptDigestPair{package_configuration, 'c'.repeat(64)}
	assert diff.deployment_sha256 == ReceiptDigestPair{package_deployment, package_deployment}
	assert diff.applications == ReceiptApplications{['a.new', 'z.new'], ['a.old', 'z.old']}
	assert diff.publishers.added == [new_only]
	assert diff.publishers.removed == [old_only]
	assert diff.publishers.changed == [ReceiptPublisherChange{'tools', old, new}]
	assert json2.encode(diff.counts()) == '{"format":1,"applications_added":2,"applications_removed":2,"publishers_added":1,"publishers_removed":1,"publishers_changed":1,"configuration_changed":true,"deployment_changed":false}'
	reverse := compare_package_receipts(after, before)!
	assert reverse.applications.added == diff.applications.removed
	assert reverse.publishers.changed == [ReceiptPublisherChange{'tools', new, old}]
	assert compare_package_receipts(before, before)!.counts() == PackageChangeCounts{}
}

fn test_package_selection_requires_complete_unambiguous_signed_fields() {
	base := PackageSelection{
		configuration_sha256: package_configuration
		deployment_sha256:    ''
		applications:         []
		publishers:           []
	}
	assert read_package_selection(json2.encode(base))! == base
	publisher := receipt_publisher('fixture')
	for bad in [PackageSelection{ ...base, configuration_sha256: 'broken' },
		PackageSelection{ ...base, applications: ['app'] }, PackageSelection{
			...base
			deployment_sha256: package_deployment
			applications:      ['app', 'app']
		}, PackageSelection{ ...base, publishers: [publisher, publisher] },
		PackageSelection{ ...base, publishers: [ReceiptPublisherPin{ ...publisher, sequence: 0 }] },
		PackageSelection{
			...base
			publishers: [ReceiptPublisherPin{
				...publisher
				reviewed_origin: 'https://user@fixture.example/packages'
			}]
		}] {
		read_package_selection(json2.encode(bad)) or { continue }
		assert false, 'accepted invalid signed package selection'
	}
	for bad in ['{}', json2.encode(base).replace(',"publishers":[]', ''),
		json2.encode(base).replace(',"applications":[]', ''),
		json2.encode(base).replace('"applications":[]', '"applications":null'),
		json2.encode(base).replace('"publishers":[]', '"publishers":null'),
		json2.encode(PackageSelection{ ...base, publishers: [publisher] }).replace(',"payload_bytes":100', ''),
		json2.encode(base).replace('"applications":[]', '"applications":{}')] {
		read_package_selection(bad) or { continue }
		assert false, 'accepted incomplete or malformed signed package selection ${bad}'
	}
}
