// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import alpinecore
import apkprovenance
import os
import sourcecommand

const native_packages = ['qemu-x86_64', 'qemu-i386', 'samba-winbind-clients']
// Wine loads GnuTLS for bcrypt and opens the Composite and Xinerama X11
// clients dynamically. Mesa provides guest-architecture DRI drivers even
// though the X server and compositor run natively.
const wine_libraries = ['busybox', 'font-liberation', 'gnutls', 'libxcomposite', 'libxinerama',
	'mesa-dri-gallium', 'wine']

struct Runtime {
	architecture string
	selection    string
	root         string
	key_id       string
	key_sha256   string
	packages     []string
}

fn run_tool(args []string) ! {
	result := sourcecommand.capture(args, os.environ(), 300, 128 * 1024, unsafe { nil })!
	if result.status != 0 { return error('${args[0]} exited with status ${result.status}: ${result.stderr.trim_space()}') }
}

fn snapshot_download(cache string, destination string, url string) ! {
	stored := os.join_path(cache, os.file_name(destination))
	if os.exists(stored) || os.is_link(stored) {
		if !os.is_file(stored) { return error('cached Alpine input is not a regular file: ${stored}') }
		os.cp(stored, destination)!
		return
	}
	println('  downloading ${os.file_name(destination)}')
	run_tool(['curl', '-fsSL', '--retry', '3', '-o', destination, url])!
}

fn prepare_runtime(runtime Runtime, workspace string, cache string, mirror string) ![]alpinecore.Package {
	arch := runtime.architecture
	key := '${os.dir(@FILE)}/alpine-keys/alpine-devel@lists.alpinelinux.org-${runtime.key_id}.rsa.pub'
	mut index := []alpinecore.Package{}
	for repository in ['main', 'community'] {
		archive := '${workspace}/indexes/${arch}_${repository}_APKINDEX.tar.gz'
		snapshot_download(cache, archive, '${mirror}/${repository}/${arch}/APKINDEX.tar.gz')!
		content := apkprovenance.read_signed_index(archive, key, runtime.key_sha256)!
		index << alpinecore.parse_text(content, repository)!
	}
	selected := alpinecore.resolve(index, runtime.packages)!
	mut known := ''
	mut selection := ''
	for package in selected {
		filename := '${package.name}-${package.version}.apk'
		known += apkprovenance.signed_package_row(package.repository, filename,
			package.archive_identity)!
		selection += '${package.repository}\t${filename}\n'
	}
	identities := '${workspace}/${arch}-package-identities'
	os.write_file(identities, known)!
	os.write_file('${workspace}/${runtime.selection}', selection)!
	for package in selected {
		filename := '${package.name}-${package.version}.apk'
		snapshot_download(cache, '${workspace}/archives/${arch}_${filename}',
			'${mirror}/${package.repository}/${arch}/${filename}')!
	}
	verified := apkprovenance.verify_packages(arch, identities, '${workspace}/archives',
		'${workspace}/payloads/${arch}', key, runtime.key_sha256, arch_prefixed_cache: true)!
	println('verified ${verified} selected Alpine packages for ${arch}')
	return selected
}

fn stage(workspace string, cache string, mirror string, with_wine bool, host_arch string) ! {
	staging := '${workspace}/staging'
	// Preserve the package requests and order used by the existing Wine variants.
	guest_packages := if with_wine { ['busybox', 'font-carlito', ...wine_libraries[1..]] } else { ['busybox'] }
	host_key, host_key_sha := if host_arch == 'aarch64' {
		'616ae350', 'd11f6b21c61b4274e182eb888883a8ba8acdbf820dcc7a6d82a7d9fc2fd2836d'
	} else {
		'6165ee59', '207e4696d3c05f7cb05966aee557307151f1f00217af4143c1bcaf33b8df733f'
	}
	mut runtimes := [
		Runtime{host_arch, 'native-packages', staging, host_key, host_key_sha, if with_wine {
			native_packages
		} else {
			native_packages[..2]
		}},
	]
	if host_arch == 'aarch64' {
		runtimes << Runtime{'x86_64', 'guest-packages', '${staging}/usr/libexec/vinix-x86_64/root',
			'6165ee59', '207e4696d3c05f7cb05966aee557307151f1f00217af4143c1bcaf33b8df733f', guest_packages}
	} else {
		os.write_file('${workspace}/guest-packages', '')!
	}
	if with_wine {
		runtimes << Runtime{'x86', 'guest32-packages', '${staging}/usr/libexec/vinix-i386/root', '61666e3f',
			'128d34d4aec39b0daedea8163cd8dc24dff36fd3d848630ab97eeb1d3084bbb3', wine_libraries}
	}
	for directory in ['archives', 'indexes', 'payloads'] {
		os.mkdir('${workspace}/${directory}')!
	}
	mut selected := [][]alpinecore.Package{cap: runtimes.len}
	for runtime in runtimes {
		selected << prepare_runtime(runtime, workspace, cache, mirror)!
	}
	// No selected payload reaches a staging tree until every runtime verifies.
	for index, runtime in runtimes {
		for package in selected[index] {
			filename := '${package.name}-${package.version}.apk'
			println('  extracting ${runtime.architecture}/${filename}')
			run_tool(['tar', 'xzf', '${workspace}/payloads/${runtime.architecture}/${filename}.tar.gz',
				'-C', runtime.root])!
		}
	}

	mut translators := []string{cap: 2}
	for package in selected[0] {
		if package.name in native_packages[..2] {
			translators << '${package.repository}\t${package.name}-${package.version}.apk'
		}
	}
	if translators.len != 2 || !os.is_executable('${staging}/usr/bin/qemu-x86_64')
		|| !os.is_executable('${staging}/usr/bin/qemu-i386') {
		return error('missing staged Alpine QEMU translator packages or executables')
	}
	selection := '${workspace}/translator-packages'
	os.write_file(selection, translators.join('\n') + '\n')!
	receipt := staging + apkprovenance.qemu_user_receipt_path
	os.mkdir_all(os.dir(receipt))!
	os.write_file(receipt, apkprovenance.record(host_arch, mirror, selection, '${workspace}/archives',
		arch_prefixed_cache: true)!)!
	os.chmod(receipt, 0o644)!
}

fn main() {
	if os.args.len != 6 || os.args[4] !in ['0', '1'] || os.args[5] !in ['aarch64', 'x86_64']
		|| (os.args[4] == '1' && os.args[5] != 'aarch64') {
		eprintln('usage: stage-qemu-user-alpine PRIVATE_WORKSPACE DOWNLOAD_CACHE ALPINE_MIRROR WITH_WINE HOST_ARCH')
		exit(2)
	}
	stage(os.args[1], os.args[2], os.args[3].trim_right('/'), os.args[4] == '1', os.args[5]) or {
		eprintln('stage-qemu-user-alpine: ${err}')
		exit(1)
	}
}
