// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import alpinecore
import apkprovenance
import os
import sourcecommand

fn C.mkdtemp(&char) &char

const architecture = 'aarch64'
const alpine_key_sha256 = 'd11f6b21c61b4274e182eb888883a8ba8acdbf820dcc7a6d82a7d9fc2fd2836d'
// SwiftShader provides the CPU Vulkan device ANGLE uses when the guest has no GPU driver.
const chromium_roots = ['chromium', 'chromium-swiftshader', 'ca-certificates', 'font-dejavu',
	'adwaita-icon-theme']

fn run_tool(args []string) ! {
	result := sourcecommand.capture(args, os.environ(), 300, 128 * 1024, unsafe { nil })!
	if result.status != 0 {
		return error_with_code('${os.file_name(args[0])}: ${result.stderr.trim_space()}', result.status)
	}
	print(result.stdout)
}

fn copy_cached(source string, destination string) !bool {
	info := os.lstat(source) or {
		if err.code() == C.ENOENT { return false }
		return err
	}
	if info.get_filetype() != .regular {
		return error('cached Alpine input is not a regular file: ${source}')
	}
	os.cp(source, destination)!
	return true
}

fn repository_packages(repository string, indexes string, downloads string, mirror string,
	branch_key string, key string) ![]alpinecore.Package {
	name := '${branch_key}_${repository}_APKINDEX'
	destination := '${indexes}/${name}.tar.gz'
	if copy_cached('${downloads}/${name}.tar.gz', destination)! {
		return alpinecore.parse_text(apkprovenance.read_signed_index(destination, key, alpine_key_sha256)!,
			repository)
	}
	// Earlier builds stored a shared signed archive and a branch-specific
	// unpacked index. Migrate only a matching authenticated pair.
	legacy := '${downloads}/${name}'
	if os.is_file(legacy) && copy_cached('${downloads}/${repository}_APKINDEX.tar.gz', destination)! {
		content := apkprovenance.read_signed_index(destination, key, alpine_key_sha256)!
		if os.file_size(legacy) == u64(content.len) && os.read_file(legacy)! == content {
			return alpinecore.parse_text(content, repository)
		}
	}
	println('  fetching ${repository} signed index')
	run_tool(['curl', '-fsSL', '--retry', '3', '-o', destination,
		'${mirror}/${repository}/${architecture}/APKINDEX.tar.gz'])!
	return alpinecore.parse_text(apkprovenance.read_signed_index(destination, key, alpine_key_sha256)!,
		repository)
}

fn materialize_file_links(staging string, directory string) ! {
	for name in os.ls(directory)! {
		path := os.join_path(directory, name)
		match os.lstat(path)!.get_filetype() {
			.directory { materialize_file_links(staging, path)! }
			.symbolic_link {
				target := os.readlink(path)!
				candidate := if target.starts_with('/') {
					staging + target
				} else {
					'${directory}/${target}'
				}
				resolved := os.real_path(candidate)
				// The guest loader uses O_NOFOLLOW. Keep library aliases as
				// hard links within the authenticated staged payload.
				if resolved.starts_with(staging + '/') && os.is_file(resolved) {
					os.rm(path)!
					os.link(resolved, path)!
				}
			}
			else {}
		}
	}
}

fn install_asset(staging string, source string, relative string, mode int) ! {
	destination := '${staging}/${relative}'
	parent := os.dir(destination)
	if !os.real_path(parent).starts_with(staging + '/') {
		return error('Chromium asset directory escapes the staging root: ${relative}')
	}
	os.mkdir_all(parent)!
	if _ := os.lstat(destination) {
		os.rm(destination)!
	} else {
		if err.code() != C.ENOENT { return err }
	}
	os.cp(source, destination)!
	os.chmod(destination, mode)!
}

fn setting(name string, fallback string) string {
	value := os.getenv(name)
	return if value == '' { fallback } else { value }
}

fn stage_chromium(root string, work string, downloads string, mirror string, branch_key string) ! {
	key := '${root}/build-support/alpine-keys/alpine-devel@lists.alpinelinux.org-616ae350.rsa.pub'
	indexes := work + '/indexes'
	archives := work + '/archives'
	os.mkdir(indexes)!
	os.mkdir(archives)!
	mut available := repository_packages('main', indexes, downloads, mirror, branch_key, key)!
	available << repository_packages('community', indexes, downloads, mirror, branch_key, key)!
	packages := alpinecore.resolve(available, chromium_roots)!
	mut manifest := ''
	mut identities := ''
	mut files := []string{cap: packages.len}
	for package in packages {
		filename := '${package.name}-${package.version}.apk'
		identities += apkprovenance.signed_package_row(package.repository, filename, package.archive_identity)!
		manifest += '${package.repository}\t${filename}\n'
		files << filename
		destination := '${archives}/${filename}'
		if !copy_cached('${downloads}/${filename}', destination)! {
			println('  downloading ${filename}')
			run_tool(['curl', '-fsSL', '--retry', '3', '-o', destination,
				'${mirror}/${package.repository}/${architecture}/${filename}'])!
		}
	}
	selection := work + '/packages'
	signed_selection := work + '/packages-with-identities'
	os.write_file(selection, manifest)!
	os.write_file(signed_selection, identities)!
	payloads := work + '/payloads'
	count := apkprovenance.verify_packages(architecture, signed_selection, archives, payloads, key,
		alpine_key_sha256)!
	println('verified ${count} selected Alpine packages')

	staging := work + '/staging'
	os.mkdir(staging)!
	for filename in files {
		println('  extracting ${filename}')
		run_tool(['tar', 'xzf', '${payloads}/${filename}.tar.gz', '-C', staging])!
	}
	materialize_file_links(staging, staging)!
	install_asset(staging, '${root}/build-support/chromium/run-chromium', 'usr/bin/run-chromium', 0o755)!
	smoke := '${root}/tests/browsers/chromium-smoke.html'
	install_asset(staging, smoke, 'usr/share/vinix/chromium-smoke.html', 0o644)!
	install_asset(staging, smoke, 'root/chromium-smoke.html', 0o644)!
	install_asset(staging, '${root}/build-support/chromium/policies.json',
		'etc/chromium/policies/managed/vinix.json', 0o644)!
	if !os.is_executable('${staging}/usr/lib/chromium/chrome') {
		return error('the staged package has no Chromium application binary')
	}
	if !os.exists('${staging}/usr/bin/chromium') && !os.exists('${staging}/usr/bin/chromium-browser') {
		return error('the staged package has no Chromium launcher')
	}
	receipt := staging + apkprovenance.chromium_receipt_path
	os.mkdir_all(os.dir(receipt))!
	os.write_file(receipt, apkprovenance.record(architecture, mirror, selection, archives)!)!
	os.chmod(receipt, 0o644)!
}

fn stage() ! {
	if os.args.len != 1 { return error('usage: run the Chromium layer builder without arguments') }
	root := os.real_path(os.dir(@FILE) + '/..')
	configured := setting('VINIX_CHROMIUM_BUILD_DIR', '${root}/build-aarch64-chromium')
	os.mkdir_all(configured)!
	build := os.real_path(configured)
	downloads := build + '/downloads'
	os.mkdir_all(downloads)!
	branch := setting('ALPINE_BRANCH', 'v3.21')
	branch_key := branch.replace('/', '_').replace(':', '_')
	mirror := setting('ALPINE_MIRROR', 'https://dl-cdn.alpinelinux.org/alpine').trim_right('/')
	mut template := (build + '/.alpine-chromium.XXXXXX').bytes()
	template << u8(0)
	created := C.mkdtemp(unsafe { &char(template.data) })
	if isnil(created) { return os.error_posix() }
	work := unsafe { cstring_to_vstring(created) }
	mut retain_work := false
	defer {
		if !retain_work {
			os.rmdir_all(work) or { eprintln('could not remove Chromium staging workspace: ${err}') }
		}
	}
	println('=== staging Chromium for Vinix/${architecture} (${branch}) ===')
	stage_chromium(root, work, downloads, '${mirror}/${branch}', branch_key)!
	run_tool(['${root}/build-support/run-v-tool.sh', '${root}/build-support/publish-alpine-layer.v',
		'chromium', build, work]) or {
		retain_work = err.code() == 75
		return err
	}
	println('manifest: ${build}/packages')
	println('launcher: /usr/bin/run-chromium')
}

fn main() {
	stage() or {
		eprintln('stage-chromium-alpine: ${err}')
		exit(if err.code() == 75 { 75 } else { 1 })
	}
}
