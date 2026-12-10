#!/bin/bash
set -euo pipefail
editor_dir=$(cd "$(dirname "$0")" && pwd)
cd "$editor_dir/.."
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/target}"
export MACOSX_DEPLOYMENT_TARGET=14.0
CFLAGS="${CFLAGS:-} -mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET" cargo build --locked -p onemd-mobile --lib --release
bridge="$editor_dir/.build/Notebook"
mkdir -p "$bridge"
library="$CARGO_TARGET_DIR/release/libonemd_mobile.a"
ln -sf "$library" "$bridge/libonemd_mobile.a"
./ios/bridge/generate-swift.sh "$library" "$bridge"
renderer="$editor_dir/Rendering"
resources="$editor_dir/.build/Resources/Rendering"
modules="$renderer/node_modules"
mkdir -p "$resources/prism"
if ! cmp -s "$renderer/package-lock.json" "$modules/.onemd-lock"; then
    npm ci --prefix "$renderer" --ignore-scripts --no-audit --no-fund
    cp "$renderer/package-lock.json" "$modules/.onemd-lock"
fi
cp "$renderer/render.html" "$renderer/setup.js" "$modules/mathjax/es5/tex-svg-full.js" "$modules/mermaid/dist/mermaid.min.js" "$resources/"
for library in mathjax mermaid prismjs; do
    cp "$modules/$library/LICENSE" "$resources/$library-LICENSE"
done
cp "$modules/prismjs/prism.js" "$resources/prism/"
for grammar in swift rust python json bash kotlin java typescript; do
    cp "$modules/prismjs/components/prism-$grammar.min.js" "$resources/prism/"
done
cd "$editor_dir"
xcodegen generate --quiet
xcodebuild -project OneMDMac.xcodeproj -scheme OneMDMac -configuration Debug -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath .build/mac -quiet build
