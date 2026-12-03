#!/bin/sh
# Stage the signed Alpine CPython runtime for the Vinix desktop image.
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
exec "$repo/build-support/run-v-tool.sh" "$repo/build-support/stage-python-alpine.v" "$@"
