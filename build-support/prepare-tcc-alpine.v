// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import alpinecore
import apkprovenance
import crypto.sha256
import os
import sourcecommand

const package_version = '0.9.27_git20250619-r1'
const package_names = ['tcc', 'tcc-dev', 'tcc-libs', 'tcc-libs-static']
const index_name = 'tcc-community-APKINDEX.tar.gz'
const max_tcc_apk_bytes = 4 * 1024 * 1024

struct TargetTrust {
	key_id     string
	key_sha256 string
	apk_sha256 []string
}

fn target_trust(arch string) !TargetTrust {
	return match arch {
		'aarch64' {
			TargetTrust{'616ae350', 'd11f6b21c61b4274e182eb888883a8ba8acdbf820dcc7a6d82a7d9fc2fd2836d', [
				'5329d1702d2a7ff39efdab46b915308d1479a37595619a9002ec4b3e35eba209',
				'c68f967def600a0e877ca8941354b987a67ad17695e6b962f64847dd8069fe37',
				'b46e95d8dc6e643b836ea3809d964f9c0628adc621602c29d94207d99a9e1e7c',
				'50e4866cb072e898643e178d78b974fc6e04e88f45f18ebfdc3bb2f11ca86c2a',
			]}
		}
		'x86_64' {
			TargetTrust{'6165ee59', '207e4696d3c05f7cb05966aee557307151f1f00217af4143c1bcaf33b8df733f', [
				'91be3c8254290b61c0deaf49c48e43c180a6bb9e4c88aac6bcde5e42c10c9bc5',
				'ac024039585653b6a3a903a60029e067ac5bba4f86472f3c0dc2360c72dfb349',
				'ac5642a8707efbd721173a18b216eff5519ef766ad58b12a67777c6bb507c230',
				'45db2c2096bcff86be76d61f3dcb5ae84f118a880e81cb2a3b44011980feade7',
			]}
		}
		else { return error('unsupported TinyCC Alpine architecture: ${arch}') }
	}
}

fn snapshot_download(cache string, destination string, url string) !bool {
	stored := os.join_path(cache, os.file_name(destination))
	if metadata := os.lstat(stored) {
		if metadata.get_filetype() != .regular {
			return error('cached TinyCC input is not a regular file: ${stored}')
		}
		os.cp(stored, destination)!
		return false
	} else {
		if err.code() != C.ENOENT { return err }
	}
	println('==> Fetching Alpine TCC input ${os.file_name(destination)}...')
	fetch := sourcecommand.capture(['curl', '-fsSL', '--retry', '3', '-o', destination, '--', url],
		os.environ(), 300, 64 * 1024, unsafe { nil })!
	if fetch.status != 0 { return error('TinyCC download failed: ${fetch.stderr.trim_space()}') }
	return true
}

fn prepare(arch string, repository string, cache string, work string) ! {
	trust := target_trust(arch)!
	key := '${os.dir(@FILE)}/alpine-keys/alpine-devel@lists.alpinelinux.org-${trust.key_id}.rsa.pub'
	archives := os.join_path(work, 'archives')
	os.mkdir(archives)!
	mut downloaded := []string{}
	index := os.join_path(archives, index_name)
	if snapshot_download(cache, index, '${repository}/APKINDEX.tar.gz')! {
		downloaded << index_name
	}
	content := apkprovenance.read_signed_index(index, key, trust.key_sha256)!
	packages := alpinecore.parse_text(content, 'community')!.filter(it.version == package_version)
	selected := alpinecore.select_exact(packages, package_names)!

	mut identities := ''
	mut manifest := ''
	for i, package in selected {
		name := '${package.name}-${package.version}.apk'
		identities += apkprovenance.signed_package_row(package.repository, name, package.archive_identity)!
		manifest += '${package.repository}\t${name}\n'
		archive := os.join_path(archives, name)
		if snapshot_download(cache, archive, '${repository}/${name}')! { downloaded << name }
		if os.file_size(archive) > max_tcc_apk_bytes
			|| sha256.sum(os.read_bytes(archive)!).hex() != trust.apk_sha256[i] {
			return error('Alpine TCC package checksum mismatch: ${name}')
		}
	}
	selection := os.join_path(work, 'tcc-packages')
	selection_with_identities := os.join_path(work, 'package-identities')
	os.write_file(selection, manifest)!
	os.write_file(selection_with_identities, identities)!
	verified := apkprovenance.verify_packages(arch, selection_with_identities, archives,
		os.join_path(work, 'payloads'), key, trust.key_sha256)!
	suffix := '/community/${arch}'
	mirror := if repository.ends_with(suffix) {
		repository[..repository.len - suffix.len]
	} else {
		''
	}
	os.write_file(os.join_path(work, 'alpine-tcc.json'), apkprovenance.record(arch, mirror,
		selection, archives)!)!

	// Refill the shared cache only after all four private snapshots verify.
	for name in downloaded {
		os.rename(os.join_path(archives, name), os.join_path(cache, name))!
	}
	println('verified ${verified} pinned Alpine TinyCC packages for ${arch}')
}

fn main() {
	if os.args.len != 5 {
		eprintln('usage: prepare-tcc-alpine ARCH COMMUNITY_REPOSITORY DOWNLOADS PRIVATE_WORKSPACE')
		exit(2)
	}
	prepare(os.args[1], os.args[2].trim_right('/'), os.args[3], os.args[4]) or {
		eprintln('prepare-tcc-alpine: ${err}')
		exit(1)
	}
}
