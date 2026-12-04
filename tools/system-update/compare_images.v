// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import tools.packages.pkgcore

struct ApprovedImage {
	cache       string
	review_path string
	fingerprint string
}

struct ImageMemberInventory {
	image ImageMembers @[required]
}

struct ImageMembers {
	members []ImageMember @[required]
}

struct ImageMember {
	path   string @[required]
	type   string @[required]
	mode   i64    @[required]
	uid    i64    @[required]
	gid    i64    @[required]
	bytes  i64    @[omitempty]
	sha256 string @[omitempty]
	target string @[omitempty]
	major  i64    @[omitempty]
	minor  i64    @[omitempty]
}

struct ImageMemberChange {
	path   string
	change string
	before ?ImageMember @[omitempty]
	after  ?ImageMember @[omitempty]
}

struct ImageComparison {
	format int = 1
	before Review
	after  Review
mut:
	added   int
	removed int
	changed int
	changes []ImageMemberChange
}

struct ImageChangeCounts {
	format  int = 1
	added   int
	removed int
	changed int
}

fn (report ImageComparison) counts() ImageChangeCounts {
	return ImageChangeCounts{
		added:   report.added
		removed: report.removed
		changed: report.changed
	}
}

fn open_approved_image(signers string, input ApprovedImage) !ReviewedMedia {
	if !pkgcore.digest_valid(input.fingerprint) {
		return error('invalid update review fingerprint')
	}
	stored := json2.decode[Review](pkgcore.read_metadata(input.review_path)!, strict: true) or {
		return error('invalid saved system update review')
	}
	if stored.format != 1 {
		return error('unsupported saved system update review format')
	}
	confirm_review(stored, input.fingerprint)!
	candidate := stored.candidate
	request := Request{input.cache, signers, candidate.architecture, candidate.installed_tag, candidate.candidate_tag, candidate.source_commit}
	media := open_installed_media(request, input.fingerprint)!
	if media.review != stored {
		media.close()
		return error('saved system update review differs from the reverified candidate')
	}
	return media
}

fn image_members(inventory string) !map[string]ImageMember {
	manifest := json2.decode[ImageMemberInventory](inventory) or {
		return error('signed image inventory does not contain a valid boot archive member list')
	}
	if manifest.image.members.len == 0 {
		return error('signed image inventory contains an empty boot archive member list')
	}
	mut members := map[string]ImageMember{}
	for member in manifest.image.members {
		path := member.path
		if !path.starts_with('/') || path.contains('\x00')
			|| (path != '/' && path[1..].split('/').any(it in ['', '.', '..']!)) {
			return error('noncanonical signed boot archive path ${path}')
		}
		if path in members {
			return error('duplicate signed boot archive path ${path}')
		}
		if member.mode < 0 || member.uid < 0 || member.gid < 0 || member.bytes < 0
			|| member.major < 0 || member.minor < 0 || (path == '/' && member.type != 'directory') {
			return error('invalid signed boot archive metadata for ${path}')
		}
		valid := match member.type {
			'file' { pkgcore.digest_valid(member.sha256) }
			'hardlink', 'symlink' { member.target != '' && !member.target.contains('\x00') }
			'directory', 'character_device', 'block_device', 'fifo' { true }
			else { false }
		}
		if !valid {
			return error('invalid signed boot archive member ${path}')
		}
		members[path] = member
	}
	return members
}

fn check_image_comparison_scope(base Candidate, next Candidate) ! {
	if base.architecture != next.architecture || base.channel != next.channel
		|| base.signers_sha256 != next.signers_sha256 {
		return error('image reviews must share the architecture, release channel and allowed signers')
	}
}

fn compare_image_members(before ReviewedMedia, after ReviewedMedia) !ImageComparison {
	check_image_comparison_scope(before.review.candidate, after.review.candidate)!
	old := image_members(before.inventory) or { return error('before image: ${err.msg()}') }
	new := image_members(after.inventory) or { return error('after image: ${err.msg()}') }
	mut paths := old.keys()
	for path, _ in new {
		if path !in old { paths << path }
	}
	paths.sort()
	mut report := ImageComparison{ before: before.review, after: after.review }
	for path in paths {
		previous := old[path] or {
			report.added++
			report.changes << ImageMemberChange{ path: path, change: 'added', after: new[path] }
			continue
		}
		current := new[path] or {
			report.removed++
			report.changes << ImageMemberChange{ path: path, change: 'removed', before: previous }
			continue
		}
		if previous != current {
			report.changed++
			report.changes << ImageMemberChange{path, 'changed', previous, current}
		}
	}
	return report
}

fn compare_images(signers string, before ApprovedImage, after ApprovedImage) !ImageComparison {
	old := open_approved_image(signers, before) or { return error('before image: ${err.msg()}') }
	defer { old.close() }
	new := open_approved_image(signers, after) or { return error('after image: ${err.msg()}') }
	defer { new.close() }
	result := compare_image_members(old, new)!
	check_comparison_media(old, before.cache, new, after.cache)!
	return result
}

fn check_comparison_media(before ReviewedMedia, before_cache string, after ReviewedMedia, after_cache string) ! {
	check_installed_media_stamp(before, before_cache) or {
		return error('before image cache or ISO changed during comparison')
	}
	check_installed_media_stamp(after, after_cache) or {
		return error('after image cache or ISO changed during comparison')
	}
}
