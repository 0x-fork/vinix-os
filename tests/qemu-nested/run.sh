#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$here/../.." && pwd)
export VMODULES="$repo/tests/hardware-platform:$repo/tools:${VMODULES:-$HOME/.vmodules}"
exec "$repo/build-support/run-v-tool.sh" "$here/run.v" "$@"
