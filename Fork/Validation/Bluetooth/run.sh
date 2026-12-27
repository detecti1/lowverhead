#!/bin/bash
set -euo pipefail
out=$(cd "${1:?Pass the Output directory of build.sh HEAD test}" && pwd -P)
products="$out/DerivedData/Build/Products/Release"
cd "$(dirname "$0")"
work=$(mktemp -d "$out/bluetooth.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/home"
xcrun swiftc -O -module-cache-path "$out/Modules" -F "$products" -Xcc -I"$out/source/Kit/lldb" \
  -Xlinker -rpath -Xlinker "$products" main.swift -o "$work/checks"
CFFIXED_USER_HOME="$work/home" "$work/checks"
