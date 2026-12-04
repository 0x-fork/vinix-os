// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hwhost
import os

fn main() {
	suite := hwhost.Suite{
		name:         'remote-screen-sharing'
		guest:        'tests/remote-screen-sharing/guest'
		guest_flags:  ['-enable-globals', '-manualfree']
		module_paths: ['.']
		scenarios:    [hwhost.Scenario{
			name:     'screen-sharing'
			about:    'same-account Unix peer credentials, local consent, clipboard, audio and framebuffer revocation'
			arches:   ['aarch64', 'x86_64']
			qemu: ['-audiodev', 'wav,id=shareaudio,path={state}/viewer.wav,out.frequency=48000']
			qemu_aarch64: ['-device', 'virtio-sound-device,audiodev=shareaudio,streams=1']
			qemu_x86_64: ['-device', 'intel-hda', '-device', 'hda-output,audiodev=shareaudio,mixer=off']
			sounds: [hwhost.Sound{ file: 'viewer.wav', levels: [7000], frames: 4000 }]
			required: ['HWTEST START screen-sharing', 'HWTEST STEP screen-sharing clipboard send canceled',
				'HWTEST STEP screen-sharing pending viewer EOF woke consent',
				'HWTEST STEP screen-sharing handshake completed once after ServerInit',
				'HWTEST STEP screen-sharing approved framebuffer resize closed one grant and allowed a fresh viewer',
				'HWTEST STEP screen-sharing recorded distinct approved handshake and write deadlines',
				'HWTEST STEP screen-sharing recorded one approved protocol rejection',
				'HWTEST STEP screen-sharing retained approved session end and display handoff stops',
				'HWTEST STEP screen-sharing control expired with video still active',
				'HWTEST STEP screen-sharing timed view expired and revoked transfers',
				'HWTEST STEP screen-sharing limited an active view once and expired the same connection',
				'HWTEST STEP screen-sharing shortened a timed view to five minutes and revoked transfers at the new deadline',
				'HWTEST STEP screen-sharing local countdown matched both grant deadlines',
				'HWTEST STEP screen-sharing countdown matched invitation and consent deadlines',
				'HWTEST STEP screen-sharing paused video, preserved independent consent, and closed a partial frame',
				'HWTEST STEP screen-sharing withheld private pixels and preserved manual video pause',
				'HWTEST STEP screen-sharing canceled all transfers and kept the timed viewer',
				'HWTEST STEP screen-sharing clipboard receive canceled and discarded',
				'HWTEST STEP screen-sharing clipboard writes completed once',
				'HWTEST STEP screen-sharing approved clipboard and file transfers expired',
				'HWTEST STEP screen-sharing approved incomplete audio expired',
				'HWTEST STEP screen-sharing audio played and revoked',
				'HWTEST PASS screen-sharing']
			ending:   .poweroff
			timeout:  60
		}]
	}
	exit(hwhost.run_suite(suite, os.args[1..], @FILE))
}
