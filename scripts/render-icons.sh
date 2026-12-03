#!/bin/bash
# Regenerates Assets/ (app icon, iconset, icns, menu bar fallback) from the
# drawing code in App/Sources/MangoArt.swift.
set -e
cd "$(dirname "$0")/.."
BIN="$(mktemp -d)/render-icons"
swiftc -O -target arm64-apple-macos14.0 -framework AppKit \
  -o "$BIN" App/Sources/MangoArt.swift scripts/render-icons/main.swift
"$BIN" "$PWD/Assets"
iconutil -c icns Assets/Mango.iconset -o Assets/Mango.icns
echo "built Assets/Mango.icns"
