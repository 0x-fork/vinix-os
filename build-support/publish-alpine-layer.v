// SPDX-License-Identifier: GPL-2.0-or-later
module main

import cachecli
import os

#include <fcntl.h>
#include <stdio.h>
#include <sys/file.h>
#if __linux__
#include <sys/syscall.h>
#endif

fn C.flock(int, int) int
fn C.renameatx_np(int, &char, int, &char, u32) int

const rollback_failure = 75

struct OutputPath {
	source       string
	destination  string
	had_previous bool
}

fn output_path(build string, work string, name string, expected os.FileType) !OutputPath {
	source := os.join_path(work, name)
	destination := os.join_path(build, name)
	if os.lstat(source)!.get_filetype() != expected {
		return error('unexpected staged output type: ${source}')
	}
	info := os.lstat(destination) or {
		if err.code() == C.ENOENT { return OutputPath{source, destination, false} }
		return err
	}
	if info.get_filetype() !in [expected, .symbolic_link] {
		return error('unexpected existing output type: ${destination}')
	}
	return OutputPath{source, destination, true}
}

fn exchange(source string, destination string) ! {
	mut result := -1
	$if macos {
		result = C.renameatx_np(C.AT_FDCWD, source.str, C.AT_FDCWD, destination.str, C.RENAME_SWAP)
	} $else $if linux {
		// RENAME_EXCHANGE is a fixed Linux syscall flag. Musl toolchains do
		// not always ship the kernel headers that define it.
		result = unsafe {
			int(C.syscall(i64(C.SYS_renameat2), C.AT_FDCWD, source.str, C.AT_FDCWD,
				destination.str, u32(2)))
		}
	} $else {
		return error('atomic stage replacement requires macOS or Linux')
	}
	if result != 0 { return error('could not exchange ${destination}: ${os.last_error()}') }
}

fn (output OutputPath) transfer(restore bool) ! {
	if output.had_previous {
		exchange(output.source, output.destination)!
	} else if restore {
		cachecli.replace_file(output.destination, output.source)!
	} else {
		cachecli.replace_file(output.source, output.destination)!
	}
}

fn download_outputs(layer string, build string, work string) ![]OutputPath {
	downloads := os.join_path(build, 'downloads')
	archives := os.join_path(work, 'archives')
	mut sources := os.ls(archives)!.map(os.join_path(archives, it))
	if layer == 'firefox' {
		indexes := os.join_path(work, 'indexes')
		sources << os.ls(indexes)!.map(os.join_path(indexes, it))
	} else {
		sources << os.join_path(work, 'main_APKINDEX.tar.gz')
		sources << os.join_path(work, 'community_APKINDEX.tar.gz')
	}
	mut outputs := []OutputPath{}
	for source in sources {
		output := output_path(downloads, os.dir(source), os.file_name(source), .regular)!
		if !output.had_previous { outputs << output }
	}
	return outputs
}

fn publish(layer string, build string, work string) ! {
	if os.dir(work) != build || !os.file_name(work).starts_with('.alpine-${layer}.') {
		return error('expected a private ${layer} build workspace')
	}
	fd := unsafe { C.open(build.str, C.O_RDONLY | C.O_DIRECTORY | C.O_CLOEXEC) }
	if fd < 0 { return os.error_posix() }
	defer { C.close(fd) }
	for C.flock(fd, C.LOCK_EX) != 0 {
		if C.errno != C.EINTR { return os.error_posix() }
	}

	selection := if layer == 'firefox' { 'resolved-packages.txt' } else { 'packages' }
	mut outputs := download_outputs(layer, build, work)!
	outputs << output_path(build, work, selection, .regular)!
	if layer == 'network' { outputs << output_path(build, work, 'gtk-smoke-auto-close.o', .regular)! }
	if layer == 'qemu-system' { outputs << output_path(build, work, 'vinix-vnc-window.c', .regular)! }
	outputs << output_path(build, work, 'staging', .directory)!
	// The old stage stays in place until the last rename. Roll back any
	// newly cached inputs and earlier outputs if that rename fails.
	for index, output in outputs {
		output.transfer(false) or {
			mut failures := [err.msg()]
			for previous := index - 1; previous >= 0; previous-- {
				outputs[previous].transfer(true) or { failures << err.msg() }
			}
			if failures.len > 1 {
				return error_with_code('publication rollback incomplete. Previous files retained in ${work}\n${failures.join('\n')}', rollback_failure)
			}
			return error(failures[0])
		}
	}
}

fn run(args []string) ! {
	if args.len != 3 || args[0] !in ['firefox', 'go', 'java', 'network', 'qemu-system', 'ruby'] {
		return error('usage: publish-alpine-layer firefox|go|java|network|qemu-system|ruby BUILD PRIVATE_WORKSPACE')
	}
	publish(args[0], os.real_path(args[1]), os.real_path(args[2]))!
}

fn main() {
	run(os.args[1..]) or {
		eprintln('publish-alpine-layer: ${err}')
		exit(if err.code() == rollback_failure { rollback_failure } else { 1 })
	}
}
