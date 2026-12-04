// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import json2
import os
import tools.sourcecommand
import trialboot

fn check_installed_ssh(request Request, fingerprint string, target InstalledTarget,
	inventory string, host_name string) !InstalledCheck {
	media := open_installed_media(request, fingerprint)!
	defer { media.close() }
	work := sourcecommand.temporary('vinix-ssh-installed')!
	defer { os.rmdir_all(work) or {} }
	endpoint := open_pinned_endpoint(work, inventory, host_name)!
	result := endpoint.capture(['/usr/bin/vinix-admin', 'updates', 'installed-receipt', target.challenge],
		health_ssh_timeout) or { return error('${host_name} installed boot receipt: ${err.msg()}') }
	if result.status != 0 {
		return error('${host_name} SSH installed boot receipt command exited with status ${result.status}')
	}
	lines := result.stdout.split_into_lines()
	if lines.len != 1 { return error('expected one SSH installed boot receipt') }
	receipt := json2.decode[trialboot.InstalledReceipt](lines[0], strict: true) or {
		return error('invalid SSH installed boot receipt')
	}
	return verify_installed_measurement(request, media, target, receipt)
}
