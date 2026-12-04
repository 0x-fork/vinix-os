// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os
import tools.packages.pkgcore
import tools.sourcecommand

const retained_package_approvals = {
	'aarch64-before': '97976b8223bfe7d30b14011e987de13cfdfa2cea34894066edce937f3b7189d4'
	'aarch64-after':  '72f09e3f28a51bdfdd3eb8dd65ab0d46b540a785a3bd6d1387070bc13e336a9b'
	'x86_64-before':  '6d37d6ebe26bdedb1c01483fd1548d4fb1516d3200d4468d13c0036624a360a9'
	'x86_64-after':   '895068163d6c3176acde6c29b70cd898ace0e57314eea15622eaf8e3c17bee1e'
}

fn retained_package_input(replay string, name string) []string {
	return [os.join_path(replay, name, 'approved'), os.join_path(replay, name, 'review.json'),
		retained_package_approvals[name]]
}

fn qualify_package_change_export(update string, retained string, state string) ! {
	executable := os.find_abs_path_of_executable(update)!
	os.mkdir(state, mode: 0o700)!
	replay := os.join_path(retained, 'replay')
	signers := os.join_path(replay, 'allowed-signers')
	prefix := [executable, 'export-package-changes', signers]
	forward := '{"format":1,"applications_added":7,"applications_removed":0,"publishers_added":1,"publishers_removed":0,"publishers_changed":0,"configuration_changed":true,"deployment_changed":true}\n'
	reverse := '{"format":1,"applications_added":0,"applications_removed":7,"publishers_added":0,"publishers_removed":1,"publishers_changed":0,"configuration_changed":true,"deployment_changed":true}\n'
	identical := '{"format":1,"applications_added":0,"applications_removed":0,"publishers_added":0,"publishers_removed":0,"publishers_changed":0,"configuration_changed":false,"deployment_changed":false}\n'
	for architecture in ['aarch64', 'x86_64'] {
		before := retained_package_input(replay, '${architecture}-before')
		after := retained_package_input(replay, '${architecture}-after')
		expect_image_export(state, '${architecture}-forward', [...prefix, ...before, ...after], forward)!
		expect_image_export(state, '${architecture}-reverse', [...prefix, ...after, ...before], reverse)!
		expect_image_export(state, '${architecture}-identical', [...prefix, ...after, ...after], identical)!
		expect_image_export(state, '${architecture}-detailed', [executable, 'compare-packages', signers,
			...before, ...after], os.read_file(os.join_path(replay, '${architecture}-forward.json'))!)!
		refuse_image_export(state, '${architecture}-wrong-pin', [...prefix, ...before, ...after[..2], before[2]],
			'after image: system update review fingerprint differs')!
		work := sourcecommand.temporary('vinix-package-export-refusal')!
		defer { os.rmdir_all(work) or {} }
		suffix := if architecture == 'aarch64' { 'arm64' } else { 'amd64' }
		receipt := 'vinix-packages-${suffix}.json'
		for name in ['SHA256SUMS', 'SHA256SUMS.sig', 'vinix-${suffix}.iso', 'vinix-image-${suffix}.json', receipt] {
			os.cp(os.join_path(after[0], name), work)!
		}
		candidate := os.join_path(work, receipt)
		change_image_test_byte(candidate)!
		os.write_file(os.join_path(state, '${architecture}-changed-receipt.sha256'), '${pkgcore.hash_file(candidate)!}  ${receipt}\n')!
		refuse_image_export(state, '${architecture}-changed-receipt', [...prefix, ...before, work, ...after[1..]],
			'${receipt} differs from the signed checksums')!
		println('${architecture} signed package change export, detailed comparison and refusal checks PASS')
	}
}
