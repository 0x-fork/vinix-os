// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import accountcore
import json2

struct InventoryRow {
	name      string
	uid       u32
	role      string
	state     string
	full_name string
}

struct InventoryPage {
	version        int
	next_after_uid u32
	accounts       []InventoryRow
}

fn inventory_fixture(mut db accountcore.Database, display_name string) ! {
	db.set_gecos('alex', display_name)!
	for index in 0 .. 8 {
		db.add_user(name: 'spare-${index}', gecos: 'Ж'.repeat(64))!
	}
	db.set_locked('spare-0', true)!
	db.users.sort(a.uid > b.uid)
	accountcore.Store{}.save(db)!
}

fn scenario_account_inventory(mut t Test) {
	mut db := t.make_accounts()
	display_name := 'Алекс "Example" \\'
	inventory_fixture(mut db, display_name) or {
		t.check(false, 'prepare account inventory: ${err}')
		return
	}
	t.start_authd()
	alex := must_user(db, 'alex')
	sam := must_user(db, 'sam')
	command := [admin_program, 'users', 'list-json']
	root := run(command, '', none, none)
	first := json2.decode[InventoryPage](root.output) or {
		t.check(false, 'root account inventory could not be decoded: ${err}')
		return
	}
	if !t.check(root.status == 0 && first.version == 1 && first.accounts.len == 8
		&& first.next_after_uid == first.accounts[7].uid, 'first JSON page supplies its next UID') {
		return
	}
	t.check(first.accounts[0] == InventoryRow{'alex', alex.uid, 'admin', 'active', display_name}
		&& first.accounts[1] == InventoryRow{'sam', sam.uid, 'standard', 'active', 'Sam Example'}
		&& first.accounts[2].state == 'locked' && first.accounts[3].state == 'no-password',
		'JSON roles, password states and display names match the account database')
	// Re-encoding the public schema catches new fields leaking into the result.
	t.check(root.output == json2.encode(first) + '\n', 'first page contains exactly the public fields')
	second := run([admin_program, 'users', 'list-json-after', first.next_after_uid.str()], '', none, none)
	last := json2.decode[InventoryPage](second.output) or {
		t.check(false, 'remaining account inventory could not be decoded: ${err}')
		return
	}
	rows := [...first.accounts, ...last.accounts]
	t.check(second.status == 0 && second.output == json2.encode(last) + '\n' && last.version == 1
		&& last.next_after_uid == 0 && rows.map(it.name) == ['alex', 'sam', 'spare-0', 'spare-1',
		'spare-2', 'spare-3', 'spare-4', 'spare-5', 'spare-6', 'spare-7'],
		'pages cover all people once in ascending UID order, even when the file is reversed')
	empty := run([admin_program, 'users', 'list-json-after', '59999'], '', none, none)
	t.check(empty.status == 0 && empty.output == '{"version":1,"next_after_uid":0,"accounts":[]}\n',
		'cursor after the last account returns a complete, empty page')
	invalid := run([admin_program, 'users', 'list-json-after', '4294967296'], '', none, none)
	t.check(invalid.status != 0 && !invalid.output.contains('"accounts"'), 'overflowed UID is refused')
	legacy := run([admin_program, 'users', 'list'], '', none, none)
	t.check(legacy.status == 0 && legacy.output.starts_with('spare-7\t')
		&& legacy.output.contains('alex\t${alex.uid}\tadmin\tactive\t${display_name}\n'),
		'the text list keeps its file order and format')
	authorized := run(command, alex_password + '\n', db, alex)
	t.check(authorized.status == 0 && authorized.output.ends_with(root.output),
		'an administrator can authenticate for the same JSON page')
	denied := run(command, sam_password + '\n', db, sam)
	t.check(denied.status != 0 && denied.output.contains('not permitted')
		&& !denied.output.contains('"accounts"'), 'an ordinary account cannot get the inventory')
	direct := run(['/usr/sbin/vinix-account', 'list-json', '0'], '', db, sam)
	t.check(direct.status != 0 && !direct.output.contains('"accounts"'), 'direct invocation also denies an ordinary account')
	audit := read_text('/var/log/vinix/auth.log')
	t.check(audit.contains('uid=${alex.uid} run account-list-json as alex: exit 0')
		&& !audit.contains(display_name) && !audit.contains(alex_password),
		'audit attributes the authenticated read without recording its contents')
	t.say('HWTEST INFO authorized account JSON inventory, complete UID pagination and text compatibility')
}
