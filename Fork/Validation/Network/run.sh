#!/bin/bash
set -euo pipefail
products=$(cd "${1:?Pass the testable Xcode products directory}" && pwd -P)
cd "$(dirname "$0")/../../.."
if grep -iEn 'ip\.mac-stats\.com|publicIP|Public IP|\$addr\.public' Modules/Net/*.swift Fork/Network/*.swift; then
    echo "Unexpected public IP lookup or UI in Net" >&2
    exit 1
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/lowverhead-network.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
bundle="$work/Checks.app/Contents"
mkdir -p "$work/home/Library/Application Support" "$bundle/MacOS"
plutil -create xml1 "$bundle/Info.plist"
plutil -insert CFBundleIdentifier -string "local.lowverhead.network.$(uuidgen)" "$bundle/Info.plist"
plutil -insert CFBundleExecutable -string Checks "$bundle/Info.plist"
xcrun swiftc -module-cache-path "$work/Modules" -F "$products" -Xcc -I"$PWD/Kit/lldb" \
    -Xlinker -rpath -Xlinker "$products" -module-alias StatsNet=Net -module-alias StatsClock=Clock \
    Fork/Validation/Network/main.swift -o "$bundle/MacOS/Checks"
CFFIXED_USER_HOME="$work/home" "$bundle/MacOS/Checks"
