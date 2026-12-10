#!/bin/bash
set -euo pipefail
library=$1
output=$2
mkdir -p "$output/Headers"
cargo run --locked -p onemd-mobile --features cli --bin onemd-bindgen -- generate "$library" --language swift --no-format --out-dir "$output"
mv "$output/onemd_mobileFFI.h" "$output/Headers/"
mv "$output/onemd_mobileFFI.modulemap" "$output/Headers/module.modulemap"
