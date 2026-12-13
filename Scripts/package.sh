#!/bin/zsh
# Build a standalone handoff in a temporary staging folder. Never modify a running copy.
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p .build dist
stage="$(mktemp -d "$PWD/.build/handoff.XXXXXXXX")"
folder="$stage/Vesper 0.3"
source="$folder/Source"
mkdir -p "$source"
if [[ -f "$PWD/README.md" && -d "$PWD/Documentation" ]]; then
    docs="$PWD"
else
    docs="$PWD/.."
fi
if [[ "$#" == 1 ]]; then
    app="${1:A}"
else
    VESPER_DIST="$stage/product" Scripts/build.sh
    app="$stage/product/Vesper.app"
fi
/usr/bin/codesign --verify --strict --deep "$app"
/usr/bin/ditto "$app" "$folder/Vesper.app"
cp "output/pdf/Vesper Quick Start.pdf" "$folder/"
cp "$docs/README.md" "$folder/"
mkdir -p "$folder/Documentation"
for doc in "$docs"/Documentation/*.{txt,md}(N); do
    if [[ "${doc:t}" != "Brief.md" ]]; then cp "$doc" "$folder/Documentation/"; fi
done
/usr/bin/ditto "$docs/Documentation/Screens" "$folder/Documentation/Screens"

for item in Scripts Resources Sources Tests output; do
    /usr/bin/ditto "$item" "$source/$item"
done
cp Package.swift .swift-format .clang-format .gitignore .gitattributes "$source/"
arch="$(lipo -archs "$app/Contents/MacOS/Vesper")"
zip="Vesper-0.3-macOS-$arch.zip"
# Build and verify before publishing the archive to dist.
/usr/bin/ditto -c -k --norsrc --keepParent "$folder" "$stage/$zip"
/usr/bin/ditto -x -k "$stage/$zip" "$stage/unpacked"
unpacked="$stage/unpacked/Vesper 0.3"
/usr/bin/codesign --verify --strict --deep "$unpacked/Vesper.app"
cmp "output/pdf/Vesper Quick Start.pdf" "$unpacked/Vesper.app/Contents/Resources/Vesper Quick Start.pdf"
cmp Resources/VST3-LICENSE.txt "$unpacked/Vesper.app/Contents/Resources/VST3-LICENSE.txt"
unexpected="$(find "$unpacked" -type f \( -name '*.mid' -o -name '*.vesper' -o -name '*.aif*' -o -name '*.wav' -o -name '*.m4a' -o -name '*.mp4' \) -print -quit)"
if [[ -n "$unexpected" ]]; then
    echo "Unexpected media or project in release" >&2
    exit 1
fi
mv "$stage/$zip" "dist/$zip"
(cd dist && /usr/bin/shasum -a 256 "$zip" > "$zip.sha256")
echo "Packaged $PWD/dist/$zip"
echo "Verified extraction in $unpacked"
