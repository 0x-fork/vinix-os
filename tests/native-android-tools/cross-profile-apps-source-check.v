// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
// Exercise the isolated absent-service provider and complete SDK DEX roundtrip.
module main

import crypto.sha256
import json2
import os

fn digest(path string) !string { return sha256.sum(os.read_bytes(path)!).hex() }

fn command(work string, label string, argv []string, quiet bool) ! {
	result := os.exec(argv)
	os.write_file(work + '/' + label + '.json', json2.encode({
		'argv': json2.Any(argv), 'exit_code': json2.Any(result.exit_code), 'output': json2.Any(result.output)
	}, prettify: true) + '\n')!
	assert result.exit_code == 0, label + ': ' + result.output
	if quiet { assert result.output.trim_space() == '', label + ': unexpected diagnostics' }
}

fn main() {
	$if prod { panic('live assertions required') }
	assert os.args.len == 7, 'V REPO FRESH_OUTPUT BASELINE_SMALI JAVA SMALI_TOOLS'
	compiler, repo := os.real_path(os.args[1]), os.real_path(os.args[2])
	work := os.abs_path(os.args[3])
	baseline, java, tools := os.real_path(os.args[4]), os.real_path(os.args[5]), os.real_path(os.args[6])
	assert !os.exists(work) && !os.is_link(work) && work != repo && !work.starts_with(repo + '/')
	os.mkdir_all(work + '/androidtools')!
	provider := repo + '/tests/native-android-tools/androidtools/framework_cross_profile_apps.v'
	checks := repo + '/tests/native-android-tools/crossprofileappscheck/main.v'
	integration := repo + '/tests/native-android-tools/androidtools/framework.v'
	mut pins := map[string]string{}
	for path in [compiler, java, @FILE, provider, checks, integration] { pins[path] = digest(path)! }
	assert os.read_file(integration)!.contains(' framework_bundle_boolean(smali)!\n framework_cross_profile_apps(smali)!')
	os.cp(provider, work + '/androidtools/provider.v')!
	os.cp(checks, work + '/check.v')!
	classes := os.walk_ext(baseline, '.smali').sorted()
	assert classes.len == 2106, 'complete 2106-class baseline tree required'
	assert !os.exists(baseline + '/android/content/pm/CrossProfileApps.smali')
		&& !os.is_link(baseline + '/android/content/pm/CrossProfileApps.smali')
	for path in classes {
		assert !os.is_link(path), 'plain baseline class required'
		name := path.all_after(baseline + '/')
		assert name != path && !name.starts_with('../')
		pins[path] = digest(path)!
		for kind in ['baseline', 'proof'] {
			os.mkdir_all(os.dir(work + '/' + kind + '/' + name))!
			os.cp(path, work + '/' + kind + '/' + name)!
		}
	}
	for name in os.ls(tools)! { if name.ends_with('.jar') { pins[tools + '/' + name] = digest(tools + '/' + name)! } }
	command(work, 'compile', [compiler, '-nocache', '-path', '@vlib|' + work, '-cc', 'cc', '-o', work + '/check', work + '/check.v'], true)!
	command(work, 'source', [work + '/check', work], false)!
	for kind in ['baseline', 'patched'] {
		directory := work + '/' + if kind == 'baseline' { 'baseline' } else { 'proof' }
		dex := work + '/' + kind + '.dex'
		command(work, kind + '-assemble', [java, '-Xmx256m', '-XX:ActiveProcessorCount=2', '-cp', tools + '/*',
			'org.jf.smali.Main', 'assemble', '--api', '28', '--jobs', '2', directory, '-o', dex], true)!
		assert os.is_file(dex) && os.file_size(dex) > 112
		command(work, kind + '-disassemble', [java, '-Xmx256m', '-XX:ActiveProcessorCount=2', '-cp', tools + '/*',
			'org.jf.baksmali.Main', 'disassemble', '--api', '28', '--jobs', '2', dex, '-o', work + '/' + kind + '-roundtrip'], true)!
	}
	command(work, 'roundtrip', [work + '/check', work, '--roundtrip'], false)!
	for path, pin in pins { assert digest(path)! == pin, 'input changed: ' + path }
	for path in classes {
		name := path.all_after(baseline + '/')
		if name != 'android/app/ContextImpl.smali' { assert digest(work + '/proof/' + name)! == pins[path]! }
	}
	for path in ['check.v', 'androidtools/provider.v', 'check', 'baseline.dex', 'patched.dex',
		'proof/android/app/ContextImpl.smali', 'proof/android/content/pm/CrossProfileApps.smali'] {
		pins[work + '/' + path] = digest(work + '/' + path)!
	}
	os.write_file(work + '/receipt.json', json2.encode(pins, prettify: true) + '\n')!
	println('CROSS-PROFILE-APPS-CHECK-PASS memberless-type typed-null complete-API28-DEX retained-methods all-neighbors-unchanged')
}
