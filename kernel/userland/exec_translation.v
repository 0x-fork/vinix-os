// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov

module userland

import elf
import fs
import lib
import proc

// What follows the first `prefix` bytes of an environment entry, as a view
// into it: nothing to free, and good only for as long as the entry is.
fn env_value(entry string, prefix int) string {
	return unsafe { tos(entry.str + prefix, entry.len - prefix) }
}

// Whether `entry` is `name` followed by `value`, without building that.
fn env_entry_is(entry string, name string, value string) bool {
	return entry.len == name.len + value.len && entry.starts_with(name)
		&& entry.ends_with(value)
}

// QEMU's preload is specific to the translated ABI. A native helper that
// inherits it must start without it.
fn inherits_x86_preload(envp []string) bool {
	for entry in envp {
		if entry.starts_with('LD_PRELOAD=') && entry.len > 'LD_PRELOAD='.len {
			preload := env_value(entry, 'LD_PRELOAD='.len)
			return envp.any(env_entry_is(it, 'VINIX_I386_PRELOAD=', preload)
				|| env_entry_is(it, 'VINIX_X86_64_PRELOAD=', preload))
		}
	}
	return false
}

// The exec path also catches helpers started by the client itself.
@[noinline]
fn start_x86_translator(architecture u16, execve bool, mut image ExecImage, path string,
	argv []string, envp []string, stdin_path string, stdout_path string, stderr_path string,
	handed_on &bool) ?&proc.Process {
	root := fs.process_root(proc.current_thread().process)
	mut translator := '/usr/bin/qemu-x86_64'
	mut guest_root := '/usr/libexec/vinix-x86_64/root'
	mut root_variable := 'VINIX_X86_64_ROOT='
	if architecture == elf.arch_i386 {
		translator = '/usr/bin/qemu-i386'
		guest_root = '/usr/libexec/vinix-i386/root'
		root_variable = 'VINIX_I386_ROOT='
	}
	// Looked up first: past it nothing can fail, and what this exec was
	// handed is handed on or freed below.
	translator_mount := unsafe { &lib.MountContext(C.vinix_stack_alloc(sizeof(lib.MountContext))) }
	translator_target := fs.retain_path_target_and_mount(root, translator, translator_mount)?
	mut translator_transferred := false
	defer { if !translator_transferred { fs.release_path_target(translator_target) } }
	// The environment can name another root, the way the shell launchers
	// let it: Steam runs in a glibc tree whose loader knows where its
	// libraries are. The default musl roots are told through
	// LD_LIBRARY_PATH. The values are views into envp's strings.
	mut own_root := false
	mut has_library_path := false
	mut library_path := ''
	mut i386_preload := ''
	mut x86_64_preload := ''
	for environment_entry in envp {
		if environment_entry.starts_with(root_variable)
			&& environment_entry.len > root_variable.len {
			guest_root = env_value(environment_entry, root_variable.len)
			own_root = true
		} else if environment_entry.starts_with('LD_LIBRARY_PATH=') {
			has_library_path = true
			library_path = env_value(environment_entry, 'LD_LIBRARY_PATH='.len)
		} else if environment_entry.starts_with('VINIX_I386_PRELOAD=') {
			i386_preload = env_value(environment_entry, 'VINIX_I386_PRELOAD='.len)
		} else if environment_entry.starts_with('VINIX_X86_64_PRELOAD=') {
			x86_64_preload = env_value(environment_entry, 'VINIX_X86_64_PRELOAD='.len)
		}
	}
	multiarch_root := own_root && envp.contains('VINIX_X86_MULTIARCH=1')
	guest_preload := if architecture == elf.arch_i386 { i386_preload } else { x86_64_preload }

	// Room for every option below, then the program's arguments. Clone
	// borrowed arguments and environment views; transfer newly built
	// strings to the lists. Each list owns everything its deep free releases.
	if !grow_exec_scratch((exec_strings_size(argv) + exec_strings_size(envp)) * 8 + u64(argv.len + envp.len) * 256 + 16384) {
		return none
	}
	mut translated_argv := []string{cap: argv.len + 24} @[freed]
	translated_argv.flags |= .noslices
	translated_argv << translator
	if architecture == elf.arch_x86_64 {
		translated_argv << '-B'
		translated_argv << '0x100000000'
	}
	translated_argv << '-L'
	translated_argv << guest_root.clone()
	if multiarch_root {
		// QEMU's -E edits the emulated process's environment without
		// making the native translator load x86 libraries. A
		// multiarch root has both word sizes, so choose the right one
		// before the application or glibc can find native Vinix libs.
		mut multiarch := 'x86_64-linux-gnu'
		if architecture == elf.arch_i386 {
			multiarch = 'i386-linux-gnu'
		}
		mut library_text := unsafe { &lib.Text(C.vinix_stack_alloc(sizeof(lib.Text))) }
		unsafe { *library_text = lib.new_text(256) }
		library_text.add('LD_LIBRARY_PATH=')
		library_text.add(guest_root)
		library_text.add('/usr/lib/')
		library_text.add(multiarch)
		library_text.add_byte(`:`)
		library_text.add(guest_root)
		library_text.add('/lib/')
		library_text.add(multiarch)
		if library_path != '' {
			library_text.add_byte(`:`)
			library_text.add(library_path)
		}
		translated_argv << '-E'
		library_text_result := lib.finish_text(*library_text)
		translated_argv << library_text_result
		// Mesa opens DRI drivers itself rather than through the ELF loader.
		// Give the guest the driver directory of its own word size, or an
		// inherited native path can make it dlopen a native driver.
		mut drivers_text := unsafe { &lib.Text(C.vinix_stack_alloc(sizeof(lib.Text))) }
		unsafe { *drivers_text = lib.new_text(128) }
		drivers_text.add('LIBGL_DRIVERS_PATH=')
		drivers_text.add(guest_root)
		drivers_text.add('/usr/lib/')
		drivers_text.add(multiarch)
		drivers_text.add('/dri')
		translated_argv << '-E'
		drivers_text_result := lib.finish_text(*drivers_text)
		translated_argv << drivers_text_result
		if guest_preload != '' {
			// Each guest preload must match its word size and must never
			// reach the native translator.
			mut preload_text := unsafe { &lib.Text(C.vinix_stack_alloc(sizeof(lib.Text))) }
			unsafe { *preload_text = lib.new_text(guest_preload.len + 16) }
			preload_text.add('LD_PRELOAD=')
			preload_text.add(guest_preload)
			translated_argv << '-E'
			preload_text_result := lib.finish_text(*preload_text)
			translated_argv << preload_text_result
		}
	}
	// argv[0] is the caller's to choose, as it is for a native program:
	// a multicall binary or a script's `env bash` picks its behaviour by it.
	if argv.len > 0 && argv[0] != path {
		translated_argv << '-0'
		translated_argv << argv[0].clone()
	}
	translated_argv << path.clone()
	for i := 1; i < argv.len; i++ {
		translated_argv << argv[i].clone()
	}

	mut translated_envp := []string{cap: envp.len + 1} @[freed]
	translated_envp.flags |= .noslices
	for environment_entry in envp {
		if multiarch_root && (environment_entry.starts_with('LD_LIBRARY_PATH=')
			|| (guest_preload != '' && environment_entry.starts_with('LD_PRELOAD='))) {
			continue
		}
		translated_envp << environment_entry.clone()
	}
	if !own_root && !has_library_path {
		mut library_text := unsafe { &lib.Text(C.vinix_stack_alloc(sizeof(lib.Text))) }
		unsafe { *library_text = lib.new_text(2 * guest_root.len + 32) }
		library_text.add('LD_LIBRARY_PATH=')
		library_text.add(guest_root)
		library_text.add('/lib:')
		library_text.add(guest_root)
		library_text.add('/usr/lib')
		library_text_result := lib.finish_text(*library_text)
		translated_envp << library_text_result
	}

	if execve {
		// The translator's exec frees both lists. What this exec was
		// handed goes now, and with envp the views into it.
		unsafe {
			*handed_on = true
		}
		free_exec_arguments(path, argv, envp)
		image.release()
		translator_transferred = true
		return load_program_node(true, root, translator_target, translator_mount, translator, translated_argv,
			translated_envp, stdin_path, stdout_path, stderr_path, false)
	}
	// Starting init, which keeps what it gave.
	image.release()
	translator_transferred = true
	process := load_program_node(false, root, translator_target, translator_mount, translator, translated_argv,
		translated_envp, stdin_path, stdout_path, stderr_path, false) or {
		unsafe {
			translated_argv.free()
			translated_envp.free()
		}
		return none
	}
	unsafe {
		translated_argv.free()
		translated_envp.free()
	}
	return process
}
