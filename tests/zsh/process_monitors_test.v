// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import os

const monitor_config = os.join_path(@DIR, '..', '..', 'build-support', 'zshrc.d',
	'vinix-process-monitors.zsh')

fn run_shell(bin string, command string) os.Result {
	return os.exec(['/bin/zsh', '-fic', 'PATH="$1"; source "$2"; ' + command, 'zsh', bin,
		monitor_config])
}

fn test_process_monitor_hints() {
	bin := os.exec_opt(['mktemp', '-d', os.join_path(os.temp_dir(), 'vinix-zsh.XXXXXX')])!.output.trim_space()
	defer {
		os.rmdir_all(bin) or { panic(err) }
	}
	for name in ['btop', 'pkg', 'sudo'] {
		os.symlink('/bin/zsh', os.join_path(bin, name))!
	}

	for name, package in {
		'top':  'procps-ng'
		'htop': 'htop'
	} {
		missing := run_shell(bin, name + ' --version')
		assert missing.exit_code == 127
		assert missing.output.contains('Run btop (preinstalled on Vinix).')
		assert missing.output.contains('pkg install ' + package)
		os.symlink('/bin/zsh', os.join_path(bin, name))!
		present := run_shell(bin, name + ' --version')
		assert present.exit_code == 0
		assert present.output.starts_with('zsh ')
	}

	other := run_shell(bin, 'vinix-missing-command')
	assert other.exit_code == 127
	assert other.output.trim_space() == 'zsh: command not found: vinix-missing-command'

	for name in ['top', 'btop', 'pkg'] {
		os.rm(os.join_path(bin, name))!
	}
	unavailable := run_shell(bin, 'top')
	assert unavailable.exit_code == 127
	assert unavailable.output.trim_space() == 'zsh: command not found: top'
}
