// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import alpinecore
import apkprovenance
import crypto.sha256
import os
import sourcecommand

const alpine_mirror = 'https://dl-cdn.alpinelinux.org/alpine/v3.20'
const index_name = 'legacy-glx-main-APKINDEX.tar.gz'
const mesa_version = '24.0.9-r1'
const llvm_version = '17.0.6-r2'
const max_glx_apk_bytes = 64 * 1024 * 1024

struct PackagePin {
	name    string
	version string
}

const legacy_glx_packages = [PackagePin{'mesa-dri-gallium', mesa_version}, PackagePin{'mesa-gl', mesa_version},
	PackagePin{'mesa-glapi', mesa_version}, PackagePin{'llvm17-libs', llvm_version}]

struct TargetTrust {
	key_id     string
	key_sha256 string
	apk_sha256 []string
}

fn target_trust(arch string) !TargetTrust {
	return match arch {
		'aarch64' {
			TargetTrust{'616ae350', 'd11f6b21c61b4274e182eb888883a8ba8acdbf820dcc7a6d82a7d9fc2fd2836d', [
				'd09add8cd798b981682c628e6e4aa15f136bef9b704a5d4624ba984caab8dbcf',
				'4d9d63501f1d74ba65d9ba6569980417b25f808794b3e1fc199c8d01fcc104b2',
				'46caff3ba031d23ba96a959a300686b41daed1343c3ad794c31b5f6d2033df07',
				'b408d93fd35f74ad5e888adcea0e8b2d850fcd62ce82feea1e5c47ce1ee03f8c',
			]}
		}
		'x86_64' {
			TargetTrust{'6165ee59', '207e4696d3c05f7cb05966aee557307151f1f00217af4143c1bcaf33b8df733f', [
				'4dc2a1a106a0f393040c216a553ee58ef7694de074106d31da74bdee5c8948d0',
				'99062918648cda1c98a1e1393493c60a738448a8c0537a226e9b36e8f2b3f5fa',
				'e2918a1400382b9940c0ca29fe79e504e7bccc68c788da3088e604b4949831b3',
				'7040337ba6ea6e0b22bf997d8d5571e53dd9cfd3aa263d249e2f9732a41eb42a',
			]}
		}
		else { return error('unsupported legacy GLX architecture: ${arch}') }
	}
}

fn run_tool(args []string) ! {
	result := sourcecommand.capture(args, os.environ(), 300, 64 * 1024, unsafe { nil })!
	if result.status != 0 {
		return error('${os.file_name(args[0])}: ${result.stderr.trim_space()}')
	}
}

fn snapshot_glx_input(cache string, destination string, url string) !bool {
	stored := os.join_path(cache, os.file_name(destination))
	if metadata := os.lstat(stored) {
		if metadata.get_filetype() != .regular {
			return error('cached legacy GLX input is not a regular file: ${stored}')
		}
		if os.file_size(stored) > max_glx_apk_bytes {
			return error('cached legacy GLX input is oversized: ${stored}')
		}
		os.cp(stored, destination)!
		return false
	} else {
		if err.code() != C.ENOENT { return err }
	}
	println('==> Fetching legacy GLX input ${os.file_name(destination)}...')
	run_tool(['curl', '-fsSL', '--retry', '3', '--max-filesize', max_glx_apk_bytes.str(), '-o',
		destination, '--', url])!
	return true
}

fn prepare(arch string, repository string, cache string, work string) ! {
	trust := target_trust(arch)!
	key := '${os.dir(@FILE)}/alpine-keys/alpine-devel@lists.alpinelinux.org-${trust.key_id}.rsa.pub'
	archives := os.join_path(work, 'archives')
	os.mkdir(archives)!
	mut downloaded := []string{}
	index := os.join_path(archives, index_name)
	if snapshot_glx_input(cache, index, '${repository}/APKINDEX.tar.gz')! {
		downloaded << index_name
	}
	text := apkprovenance.read_signed_index(index, key, trust.key_sha256)!
	packages := alpinecore.parse_text(text, 'main')!
	selected := alpinecore.select_exact(packages, legacy_glx_packages.map(it.name))!
	mut identities := ''
	mut manifest := ''
	mut names := []string{cap: selected.len}
	for i, package in selected {
		if package.version != legacy_glx_packages[i].version {
			return error('signed index lacks the pinned legacy GLX release: ${package.name}')
		}
		name := '${package.name}-${package.version}.apk'
		archive := os.join_path(archives, name)
		if snapshot_glx_input(cache, archive, '${repository}/${name}')! { downloaded << name }
		if os.file_size(archive) > max_glx_apk_bytes
			|| sha256.sum(os.read_bytes(archive)!).hex() != trust.apk_sha256[i] {
			return error('legacy GLX package checksum mismatch: ${name}')
		}
		identities += apkprovenance.signed_package_row(package.repository, name, package.archive_identity)!
		manifest += '${package.repository}\t${name}\n'
		names << name
	}
	selection := os.join_path(work, 'legacy-glx-packages')
	signed_selection := os.join_path(work, 'package-identities')
	os.write_file(selection, manifest)!
	os.write_file(signed_selection, identities)!
	payloads := os.join_path(work, 'payloads')
	verified := apkprovenance.verify_packages(arch, signed_selection, archives, payloads, key,
		trust.key_sha256)!
	println('verified ${verified} pinned Alpine legacy GLX packages for ${arch}')
	staging := os.join_path(work, 'staging')
	os.mkdir(staging)!
	for name in names {
		run_tool(['tar', 'xzf', os.join_path(payloads, name + '.tar.gz'), '-C', staging])!
	}
	os.write_file(os.join_path(work, 'alpine-x11-legacy-glx.json'), apkprovenance.record(arch,
		alpine_mirror, selection, archives)!)!
	for name in downloaded {
		os.rename(os.join_path(archives, name), os.join_path(cache, name))!
	}
}

fn main() {
	if os.args.len != 5 {
		eprintln('usage: prepare-legacy-glx-alpine ARCH MAIN_REPOSITORY DOWNLOADS PRIVATE_WORKSPACE')
		exit(2)
	}
	prepare(os.args[1], os.args[2].trim_right('/'), os.args[3], os.args[4]) or {
		eprintln('prepare-legacy-glx-alpine: ${err}')
		exit(1)
	}
}
