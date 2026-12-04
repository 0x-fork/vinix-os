// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import accountcore
import os

const admin_program = '/usr/bin/vinix-admin'

fn scenario_admin(mut t Test) {
	db := t.make_accounts()
	alex := must_user(db, 'alex')
	sam := must_user(db, 'sam')
	t.start_authd()

	help := run([admin_program, 'help', 'network'], '', db, sam)
	t.check(help.status == 0 && help.output.contains('network hostname NAME')
		&& !help.output.contains('users lock'), 'scoped help for an ordinary account: ${help.output}')
	invalid := run([admin_program, 'users', 'list', '--root', '/tmp'], '', db, sam)
	t.check(invalid.status == 2, 'extra account arguments rejected before dispatch')
	network := run([admin_program, 'network', 'status'], '', db, sam)
	t.check(network.status == 0 && network.output.contains('Receive'), 'read-only network snapshot: ${network.output}')

	denied := run([admin_program, 'users', 'lock', 'alex', 'on'], sam_password + '\n', db, sam)
	t.check(denied.status != 0 && denied.output.contains('not permitted'), 'standard account cannot lock an administrator: ${denied.output}')
	checked := run([admin_program, 'users', 'check'], alex_password + '\n', db, alex)
	t.check(checked.status == 0 && checked.output.contains('account database is consistent'), 'authenticated account check: ${checked.output}')
	qualify_ssh_inventory(mut t, db, alex, sam)
	locked := run([admin_program, 'users', 'lock', 'sam', 'on'], alex_password + '\n', db, alex)
	t.check(locked.status == 0, 'authenticated account lock: ${locked.output}')
	shadow := load_db().shadow('sam') or { accountcore.Shadow{} }
	t.check(accountcore.is_locked(shadow.hash), 'account database reflects the lock')
	listed := run([admin_program, 'users', 'list'], '', none, none)
	t.check(listed.status == 0 && listed.output.contains('standard\tlocked\tSam Example'), 'root sees locked state: ${listed.output}')
	hostname := run([admin_program, 'network', 'hostname', 'vinix-admin-test'], alex_password + '\n', db, alex)
	t.check(hostname.status == 0 && read_text('/etc/hostname') == 'vinix-admin-test\n', 'authenticated hostname change: ${hostname.output}')

	audit := read_text('/var/log/vinix/auth.log')
	for action in ['account-check', 'account-lock', 'hostname-set'] {
		t.check(audit.contains('uid=${alex.uid} run ${action} as alex: exit 0'), 'audit attributes ${action} to the administrator')
	}
	t.check(!audit.contains(alex_password) && !audit.contains(sam_password), 'audit omits credentials')
	qualify_auth_audit_export(mut t, db, alex, sam) or { t.check(false, 'authentication audit export: ${err.msg()}') }
	qualify_auth_log(mut t, db, sam) or { t.check(false, 'auth log fixture: ${err.msg()}') }
}

fn qualify_ssh_inventory(mut t Test, db accountcore.Database, alex accountcore.User, sam accountcore.User) {
	pin := 'SHA256:17l6/d0eYT4dFTS7ILvmeQB1U2/CoGfBn24IwpCKDiU'
	key := 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPxrTfNmMulh28wJPHCbaKjF2/O+n8YBFXthnpOo2hJp\n'
	account := '/usr/sbin/vinix-account'
	os.mkdir_all('/etc/ssh', mode: 0o755) or {
		t.check(false, 'prepare SSH configuration directory: ${err.msg()}')
		return
	}
	setup := run([account, 'ssh-enroll', 'sam', 'sam@example.test', pin], key, none, none)
	if !t.check(setup.status == 0, 'enrolled the fixture account: ${setup.output}') { return }
	help := run([admin_program, 'help', 'users'], '', db, sam)
	t.check(help.status == 0 && help.output.contains('users ssh-inventory SHA256:FINGERPRINT'), 'user inventory is discoverable in administrative help')
	command := [admin_program, 'users', 'ssh-inventory', pin]
	denied := run(command, sam_password + '\n', db, sam)
	t.check(denied.status != 0 && denied.output.contains('not permitted')
		&& !denied.output.contains('vinix-ssh-enrollment\t'), 'ordinary account cannot collect its own authority inventory')
	expected := run([account, 'ssh-snapshot', 'sam'], '', none, none)
	captured := run(command, alex_password + '\n', db, alex)
	t.check(expected.status == 0 && expected.output.starts_with('vinix-ssh-enrollment\t')
		&& captured.status == 0 && captured.output.contains(expected.output), 'authenticated inventory matches the installed enrollment')
	audit := read_text('/var/log/vinix/auth.log')
	t.check(audit.contains('uid=${alex.uid} run account-ssh-inventory as alex: exit 0')
		&& !audit.contains('sam@example.test'), 'inventory audit records the actor without including the directory principal')
}

fn qualify_auth_audit_export(mut t Test, db accountcore.Database, alex accountcore.User, sam accountcore.User) ! {
	path := '/var/log/vinix/auth.log'
	os.write_file(path + '.1', '100 pid=31 uid=1000 verify private-user: denied\n'
		+ '101 pid=32 uid=1000 password private-user: changed\n')!
	os.chmod(path + '.1', 0o600)!
	os.write_file(path, '102 pid=42 uid=0 sudo /private/executable: ok\n'
		+ '103 pid=53 uid=1000 run private-action: exit 0\n'
		+ '104 pid=53 uid=1000 run incomplete-action: denied [interrupted]\n'
		+ '105 pid=53 uid=1000 run trailing-action: denied')!

	direct := ['/usr/sbin/vinix-system', 'auth-audit-export']
	command := [admin_program, 'diagnostics', 'export-auth-audit']
	snapshot := run(direct, '', none, none)
	expected := '{"version":1,"verification_records":1,"password_change_records":1,"action_records":1,"sudo_records":1,"other_records":0}'
	t.check(snapshot.status == 0 && snapshot.output == expected + '\n',
		'root reads exactly the complete retained operation counts: ${snapshot.output}')
	help := run([admin_program, 'help', 'diagnostics'], '', db, sam)
	invalid := run([...command, path], '', db, sam)
	t.check(help.status == 0 && help.output.contains('diagnostics export-auth-audit')
		&& invalid.status == 2, 'authentication export is discoverable and refuses path overrides')
	denied_direct := run(direct, '', db, sam)
	denied_admin := run(command, sam_password + '\n', db, sam)
	t.check(denied_direct.status != 0 && denied_admin.status != 0
		&& !denied_direct.output.contains('"version":') && !denied_admin.output.contains('"version":'),
		'an ordinary account cannot read the counts through either command')

	before := run(direct, '', none, none)
	allowed := run(command, alex_password + '\n', db, alex)
	report := allowed.output.split_into_lines().filter(it.starts_with('{"version":'))
	t.check(before.status == 0 && allowed.status == 0 && report == [before.output.trim_space()],
		'an authenticated administrator reads the current counts: ${allowed.output}')
	t.check(read_text(path).contains('uid=${alex.uid} run auth-audit-export as alex: exit 0'),
		'the authentication service records access to the summary')
	t.info('Authentication audit export checked redaction, retained slots and authorization')
}

fn qualify_auth_log(mut t Test, db accountcore.Database, sam accountcore.User) ! {
	log := '/var/log/vinix/auth.log'
	recent := 'most recent complete legacy entry\n'
	os.write_file(log, 'x'.repeat(256 * 1024) + '\n' + recent + 'incomplete entry')!
	checked := run([admin_program, 'users', 'check'], '', none, none)
	t.check(checked.status == 0, 'authentication daemon serves after migrating an oversized log')
	t.check(read_text(log + '.1') == recent && mode_of(log + '.1') == 0o600,
		'oversized log keeps the newest complete lines in the private previous file')
	t.check(read_text(log).contains('uid=0 run account-check as root: exit 0') && mode_of(log) == 0o600,
		'the current file contains the new attributed decision')
	for path in [log, log + '.1'] {
		t.check(probe(['read', path], db, sam).output.starts_with('errno'),
			'an ordinary account cannot read ${path}')
	}
	victim := '/tmp/auth-log-fixture'
	os.write_file(victim, 'unchanged\n')!
	os.chmod(victim, 0o600)!
	os.rm(log)!
	os.symlink(victim, log)!
	refused := run(['/usr/sbin/vinix-system', 'auth-audit-export'], '', none, none)
	t.check(refused.status != 0 && !refused.output.contains('"version":'),
		'a substituted log prevents publication of a partial summary')
	hostname := run([admin_program, 'network', 'hostname', 'vinix-audit-sink-test'], '', none, none)
	t.check(hostname.status == 0 && read_text(victim) == 'unchanged\n',
		'a substituted symlink cannot redirect the file or stop administration')
	t.check(read_text('/proc/security_events').contains('auth:run_hostname-set_as_root:exit_0'),
		'the kernel receives the decision when the file is unavailable')
}
