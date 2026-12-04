// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module accountcore

import io.util
import os

const test_ca_public = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPxrTfNmMulh28wJPHCbaKjF2/O+n8YBFXthnpOo2hJp'
const test_ca_fingerprint = 'SHA256:17l6/d0eYT4dFTS7ILvmeQB1U2/CoGfBn24IwpCKDiU'
const test_principal = 'someone@example.org'
const test_organization_user = User{
	name: 'test-user'
	uid:  1000
}

fn test_organization_authority_accepts_only_a_pinned_key_and_literal_principal() ! {
	content := organization_ssh_line(test_principal, test_ca_public + ' untrusted comment\n',
		test_ca_fingerprint)!
	assert content == ssh_ca_options + test_principal + '" ' + test_ca_public + '\n'
	identity, authority := decode_organization_ssh(content)!
	assert identity == SshOrganizationIdentity{
		principal:   test_principal
		fingerprint: test_ca_fingerprint
	}
	assert authority == test_ca_public
	generated := content.trim_right('\n') + ssh_enrollment_generation + 'a'.repeat(32) + '\n'
	generated_identity, generated_authority := decode_organization_ssh(generated)!
	assert generated_identity == identity && generated_authority == authority
	for invalid in [generated.replace('a'.repeat(32), 'f'.repeat(31)),
		generated.replace('a'.repeat(32), 'A'.repeat(32)), generated.trim_right('\n') + ' injected\n',
		generated + content] {
		if _, _ := decode_organization_ssh(invalid) {
			assert false, 'accepted a malformed enrollment generation'
		}
	}
	for principal in ['', '*', '!root', 'team,root', 'person\nroot', 'x" command="bad',
		'a'.repeat(129)] {
		if _ := organization_ssh_line(principal, test_ca_public, test_ca_fingerprint) {
			assert false, 'accepted unsafe principal'
		}
	}
	for input in [test_ca_public + '\n' + test_ca_public, test_ca_public.replace('AAAAC3', 'AAAAB3'),
		test_ca_public.replace('ssh-ed25519', 'ssh-rsa'), test_ca_public.replace('Jp', 'J='),
		test_ca_public + ' ' + 'a'.repeat(1024), 'cert-authority ' + test_ca_public] {
		if _ := organization_ssh_line(test_principal, input, test_ca_fingerprint) {
			assert false, 'accepted an invalid authority key'
		}
	}
	if _ := organization_ssh_line(test_principal, test_ca_public, 'SHA256:wrong') {
		assert false, 'accepted a mismatched authority fingerprint'
	}
}

fn test_reviewed_principal_update_binds_the_full_enrollment_and_retains_the_authority() ! {
	work := util.temp_dir(path: os.real_path(os.temp_dir()), pattern: 'vinix-org-drift-*')!
	defer { os.rmdir_all(work) or {} }
	os.mkdir_all(work + '/ssh', mode: 0o755)!
	store := Store{
		etc:   work
		owned: false
	}
	held := store.lock(true)!
	defer { held.release() }
	user := test_organization_user
	store.enroll_organization_ssh(user, test_principal, test_ca_public, test_ca_fingerprint)!
	legacy := work + '/ssh/vinix-organization/1000-test-user'
	// An enrollment written before generation comments still has a revision.
	os.write_file(legacy, organization_ssh_line(test_principal, test_ca_public, test_ca_fingerprint)!)!
	initial := store.organization_ssh_snapshot(user)!
	next := 'Someone.New@example.org'
	first_review := SshDirectoryReview{
		source: SshDirectorySource{
			server:       'directory.example.org:636'
			trust_digest: '0'.repeat(64)
			base:         'ou=people,dc=example,dc=org'
		}
		result:    'drift'
		principal: next
		snapshot:  initial
	}
	store.enroll_organization_ssh(user, test_principal, test_ca_public, test_ca_fingerprint)!
	current := store.organization_ssh_snapshot(user)!
	assert current.revision != initial.revision
	review := SshDirectoryReview{ ...first_review, snapshot: current }.encode()
	for refused in [first_review.encode(), review + review,
		review.replace('\t1000\t', '\t1001\t'), review.replace('\ttest-user\t', '\tother-user\t'),
		review.replace(test_ca_fingerprint, 'SHA256:' + 'x'.repeat(43)),
		review.replace('drift\ndirectory-principal\t' + next, 'absent\ndirectory-principal\t-')] {
		if _ := store.update_organization_ssh_principal(user, refused) {
			assert false, 'accepted an inapplicable SSH directory review'
		}
		assert store.organization_ssh_snapshot(user)! == current
	}
	assert store.update_organization_ssh_principal(user, review)! == next
	updated := store.organization_ssh_snapshot(user)!
	assert updated == SshEnrollmentSnapshot{
		...current
		principal: next
		revision:  updated.revision
	}
	assert updated.revision != current.revision
	_, authority := decode_organization_ssh(os.read_file(legacy)!)!
	assert authority == test_ca_public
	if _ := store.update_organization_ssh_principal(user, review) {
		assert false, 'accepted replay of an applied SSH directory review'
	}
	assert store.organization_ssh_snapshot(user)! == updated
}

fn test_organization_authority_replaces_exact_account_and_fails_closed_on_aliased_directory() ! {
	work := util.temp_dir(path: os.real_path(os.temp_dir()), pattern: 'vinix-org-ssh-*')!
	defer { os.rmdir_all(work) or {} }
	etc := work + '/etc'
	os.mkdir_all(etc + '/ssh', mode: 0o755)!
	store := Store{
		etc:   etc
		owned: false
	}
	held := store.lock(true)!
	defer { held.release() }
	initial, _ := store.organization_ssh_identity(test_organization_user)!
	assert !initial
	store.enroll_organization_ssh(test_organization_user, test_principal, test_ca_public,
		test_ca_fingerprint)!
	enrolled, identity := store.organization_ssh_identity(test_organization_user)!
	assert enrolled
	assert identity.principal == test_principal
	assert identity.fingerprint == test_ca_fingerprint
	for other in [User{ name: 'other-user', uid: 1000 },
		User{ name: test_organization_user.name, uid: 1001 }] {
		found, _ := store.organization_ssh_identity(other)!
		assert !found
	}
	if _ := store.enroll_organization_ssh(User{ name: 'root' }, 'someone', test_ca_public, test_ca_fingerprint) {
		assert false, 'enrolled a system identity'
	}
	if _ := store.enroll_organization_ssh(test_organization_user, 'new-principal', test_ca_public, 'SHA256:wrong') {
		assert false, 'replaced a mapping without a valid fingerprint'
	}
	after_failure, retained := store.organization_ssh_identity(test_organization_user)!
	assert after_failure && retained == identity
	store.enroll_organization_ssh(test_organization_user, 'new-principal', test_ca_public,
		test_ca_fingerprint)!
	replaced, updated := store.organization_ssh_identity(test_organization_user)!
	assert replaced && updated.principal == 'new-principal'
	store.clear_organization_ssh(test_organization_user)!
	store.clear_organization_ssh(test_organization_user)!
	revoked, _ := store.organization_ssh_identity(test_organization_user)!
	assert !revoked

	managed := etc + '/ssh/vinix-organization'
	outside := work + '/outside'
	os.mkdir(outside)!
	os.write_file(outside + '/1000-test-user', 'outside')!
	os.rmdir(managed)!
	os.symlink(outside, managed)!
	if _ := store.enroll_organization_ssh(test_organization_user, test_principal, test_ca_public, test_ca_fingerprint) {
		assert false, 'followed a symlinked organization SSH directory'
	}
	if _ := store.clear_organization_ssh(test_organization_user) {
		assert false, 'revoked a file outside the organization SSH directory'
	}
	assert os.read_file(outside + '/1000-test-user')! == 'outside'
}
