// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module alpinecore

pub struct Package {
pub:
	name             string
	version          string
	dependencies     []string
	provides         []string
	repository       string
	archive_identity string
}

pub struct Index {
pub:
	repository string
	path       string
}

// Select literal package names in caller order from the first repository
// that contains them. Curated layers supply their complete package list.
pub fn select_exact(packages []Package, names []string) ![]Package {
	mut by_name := map[string]int{}
	for index, package in packages {
		if package.name != '' && package.name !in by_name { by_name[package.name] = index }
	}
	mut selected := map[string]bool{}
	mut result := []Package{cap: names.len}
	for name in names {
		index := by_name[name] or { return error('unresolved Alpine package: ${name}') }
		if name in selected { return error('duplicate Alpine package: ${name}') }
		selected[name] = true
		result << packages[index]
	}
	return result
}

// Repository order wins, real names take precedence over virtual provisions,
// and conflicts and the shell's built-in provisions are ignored.
pub fn resolve(packages []Package, requests []string) ![]Package {
	mut by_name := map[string]int{}
	mut providers := map[string]int{}
	for index, package in packages {
		if package.name !in by_name { by_name[package.name] = index }
		if package.name !in providers { providers[package.name] = index }
		for provision in package.provides {
			key := dependency_key(provision)
			if key !in providers { providers[key] = index }
		}
	}
	mut queue := requests.clone()
	mut selected := map[string]bool{}
	mut result := []Package{}
	mut next := 0
	for next < queue.len {
		requested := dependency_key(queue[next])
		next++
		if requested == '' || requested.starts_with('!') || requested in ['/bin/sh', 'cmd:sh',
			'cmd:busybox'] {
			continue
		}
		index := by_name[requested] or {
			providers[requested] or { return error('unresolved Alpine dependency: ${requested}') }
		}
		package := packages[index]
		if package.name in selected { continue }
		selected[package.name] = true
		result << package
		queue << package.dependencies
	}
	result.sort(a.name < b.name)
	return result
}

pub fn manifest(indexes []Index, requests []string) !string {
	mut packages := []Package{}
	for index in indexes { packages << parse_index(index.path, index.repository)! }
	return resolve_manifest(packages, requests)
}

pub fn resolve_manifest(packages []Package, requests []string) !string {
	selected := resolve(packages, requests)!
	mut result := ''
	for package in selected {
		result += '${package.repository}\t${package.name}-${package.version}.apk\n'
	}
	return result
}
