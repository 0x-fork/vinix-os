// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module main

import hosttest
import os

// Linux builds the first three units as r8169 and supplies the Realtek PHY
// separately. Headers next to the C sources must come from the same archive.
const realtek_mac = 'drivers/net/ethernet/realtek/'
const units = [
	hosttest.EthernetUnit{realtek_mac + 'r8169_main.c', 'r8169'},
	hosttest.EthernetUnit{realtek_mac + 'r8169_firmware.c', 'r8169'},
	hosttest.EthernetUnit{realtek_mac + 'r8169_phy_config.c', 'r8169'},
	hosttest.EthernetUnit{'drivers/net/phy/realtek.c', 'realtek'},
]

fn main() {
	if os.args.len != 1 {
		eprintln('Usage: audit_r8169.v (optional CC and LINUXKPI_SOURCE_DIR environment variables)')
		exit(2)
	}
	exit(hosttest.audit_ethernet(hosttest.EthernetAudit{
		driver: 'r8169'
		units:  units
		files:  [realtek_mac + 'r8169.h', realtek_mac + 'r8169_firmware.h']
		config: ['CONFIG_PHYLIB', 'CONFIG_MDIO_BUS', 'CONFIG_FW_LOADER', 'CONFIG_CRC32', 'CONFIG_R8169',
			'CONFIG_REALTEK_PHY']
	}) or {
		eprintln(err.msg())
		2
	})
}
