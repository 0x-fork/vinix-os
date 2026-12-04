// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import alpinecore
import apkprovenance
import os
import sourcecommand

fn C.mkdtemp(&char) &char

// Preserve the curated set and order used by both desktop builds. The base
// userland supplies musl. These packages supply CPython and the libraries
// loaded by its standard extension modules.
const python_packages = ['python3', 'python3-pyc', 'libffi', 'libbz2', 'libcrypto3', 'libssl3',
	'expat', 'xz-libs', 'zlib', 'sqlite-libs', 'readline', 'ncurses-libs', 'ncurses-terminfo-base',
	'mpdecimal', 'gdbm']

struct Runtime {
	architecture string
	build_arch    string
	key_id        string
	key_sha256    string
}

fn runtime_for(architecture string) !Runtime {
	return match architecture {
		'aarch64' { Runtime{'aarch64', 'aarch64', '616ae350',
			'd11f6b21c61b4274e182eb888883a8ba8acdbf820dcc7a6d82a7d9fc2fd2836d'} }
		'x86_64' { Runtime{'x86_64', 'amd64', '6165ee59',
			'207e4696d3c05f7cb05966aee557307151f1f00217af4143c1bcaf33b8df733f'} }
		else { return error('unsupported VINIX_ARCH: ${architecture}') }
	}
}

fn run_tool(args []string) ! {
	result := sourcecommand.capture(args, os.environ(), 300, 128 * 1024, unsafe { nil })!
	if result.status != 0 {
		return error_with_code('${os.file_name(args[0])}: ${result.stderr.trim_space()}', result.status)
	}
	print(result.stdout)
}

fn snapshot_download(cache string, destination string, url string) ! {
	stored := os.join_path(cache, os.file_name(destination))
	if metadata := os.lstat(stored) {
		if metadata.get_filetype() != .regular {
			return error('cached Alpine input is not a regular file: ${stored}')
		}
		os.cp(stored, destination)!
	} else {
		if err.code() != C.ENOENT { return err }
		println('  downloading ${os.file_name(destination)}')
		run_tool(['curl', '-fsSL', '--retry', '3', '-o', destination, url])!
	}
}

fn materialize_file_links(staging string, directory string) ! {
	for name in os.ls(directory)! {
		path := os.join_path(directory, name)
		match os.lstat(path)!.get_filetype() {
			.directory { materialize_file_links(staging, path)! }
			.symbolic_link {
				target := os.readlink(path)!
				candidate := if target.starts_with('/') { staging + target } else { '${os.dir(path)}/${target}' }
				resolved := os.real_path(candidate)
				if resolved.starts_with(staging + '/') && os.is_file(resolved) {
					os.rm(path)!
					// Retain the file's permissions, including executable aliases.
					run_tool(['cp', '-p', resolved, path])!
				}
			}
			else {}
		}
	}
}

fn stage_python(runtime Runtime, root string, work string, cache string, mirror string) ! {
	key := '${root}/build-support/alpine-keys/alpine-devel@lists.alpinelinux.org-${runtime.key_id}.rsa.pub'
	arch := runtime.architecture
	mut available := []alpinecore.Package{}
	for repository in ['main', 'community'] {
		index := '${work}/${repository}_APKINDEX.tar.gz'
		snapshot_download(cache, index, '${mirror}/${repository}/${arch}/APKINDEX.tar.gz')!
		content := apkprovenance.read_signed_index(index, key, runtime.key_sha256)!
		available << alpinecore.parse_text(content, repository)!
	}
	selected := alpinecore.select_exact(available, python_packages)!
	archives := work + '/archives'
	os.mkdir(archives)!
	mut files := []string{cap: selected.len}
	mut identities := ''
	mut manifest := ''
	for package in selected {
		name := '${package.name}-${package.version}.apk'
		identities += apkprovenance.signed_package_row(package.repository, name, package.archive_identity)!
		manifest += '${package.repository}\t${name}\n'
		files << name
		snapshot_download(cache, '${archives}/${name}', '${mirror}/${package.repository}/${arch}/${name}')!
	}
	selection := work + '/resolved-packages.txt'
	selected_identities := work + '/packages-with-identities'
	os.write_file(selection, manifest)!
	os.write_file(selected_identities, identities)!
	payloads := work + '/payloads'
	verified := apkprovenance.verify_packages(arch, selected_identities, archives, payloads, key,
		runtime.key_sha256)!
	println('verified ${verified} selected Alpine packages')

	staging := work + '/staging'
	os.mkdir(staging)!
	for name in files {
		println('  extracting ${name}')
		run_tool(['tar', 'xzf', '${payloads}/${name}.tar.gz', '-C', staging])!
	}
	materialize_file_links(staging, staging)!
	if !os.is_executable(staging + '/usr/bin/python3') {
		return error('missing staged Python interpreter')
	}
	run_tool(['${root}/build-support/python-smoke', '--arch', arch, '--output',
		staging + '/root/python3-smoke'])!
	receipt := staging + apkprovenance.python_receipt_path
	os.mkdir_all(os.dir(receipt))!
	os.write_file(receipt, apkprovenance.record(arch, mirror, selection, archives)!)!
	os.chmod(receipt, 0o644)!
}

fn stage() ! {
	if os.args.len != 1 { return error('usage: set VINIX_ARCH and run the Python layer builder without arguments') }
	runtime := runtime_for(os.getenv_opt('VINIX_ARCH') or { 'aarch64' })!
	root := os.real_path(os.dir(@FILE) + '/..')
	configured := os.getenv_opt('VINIX_PYTHON_BUILD_DIR') or { '${root}/build-${runtime.build_arch}-python' }
	os.mkdir_all(configured)!
	build := os.real_path(configured)
	cache := build + '/downloads'
	os.mkdir_all(cache)!
	mirror := (os.getenv_opt('ALPINE_MIRROR') or { 'https://dl-cdn.alpinelinux.org/alpine/v3.21' }).trim_right('/')
	mut template := (build + '/.alpine-python.XXXXXX').bytes()
	template << u8(0)
	created := C.mkdtemp(unsafe { &char(template.data) })
	if isnil(created) { return os.error_posix() }
	work := unsafe { cstring_to_vstring(created) }
	mut retain_work := false
	defer {
		if !retain_work { os.rmdir_all(work) or { eprintln('could not remove Python staging workspace: ${err}') } }
	}
	println('=== staging python3 for ${runtime.architecture} ===')
	stage_python(runtime, root, work, cache, mirror)!
	run_tool(['${root}/build-support/run-v-tool.sh', '${root}/build-support/publish-alpine-layer.v',
		'python', build, work]) or {
		// The publisher retains previous files here if it cannot roll back.
		retain_work = err.code() == 75
		return err
	}
	println('staged: ${build}/staging')
	println('manifest: ${build}/resolved-packages.txt')
}

fn main() {
	stage() or {
		eprintln('stage-python-alpine: ${err}')
		exit(if err.code() == 75 { 75 } else { 1 })
	}
}
