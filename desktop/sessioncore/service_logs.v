// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (c) 2026 Alexander Medvednikov
module sessioncore

pub const service_log_lines = 200
pub const service_log_bytes = 16 * 1024
pub const service_log_header = 'vinix-service-log\t1\n'
pub const service_log_omitted = '[older output omitted]\n'
pub const service_log_report_format = 'report'
pub const service_log_report_header = 'vinix-service-log-report\t1\t'
pub const service_log_counts_format = 'counts'
pub const service_log_counts_header = 'vinix-service-log-counts\t1\t'

pub fn service_log_printable(byte u8) bool {
	return byte == `\n` || byte == `\t` || (byte >= 0x20 && byte <= 0x7e)
}
