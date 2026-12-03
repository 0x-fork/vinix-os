#!/bin/sh
# Stage the signed Alpine Chromium runtime for the Vinix AArch64 desktop image.
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
exec "$repo/build-support/run-v-tool.sh" "$repo/build-support/stage-chromium-alpine.v" "$@"
