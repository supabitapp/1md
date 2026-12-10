#!/bin/bash
set -euo pipefail
editor_dir=$(cd "$(dirname "$0")" && pwd)
mise -C "$editor_dir/.." run macos
args=(-a "$editor_dir/.build/mac/Build/Products/Debug/1md.app")
if [ -n "${ONEMD_DATA_DIR:-}" ]; then args+=(--env "ONEMD_DATA_DIR=$ONEMD_DATA_DIR"); fi
open "${args[@]}" "$@"
