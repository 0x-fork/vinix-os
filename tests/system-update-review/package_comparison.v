// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import crypto.sha256
import json2
import os
import tools.packages.pkgcore
import tools.releasesignature
import tools.sourcecommand

struct ComparisonAsset {
	name   string
	bytes  u64
	sha256 string
}

struct FixtureComparisonImage {
	iso                    ComparisonAsset
	installed_release      string
	signed_package_receipt ComparisonAsset
}

struct FixtureComparisonSource {
	repository string
	commit     string
}

struct FixtureComparisonInventory {
	format       int = 1
	tag          string
	channel      string = 'preview'
	architecture string
	source       FixtureComparisonSource
	image        FixtureComparisonImage
}

struct ReplayApplications {
	added   []string @[required]
	removed []string @[required]
}

struct ReplayPublishers {
	added   []pkgcore.IsoOfflinePublisher @[required]
	removed []pkgcore.IsoOfflinePublisher @[required]
	changed []json2.Any                   @[required]
}

struct ReplayDigestPair {
	before string @[required]
	after  string @[required]
}

struct ReplayPackageDiff {
	configuration_sha256 ReplayDigestPair   @[required]
	deployment_sha256    ReplayDigestPair   @[required]
	applications         ReplayApplications @[required]
	publishers           ReplayPublishers   @[required]
}

fn copy_comparison_asset(path string, bundle string, name string) !ComparisonAsset {
	destination := os.join_path(bundle, name)
	os.cp(path, destination)!
	digest := pkgcore.hash_file(destination)!
	if digest != pkgcore.hash_file(path)! { return error('retained asset copy changed: ${name}') }
	return ComparisonAsset{name, os.file_size(destination), digest}
}

fn stage_package_fixture(signer string, update string, key string, trust string, input string,
	state string, architecture string, base string, tag string, commit string) !([]string, pkgcore.IsoPackageReceipt) {
	os.mkdir(state, mode: 0o700)!
	bundle := os.join_path(state, 'bundle')
	os.mkdir(bundle, mode: 0o700)!
	suffix := if architecture == 'aarch64' { 'arm64' } else { 'amd64' }
	image := copy_comparison_asset(os.join_path(input, 'image.iso'), bundle, 'vinix-${suffix}.iso')!
	receipt_asset := copy_comparison_asset(os.join_path(input, 'receipt.json'), bundle,
		'vinix-packages-${suffix}.json')!
	receipt := json2.decode[pkgcore.IsoPackageReceipt](os.read_file(os.join_path(bundle, receipt_asset.name))!)!
	if receipt.architecture != architecture || receipt.iso_sha256 != image.sha256 {
		return error('retained package receipt differs from its image or target')
	}
	inventory := json2.encode(FixtureComparisonInventory{
		tag:          tag
		architecture: architecture
		source:       FixtureComparisonSource{repository, commit}
		image:        FixtureComparisonImage{image, tag, receipt_asset}
	}) + '\n'
	manifest := 'vinix-image-${suffix}.json'
	os.write_file(os.join_path(bundle, manifest), inventory)!
	checksums := '${image.sha256}  ${image.name}\n${receipt_asset.sha256}  ${receipt_asset.name}\n${sha256.hexhash(inventory)}  ${manifest}\n'
	sums := os.join_path(bundle, 'SHA256SUMS')
	proof := os.join_path(bundle, releasesignature.signature_name)
	os.write_file(sums, checksums)!
	command([signer, 'sign', repository, tag, commit, sums, key, proof])!
	os.write_file(sums, checksums + '${pkgcore.hash_file(proof)!}  ${releasesignature.signature_name}\n')!
	verified := command([signer, 'verify', repository, tag, commit, sums, proof, trust,
		...([image.name, receipt_asset.name, manifest].map(os.join_path(bundle, it)))])!
	os.write_file(os.join_path(state, 'signature.log'), verified.stdout)!
	request := [bundle, trust, architecture, base, tag, commit]
	review := command([update, 'review', ...request])!.stdout
	plan := json2.decode[Plan](review)!
	if plan.format != 1 || !pkgcore.digest_valid(plan.fingerprint) {
		return error('invalid package fixture review')
	}
	saved := os.join_path(state, 'review.json')
	cache := os.join_path(state, 'approved')
	os.write_file(saved, review)!
	if command([update, 'stage', plan.fingerprint, ...request, cache])!.stdout != review {
		return error('package fixture staged a different review')
	}
	return [cache, saved, plan.fingerprint], receipt
}

fn qualify_package_comparison(signer string, update string, before_root string, after_root string, state string) ! {
	os.mkdir(state, mode: 0o700)!
	work := sourcecommand.temporary('vinix-package-comparison-key')!
	defer { os.rmdir_all(work) or {} }
	key := os.join_path(work, 'key')
	command(['ssh-keygen', '-q', '-N', '', '-t', 'ed25519', '-f', key])!
	trust := os.join_path(state, 'allowed-signers')
	os.write_file(trust, '${repository} namespaces="${releasesignature.signature_namespace}" ${os.read_file(key + '.pub')!}')!
	commit := command(['git', 'rev-parse', 'HEAD'])!.stdout.trim_space()
	for architecture in ['aarch64', 'x86_64'] {
		before, empty := stage_package_fixture(signer, update, key, trust,
			os.join_path(before_root, architecture), os.join_path(state, '${architecture}-before'),
			architecture, 'iso-preview-2026-12-01', 'iso-preview-2026-12-02', commit)!
		after, populated := stage_package_fixture(signer, update, key, trust,
			os.join_path(after_root, architecture), os.join_path(state, '${architecture}-after'),
			architecture, 'iso-preview-2026-12-02', 'iso-preview-2026-12-03', commit)!
		if empty.applications.len != 0 || empty.publishers.len != 0 || populated.applications.len == 0
			|| populated.publishers.len == 0 {
			return error('expected configuration-only and populated package fixture images')
		}
		mut applications := populated.applications.clone()
		applications.sort()
		mut publishers := populated.publishers.clone()
		publishers.sort(a.id < b.id)
		prefix := [update, 'compare-packages', trust]
		forward := command([...prefix, ...before, ...after])!.stdout
		reverse := command([...prefix, ...after, ...before])!.stdout
		forward_diff := json2.decode[ReplayPackageDiff](forward)!
		reverse_diff := json2.decode[ReplayPackageDiff](reverse)!
		if forward_diff.configuration_sha256 != ReplayDigestPair{empty.configuration_sha256, populated.configuration_sha256}
			|| forward_diff.deployment_sha256 != ReplayDigestPair{empty.deployment_sha256, populated.deployment_sha256}
			|| reverse_diff.configuration_sha256 != ReplayDigestPair{populated.configuration_sha256, empty.configuration_sha256}
			|| reverse_diff.deployment_sha256 != ReplayDigestPair{populated.deployment_sha256, empty.deployment_sha256} {
			return error('${architecture} package comparison digests differ from the retained inputs')
		}
		if forward_diff.applications.added != applications || forward_diff.publishers.added != publishers
			|| forward_diff.applications.removed.len != 0 || forward_diff.publishers.removed.len != 0
			|| reverse_diff.applications.removed != applications || reverse_diff.publishers.removed != publishers
			|| reverse_diff.applications.added.len != 0 || reverse_diff.publishers.added.len != 0
			|| forward_diff.publishers.changed.len != 0 || reverse_diff.publishers.changed.len != 0 {
			return error('${architecture} package comparison differs from the retained inputs')
		}
		os.write_file(os.join_path(state, '${architecture}-forward.json'), forward)!
		os.write_file(os.join_path(state, '${architecture}-reverse.json'), reverse)!
		println('${architecture} signed package comparison forward and reverse PASS')
	}
}
