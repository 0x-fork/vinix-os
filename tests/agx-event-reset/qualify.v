// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
import os
import crypto.sha256

fn git(args []string, directory string, log string) !string {
	mut p := os.new_process('git'); p.set_args(args); p.set_work_folder(directory); p.set_redirect_stdio_merged()
	p.run(); data := p.stdout_slurp(); p.wait(); code := p.code; p.close(); os.write_file(log, data)!
	assert code == 0, log; return data
}
fn main() {
	assert os.args.len == 2
	repo := os.real_path(os.join_path(os.dir(@FILE), '../..')); state := os.abs_path(os.args[1])
	assert !state.starts_with(repo + '/') && os.real_path(state) == state
	revision := 'c0ef56e6e4d8112b1755969ccac8433cb7bfdc5f'; work := state + '/kernel-build'
	assert !os.exists(work)
	assert git(['rev-parse', 'HEAD'], repo, state + '/baseline.txt')!.trim_space() == revision
	_ = git(['worktree', 'add', '--detach', '--no-checkout', work, revision], repo, state + '/worktree-create.log')!
	_ = git(['sparse-checkout', 'set', '--cone', 'kernel', 'build-support', 'tests/kernel-allocs', 'tests/native-generators', 'tests/linuxkpi/hosttest', 'tools/sourcecommand'], work, state + '/worktree-sparse.log')!
	_ = git(['reset', '--hard', 'HEAD'], work, state + '/worktree-checkout.log')!
	for dependency in ['freestnd-c-hdrs', 'cc-runtime', 'c/flanterm', 'c/nanoprintf.h', 'c/lwip', 'c/uacpi', 'uacpi-repository', 'lwip-repository'] {
		if !os.exists(work + '/kernel/' + dependency) { os.symlink(repo + '/kernel/' + dependency, work + '/kernel/' + dependency)! }
	}
	path := 'kernel/gpu/agx/event/event.v'
	os.mkdir_all(state + '/baseline')!
	_ = git(['show', revision + ':' + path], repo, state + '/baseline/event.v')!
	os.cp(repo + '/' + path, work + '/' + path)!
	prior := '/Users/alex/.local/state/vinix/omarchy-m1-workqueue-records-20261117/bundle/source/tests/agx-worker/native.v'
	assert sha256.sum(os.read_bytes(repo + '/tests/agx-worker/native.v')!) == sha256.sum(os.read_bytes(prior)!)
	println('Prepared the event reset overlay in an isolated baseline worktree.')
}
