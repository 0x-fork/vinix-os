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
	remove       bool
mut:
	used_backup bool
}

fn existing_output(destination string, expected os.FileType) !bool {
	info := os.lstat(destination) or {
		if err.code() == C.ENOENT { return false }
		return err
	}
	if info.get_filetype() !in [expected, .symbolic_link] {
		return error('unexpected existing output type: ${destination}')
	}
	return true
}

fn output_path(build string, work string, name string, expected os.FileType) !OutputPath {
	source := os.join_path(work, name)
	destination := os.join_path(build, name)
	if os.lstat(source)!.get_filetype() != expected {
		return error('unexpected staged output type: ${source}')
	}
	return OutputPath{
		source: source
		destination: destination
		had_previous: existing_output(destination, expected)!
	}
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
	if result != 0 {
		unsupported := C.errno == C.ENOTSUP
		message := 'could not exchange ${destination}: ${os.last_error()}'
		return if unsupported { error_with_code(message, C.ENOTSUP) } else { error(message) }
	}
}

// Keep the original in the private workspace on filesystems such as HFS+
// that support rename but cannot atomically exchange two existing paths.
fn (mut output OutputPath) transfer_with_backup(restore bool) ! {
	backup := output.source + '.previous'
	if restore {
		cachecli.replace_file(output.destination, output.source) or {
			return error('could not set aside the failed publication at ${output.destination}: ${err}')
		}
		cachecli.replace_file(backup, output.destination) or {
			return error('could not restore ${output.destination}: ${err}')
		}
		return
	}
	cachecli.replace_file(output.destination, backup) or {
		return error('could not preserve ${output.destination}: ${err}')
	}
	cachecli.replace_file(output.source, output.destination) or {
		failure := err.msg()
		cachecli.replace_file(backup, output.destination) or {
			return error_with_code('${failure}\nrestoring ${output.destination}: ${err}', rollback_failure)
		}
		return error(failure)
	}
	output.used_backup = true
}

fn (mut output OutputPath) transfer(restore bool, allow_backup bool) ! {
	if output.remove {
		// Keep the previous optional output in the private workspace until the
		// stage exchange succeeds. A failed exchange restores it via rename.
		if restore {
			cachecli.replace_file(output.source, output.destination)!
		} else {
			cachecli.replace_file(output.destination, output.source)!
		}
	} else if output.had_previous {
		if output.used_backup {
			output.transfer_with_backup(restore)!
		} else {
			exchange(output.source, output.destination) or {
				if restore || !allow_backup || err.code() != C.ENOTSUP { return err }
				output.transfer_with_backup(false)!
			}
		}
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
	if layer in ['chromium', 'firefox', 'libreoffice', 'qemu-user'] {
		indexes := os.join_path(work, 'indexes')
		sources << os.ls(indexes)!.map(os.join_path(indexes, it))
	} else {
		sources << os.join_path(work, 'main_APKINDEX.tar.gz')
		sources << os.join_path(work, 'community_APKINDEX.tar.gz')
	}
	mut outputs := []OutputPath{}
	for source in sources {
		output := output_path(downloads, os.dir(source), os.file_name(source), .regular)!
		if !output.had_previous {
			outputs << output
		} else if layer in ['chromium', 'developer-tools', 'docker', 'hyprland', 'libreoffice', 'python', 'qemu-user'] {
			// A concurrent build may have published a different signed snapshot.
			// Only publish a stage replayable from the surviving cache.
			if !os.is_file(output.destination)
				|| os.exec(['cmp', '-s', source, output.destination]).exit_code != 0 {
				return error('cached Alpine input changed before publication: ${output.destination}')
			}
		}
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

	mut outputs := download_outputs(layer, build, work)!
	if layer == 'qemu-user' {
		for name in ['native-packages', 'translator-packages', 'guest-packages', 'x86-translation-smoke.o'] {
			outputs << output_path(build, work, name, .regular)!
		}
		with_wine := os.is_file(os.join_path(work, 'guest32-packages'))
		for name, expected in {'guest32-packages': os.FileType.regular, 'office-generated': os.FileType.directory} {
			if with_wine {
				outputs << output_path(build, work, name, expected)!
			} else {
				destination := os.join_path(build, name)
				if existing_output(destination, expected)! {
					outputs << OutputPath{
						source: os.join_path(work, name)
						destination: destination
						remove: true
					}
				}
			}
		}
	} else if layer == 'hyprland' {
		for name in ['runtime-packages.txt', 'build-packages.txt'] {
			outputs << output_path(build, work, name, .regular)!
		}
	} else {
		selection := if layer in ['firefox', 'python'] { 'resolved-packages.txt' } else { 'packages' }
		outputs << output_path(build, work, selection, .regular)!
	}
	if layer == 'docker' {
		for name in ['image-packages', 'provenance-packages', 'busybox-rootfs.tar'] {
			outputs << output_path(build, work, name, .regular)!
		}
		outputs << output_path(build, work, 'image-root', .directory)!
	}
	if layer == 'network' { outputs << output_path(build, work, 'gtk-smoke-auto-close.o', .regular)! }
	if layer == 'qemu-system' { outputs << output_path(build, work, 'vinix-vnc-window.c', .regular)! }
	outputs << output_path(build, work, 'staging', .directory)!
	// The old stage stays in place until the last rename. Roll back any
	// newly cached inputs and earlier outputs if that rename fails.
	// These layers support build directories on filesystems without exchange.
	// Retain rollback there by moving each prior entry aside.
	allow_backup := layer in ['developer-tools', 'docker', 'hyprland', 'libreoffice']
	for index in 0 .. outputs.len {
		outputs[index].transfer(false, allow_backup) or {
			mut failures := [err.msg()]
			rollback_incomplete := err.code() == rollback_failure
			for previous := index - 1; previous >= 0; previous-- {
				outputs[previous].transfer(true, allow_backup) or { failures << err.msg() }
			}
			if failures.len > 1 || rollback_incomplete {
				return error_with_code('publication rollback incomplete. Previous files retained in ${work}\n${failures.join('\n')}', rollback_failure)
			}
			return error(failures[0])
		}
	}
}

fn run(args []string) ! {
	if args.len != 3 || args[0] !in ['chromium', 'developer-tools', 'docker', 'firefox', 'go', 'hyprland', 'java', 'libreoffice', 'network', 'python', 'qemu-system', 'qemu-user', 'ruby'] {
		return error('usage: publish-alpine-layer chromium|developer-tools|docker|firefox|go|hyprland|java|libreoffice|network|python|qemu-system|qemu-user|ruby BUILD PRIVATE_WORKSPACE')
	}
	publish(args[0], os.real_path(args[1]), os.real_path(args[2]))!
}

fn main() {
	run(os.args[1..]) or {
		eprintln('publish-alpine-layer: ${err}')
		exit(if err.code() == rollback_failure { rollback_failure } else { 1 })
	}
}
