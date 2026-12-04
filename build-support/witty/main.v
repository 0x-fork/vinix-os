// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import crypto.sha256
import os

fn main() {
	if os.file_name(os.args[0]) in ['vinix-witty-cc', 'vinix-witty-cxx'] {
		cross_compile() or {
			eprintln(err)
			exit(1)
		}
		return
	}
	stage() or {
		eprintln('Witty: ${err}')
		exit(1)
	}
}

fn run(args []string) !string {
	result := os.exec(args)
	if result.exit_code != 0 { return error('${args[0]} failed: ${result.output}') }
	return result.output.trim_space()
}

fn cross_compile() ! {
	clang := os.getenv('VINIX_WITTY_CLANG')
	driver := if os.file_name(os.args[0]) == 'vinix-witty-cxx' {
		os.join_path(os.dir(clang), 'clang++')
	} else {
		clang
	}
	arch := os.getenv('VINIX_WITTY_ARCH')
	sdk := os.getenv('VINIX_WITTY_SYSROOT')
	gcc := os.getenv('VINIX_WITTY_GCC')
	args := [driver, '--target=${arch}-linux-musl', '--sysroot=${sdk}', '--gcc-install-dir=${gcc}',
		'-fuse-ld=lld']
	result := os.exec([...args, ...os.args[1..]])
	print(result.output)
	if result.exit_code != 0 { return error('target Clang exited with status ${result.exit_code}') }
}

fn witty_source(vinix string) !string {
	if source := os.getenv_opt('VINIX_WITTY_SOURCE') {
		return os.real_path(source)
	}
	for source in [os.join_path(vinix, '..', 'witty'), os.join_path(vinix, 'third_party', 'witty'),
		os.join_path(os.home_dir(), 'code', 'witty')] {
		if os.is_file(os.join_path(source, 'tools', 'build', 'main.v')) {
			return os.real_path(source)
		}
	}
	return error('set VINIX_WITTY_SOURCE to the Witty checkout')
}

fn static_elf(readelf string, path string, arch string) ! {
	headers := run([readelf, '-W', '-h', '-l', '-d', path])!
	machine := if arch == 'aarch64' { 'AArch64' } else { 'Advanced Micro Devices X86-64' }
	if !headers.contains('ELF64') || !headers.contains(machine)
		|| headers.contains('INTERP') || headers.contains('NEEDED') {
		return error('${path} must be a static ${arch} ELF executable')
	}
}

fn stage() ! {
	if os.args.len != 7 || os.args[1] !in ['aarch64', 'x86_64'] {
		return error('usage: stage-witty ARCH CLANG SYSROOT GCC_LIB CACHE STAGING')
	}
	arch, clang, sysroot, gcc, cache, staging := os.args[1], os.args[2], os.args[3], os.args[4], os.args[5], os.args[6]
	readelf := os.join_path(os.dir(clang), 'llvm-readelf')
	binary_override := os.getenv('VINIX_WITTY_${arch.to_upper()}_BINARY')
	vinix := os.real_path(os.join_path(os.dir(@FILE), '../..'))
	package := if binary_override == '' {
		build(arch, clang, sysroot, gcc, cache, vinix, readelf)!
	} else {
		os.dir(os.dir(os.real_path(binary_override)))
	}
	binary := if binary_override != '' {
		os.real_path(binary_override)
	} else {
		os.join_path(package, 'bin', 'witty')
	}
	static_elf(readelf, binary, arch)!
	dir := os.join_path(staging, 'usr', 'bin')
	os.mkdir_all(dir)!
	run(['install', '-m755', binary, os.join_path(dir, 'witty')])!
	stage_resources(package, staging)!
	println('    Staged Witty for ${arch}')
}

fn stage_resources(package string, staging string) ! {
	share := os.join_path(staging, 'usr', 'share')
	resources := os.join_path(package, 'share', 'witty')
	terminfo := os.join_path(package, 'share', 'terminfo')
	if os.is_dir(resources) {
		installed := os.join_path(share, 'witty')
		if os.is_dir(installed) { os.rmdir_all(installed)! }
		os.mkdir_all(share)!
		run(['cp', '-R', resources, share])!
	}
	// macOS tic writes hex buckets. Witty in the guest detects letter buckets.
	for name, hex in {
		'witty':       '77'
		'xterm-witty': '78'
	} {
		letter := name[..1]
		entry := os.join_path(terminfo, letter, name)
		source := if os.is_file(entry) { entry } else { os.join_path(terminfo, hex, name) }
		if os.is_file(source) {
			dest := os.join_path(share, 'terminfo', letter)
			os.mkdir_all(dest)!
			run(['install', '-m644', source, os.join_path(dest, name)])!
		}
	}
}

fn build(arch string, clang string, sysroot string, gcc string, cache string, vinix string, readelf string) !string {
	source := witty_source(vinix)!
	revision := run(['git', '-C', source, 'rev-parse', 'HEAD'])!
	compiler := os.getenv('VINIX_WITTY_V')
	patches := ['physical-keys.patch', 'desktop-shell.patch', 'managed-heap.patch'].map(
		os.join_path(os.dir(@FILE), it))
	compiler_patch := os.join_path(os.dir(@FILE), 'v-cross-gc.patch')
	mut inputs := [arch, revision, clang, run([clang, '--version'])!, sysroot, gcc, compiler]
	for path in [@FILE, ...patches, compiler_patch, os.join_path(vinix, 'desktop/tools/ui2_vinix_backend.v'),
		os.join_path(sysroot, 'usr/lib/libc.a'), os.join_path(sysroot, 'usr/lib/libstdc++.a')] {
		inputs << sha256.hexhash(os.read_file(path)!)
	}
	if compiler != '' { inputs << sha256.hexhash(os.read_file(compiler)!) }
	key := sha256.hexhash(inputs.join('\n'))
	os.mkdir_all(cache)!
	package := os.join_path(cache, 'witty-' + key)
	binary := os.join_path(package, 'bin', 'witty')
	if os.is_file(binary) { return package }
	work := run(['mktemp', '-d', os.join_path(cache, 'build.XXXXXX')])!
	defer { os.rmdir_all(work) or {} }
	checkout := os.join_path(work, 'source')
	run(['git', 'clone', '-q', '--shared', '--no-checkout', source, checkout])!
	run(['git', '-C', checkout, 'checkout', '-q', '--detach', revision])!
	run(['git', '-C', checkout, 'apply', ...patches])!
	v := if compiler != '' {
		os.real_path(compiler)
	} else {
		build_compiler(checkout, work, compiler_patch)!
	}
	cc := os.join_path(work, 'vinix-witty-cc')
	cxx := os.join_path(work, 'vinix-witty-cxx')
	for wrapper in [cc, cxx] {
		os.cp(os.executable(), wrapper)!
		os.chmod(wrapper, 0o755)!
	}
	out := os.join_path(work, 'output')
	run(['env', '-u', 'VEXE', '-u', 'VFLAGS', '-u', 'CFLAGS', '-u', 'CPPFLAGS', '-u', 'LDFLAGS',
		'VINIX_WITTY_ARCH=${arch}', 'VINIX_WITTY_CLANG=${clang}', 'VINIX_WITTY_SYSROOT=${sysroot}',
		'VINIX_WITTY_GCC=${gcc}', 'WITTY_VINIX_SOURCE=${vinix}', 'WITTY_VINIX_CC=${cc}',
		'WITTY_VINIX_CXX=${cxx}', 'WITTY_VINIX_AR=${os.dir(clang)}/llvm-ar',
		'WITTY_VINIX_STRIP=${os.dir(clang)}/llvm-strip', 'READELF=${readelf}', 'make', '-C', checkout,
		'vinix', 'V=${v}', 'VINIX_TARGET=${arch}-vinix', 'VINIX_PREFIX=${out}'])!
	built := os.join_path(out, 'bin', 'witty')
	static_elf(readelf, built, arch)!
	os.rename_dir(out, package) or {
		// Concurrent builders can publish the same package. Keep the first one.
		if !os.is_file(binary) { return err }
	}
	return package
}

fn build_compiler(checkout string, work string, compiler_patch string) !string {
	root := os.join_path(work, 'v')
	platform := if os.user_os() == 'macos' { 'macOS' } else { 'Linux' }
	run(['git', 'clone', '--quiet', '--depth', '1', 'https://github.com/vlang/v.git', root])!
	run(['bash', os.join_path(checkout, '.github/scripts/patch-v.sh'), root, platform])!
	run(['git', '-C', root, 'apply', compiler_patch])!
	run(['env', '-u', 'VEXE', '-u', 'VFLAGS', 'make', '-C', root, 'CC=clang', 'VFLAGS=-cc clang'])!
	return os.join_path(root, 'v')
}
