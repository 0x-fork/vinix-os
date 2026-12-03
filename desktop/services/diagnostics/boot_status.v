// SPDX-License-Identifier: GPL-2.0-or-later
module main

import desktop.diagnosticlog
import json2

const boot_status_usage = 'boot-status [--current-boot|--previous-boot|--boot-id UUID]'

fn print_boot_status(args []string) ! {
	previous := args == ['--previous-boot']
	explicit := args.len == 2 && args[0] == '--boot-id'
	if explicit && !diagnosticlog.valid_boot_id(args[1]) {
		return error('diagnostics --boot-id requires a canonical lowercase boot UUID')
	}
	if !explicit && !previous && args.len != 0 && args != ['--current-boot'] {
		return error('usage: vinix-diagnostics ${boot_status_usage}')
	}
	journal := diagnosticlog.system()!
	boot_id := if explicit { args[1] } else { diagnosticlog.current_boot_id()! }
	defer {
		if !explicit {
			unsafe { boot_id.free() }
		}
	}
	line := json2.encode(journal.boot_status(boot_id, previous)!)
	defer {
		unsafe { line.free() }
	}
	println(line)
}
