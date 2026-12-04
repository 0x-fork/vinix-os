// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import crypto.sha256
import json2

const sample_image_asset = Asset{'vinix.iso', 1, 'fixture'}
const sample_image_candidate = Candidate{
	architecture:  'x86_64'
	channel:       'preview'
	candidate_tag: 'iso-preview-2026-12-01'
	image:         sample_image_asset
	inventory:     sample_image_asset
}
const sample_archive_root = ImageMember{ path: '/', type: 'directory', mode: 0o755, uid: 0, gid: 0 }

fn comparison_media(candidate Candidate, members []ImageMember) ReviewedMedia {
	return ReviewedMedia{
		review:    Review{ candidate: candidate }
		inventory: json2.encode(ImageMemberInventory{ImageMembers{members}})
	}
}

fn test_image_comparison_reports_ordered_changes_for_contents_and_metadata() {
	base := sample_image_candidate
	next := Candidate{ ...base, candidate_tag: 'iso-preview-2026-12-02', installed_tag: base.candidate_tag }
	root := sample_archive_root
	old_file := ImageMember{ ...root, path: '/bin/tool', type: 'file', bytes: 3, sha256: sha256.hexhash('old') }
	new_file := ImageMember{ ...old_file, sha256: sha256.hexhash('new') }
	old_link := ImageMember{ ...root, path: '/tool', type: 'symlink', mode: 0o777, target: 'bin/tool' }
	new_link := ImageMember{ ...old_link, target: '/bin/tool' }
	old_device := ImageMember{ ...root, path: '/dev/disk', type: 'block_device', mode: 0o600, major: 8 }
	new_device := ImageMember{ ...old_device, uid: 1, gid: 2, mode: 0o660, minor: 1 }
	removed := ImageMember{ ...root, path: '/run/old', type: 'fifo', mode: 0o600 }
	added := ImageMember{ ...root, path: '/run/new', type: 'file', mode: 0o600, sha256: sha256.hexhash('') }
	before := comparison_media(base, [removed, old_link, root, old_device, old_file])
	after := comparison_media(next, [root, added, new_device, new_link, new_file])
	report := compare_image_members(before, after)!
	assert report.before == before.review
	assert report.after == after.review
	assert report.added == 1 && report.removed == 1 && report.changed == 3
	assert json2.encode(report.counts()) == '{"format":1,"added":1,"removed":1,"changed":3}'
	assert report.changes == [
		ImageMemberChange{'/bin/tool', 'changed', old_file, new_file},
		ImageMemberChange{'/dev/disk', 'changed', old_device, new_device},
		ImageMemberChange{'/run/new', 'added', none, added},
		ImageMemberChange{'/run/old', 'removed', removed, none},
		ImageMemberChange{'/tool', 'changed', old_link, new_link},
	]
	reverse := compare_image_members(after, before)!
	assert reverse.changes[2] == ImageMemberChange{'/run/new', 'removed', added, none}
	assert compare_image_members(before, before)!.changes.len == 0
}

fn test_image_comparison_rejects_incompatible_review_pairs() {
	base := Candidate{ ...sample_image_candidate, architecture: 'aarch64', signers_sha256: 'first' }
	root := sample_archive_root
	before := comparison_media(base, [root])
	for candidate in [Candidate{ ...base, architecture: 'x86_64' },
		Candidate{ ...base, channel: 'stable' }, Candidate{ ...base, signers_sha256: 'other' }] {
		compare_image_members(before, comparison_media(candidate, [root])) or {
			assert err.msg().contains('must share')
			continue
		}
		assert false, 'accepted incompatible image review'
	}
}

fn test_image_comparison_refuses_ambiguous_or_invalid_member_inventory() {
	for inventory in ['{}', '{"image":{}}', '{"image":{"members":null}}', '{"image":{"members":[]}}',
		'{"image":{"members":[{"path":"/bad","type":"directory","uid":0,"gid":0}]}}'] {
		image_members(inventory) or { continue }
		assert false, 'accepted invalid image inventory ${inventory}'
	}
	root := sample_archive_root
	for members in [[root, root], [ImageMember{ ...root, path: 'relative' }],
		[ImageMember{ ...root, path: '/a/../b' }], [ImageMember{ ...root, path: '/a//b' }],
		[ImageMember{ ...root, path: '/a', type: 'file' }]] {
		image_members(comparison_media(sample_image_candidate, members).inventory) or { continue }
		assert false, 'accepted invalid image members ${members}'
	}
}
