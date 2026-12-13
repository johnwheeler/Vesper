#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p .build
xcrun swiftc -O Scripts/Icon.swift -o .build/icon-tool
.build/icon-tool .build/Vesper.iconset
iconutil -c icns .build/Vesper.iconset -o Resources/Vesper.icns
