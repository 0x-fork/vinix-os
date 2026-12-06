// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module hosttest

import crypto.sha256
import os

pub struct EthernetUnit {
pub:
	path        string
	module_name string
}

pub struct EthernetAudit {
pub:
	driver string
	units  []EthernetUnit
	files  []string
	config []string
}

// Kbuild generates these forwarders on x86 when the architecture supplies no
// override. They let the audit reach LinuxKPI types through upstream headers.
fn generate_network_headers(linux string, include string) ! {
	os.mkdir_all(include + '/asm')!
	for directory, headers in {
		'include/asm-generic':      ['local64.h']
		'include/uapi/asm-generic': ['ipcbuf.h', 'msgbuf.h', 'poll.h', 'sembuf.h', 'shmbuf.h',
			'socket.h', 'sockios.h']
	} {
		kbuild := (os.read_file(linux + '/' + directory + '/Kbuild')!).split_into_lines()
		for name in headers {
			if os.is_file(linux + '/arch/x86/include/uapi/asm/' + name)
				|| os.is_file(linux + '/arch/x86/include/asm/' + name) {
				continue
			}
			if 'mandatory-y += ${name}' !in kbuild {
				return error('Pinned x86 Kbuild selection changed for ${name}')
			}
			os.write_file(include + '/asm/' + name, '#include <asm-generic/${name}>\n')!
		}
	}
}

// Compile unchanged upstream C units and retain the inputs and diagnostics.
// An object file alone does not show that the kernel provides its imports.
pub fn audit_ethernet(audit EthernetAudit) !int {
	pin := upstream_pin()!
	release := 'linux-' + pin['version']!.str()
	linux := resolve_path(env_default('LINUXKPI_SOURCE_DIR', os.join_path(upstream_default(), release)))!
	archive := os.join_path(os.dir(linux), release + '.tar.xz')
	if file_digest(archive)! != pin['sha256']!.str() {
		return error('Linux archive differs from upstream.json')
	}
	verify_upstream(linux, pin)!
	state := work_dir('', 'vinix-${audit.driver}-audit-')!
	println('Retaining compiler inputs and logs in ${state}')
	run(['git', '-C', root(), 'rev-parse', 'HEAD'], os.join_path(state, 'revision.log'))!
	prefix := release + '/'
	// The i915 source selection excludes these headers. sk_buff pulls them in.
	files := [...audit.units.map(it.path), ...audit.files, 'include/uapi/linux/netfilter.h',
		'include/uapi/linux/netfilter/nf_conntrack_common.h']
	members := archive_members(archive, files.map(prefix + it))!
	for file in files {
		bytes := members[prefix + file] or { return error('Missing upstream file ${file}') }
		path := os.join_path(state, file)
		os.mkdir_all(os.dir(path))!
		os.write_file_array(path, bytes)!
	}

	include := os.join_path(state, 'include')
	kernel := os.join_path(root(), 'kernel')
	audit_headers_from_source(include, linux)!
	generate_network_headers(linux, include)!
	compiler_text := env_default('CC', 'clang')
	compiler := shell_split(compiler_text)!
	run([...compiler, '--version'], os.join_path(state, 'compiler.log'))!
	flags := ['--target=x86_64-unknown-none', '-std=gnu11', '-ffreestanding', '-fwrapv', '-nostdinc',
		'-Werror=implicit-function-declaration', '-D__KERNEL__', '-DCONFIG_PCI=1', '-DCONFIG_NET=1',
		...audit.config.map('-D${it}=1'), '-include', 'linux/kconfig.h', '-include',
		linux + '/include/linux/compiler_types.h', '-isystem', kernel + '/freestnd-c-hdrs', '-I',
		include, '-I', kernel + '/linuxkpi/include', '-I', kernel + '/c', '-I', linux + '/include',
		'-I', linux + '/include/uapi', '-I', linux + '/arch/x86/include', '-I',
		linux + '/arch/x86/include/uapi']
	bounds := os.join_path(include, 'generated/bounds.h')
	generate_bounds(linux, archive, bounds, bounds + '.d', bounds + '.json', compiler_text, flags)!
	mut compiled := 0
	for unit in audit.units {
		name := os.file_name(unit.path).all_before_last('.')
		module_file := os.dir(unit.path) + '/' + unit.module_name
		log := os.join_path(state, name + '.log')
		result := capture([...compiler, ...flags, '-I', os.join_path(state, os.dir(unit.path)),
			'-DKBUILD_BASENAME="${name}"', '-DKBUILD_MODNAME="${unit.module_name}"',
			'-D__KBUILD_MODNAME=kmod_${unit.module_name}', '-DKBUILD_MODFILE="${module_file}"',
			'-c', os.join_path(state, unit.path), '-o', os.join_path(state, name + '.o')], log, 120,
			os.environ())!
		if result.code == 0 {
			compiled++
			println('PASS ${unit.path}')
		} else {
			diagnostic := result.stderr.split_into_lines().filter(it.contains('error:'))
			println('FAIL ${unit.path}: ${diagnostic[0] or { 'see ${log}' }}')
		}
	}
	for file in files {
		if file_digest(os.join_path(state, file))! != sha256.hexhash(members[prefix + file]!.bytestr()) {
			return error('Upstream driver changed during compilation: ${file}')
		}
	}
	println('Compiled ${compiled}/${audit.units.len} unchanged ${release} ${audit.driver} units against Vinix LinuxKPI')
	return if compiled == audit.units.len { 0 } else { 1 }
}
