#!/bin/bash
# Run against the Release products of either an upstream or a fork build.sh snapshot.
set -euo pipefail
out=$(cd "${1:?Pass the Output directory of Fork/Validation/build.sh}" && pwd -P)
products="$out/DerivedData/Build/Products/Release"
cd "$(dirname "$0")"
work=$(mktemp -d "$out/drawing.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
bundle="$work/Drawing.app/Contents"
mkdir -p "$work/home/Library/Application Support" "$bundle/MacOS" "$bundle/Resources"
cp "$products/Stats.app/Contents/Resources/Assets.car" "$bundle/Resources/"
cp -R "$out/source/Stats/Supporting Files/"*.lproj "$bundle/Resources/"
plutil -create xml1 "$bundle/Info.plist"
plutil -insert CFBundleIdentifier -string "local.lowverhead.drawing.$(uuidgen)" "$bundle/Info.plist"
plutil -insert CFBundleExecutable -string Drawing "$bundle/Info.plist"
plutil -insert LSUIElement -bool true "$bundle/Info.plist"
xcrun swiftc -O -target arm64-apple-macos12.0 -module-cache-path "$out/Modules" \
    -F "$products" -Xcc -I"$out/source/Kit/lldb" -Xlinker -rpath -Xlinker "$products" \
    bench.swift -o "$bundle/MacOS/Drawing"
HOME="$work/home" CFFIXED_USER_HOME="$work/home" "$bundle/MacOS/Drawing" "$out/source"
