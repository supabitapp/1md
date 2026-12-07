#!/bin/bash
set -eu
editor_dir=$(cd "$(dirname "$0")" && pwd)
sdk_version=$(xcrun --sdk macosx --show-sdk-version)
swift build --package-path "$editor_dir" -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$sdk_version"
bin_dir=$(swift build --package-path "$editor_dir" --show-bin-path)
bundle="$editor_dir/.build/1md.app"
mkdir -p "$bundle/Contents/MacOS"
cp "$bin_dir/1md" "$bundle/Contents/MacOS/"
cp "$editor_dir/Info.plist" "$bundle/Contents/"
renderer="$editor_dir/Rendering"
resources="$bundle/Contents/Resources/Rendering"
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
codesign --force --sign - "$bundle"
if [ "$#" -gt 0 ]; then
    open -a "$bundle" "$@"
else
    open "$bundle"
fi
