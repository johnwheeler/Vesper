#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
config="${1:-release}"
export MACOSX_DEPLOYMENT_TARGET=26.0
args=(-c "$config")
VESPER_SCRATCH="${VESPER_SCRATCH:-}"
if [[ -n "$VESPER_SCRATCH" ]]; then args+=(--scratch-path "$VESPER_SCRATCH"); fi
swift build "$args[@]" --product Vesper
bin="$(swift build "$args[@]" --show-bin-path)"
out="${VESPER_DIST:-$PWD/dist/0.3}"
app="$out/Vesper.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Vesper" "$app/Contents/MacOS/Vesper"
if [[ "$config" == "release" ]]; then
    exe="$app/Contents/MacOS/Vesper"
    # Leave debug symbols in the compiler output, outside the distributable app.
    if codesign --display "$exe" >/dev/null 2>&1; then codesign --remove-signature "$exe"; fi
    xcrun strip -S -x "$exe"
fi
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/VST3-LICENSE.txt Resources/Vesper.icns "output/pdf/Vesper Quick Start.pdf" "$app/Contents/Resources/"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
echo "$app"
