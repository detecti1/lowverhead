#!/bin/bash
# Only sign the prepared product. Never run the application's code with CI secrets.
set -euo pipefail
cd "$(dirname "$0")/../.."
product=$1
identity=$2
[[ $identity =~ ^[0-9a-f]{40}$ ]] || exit 2
app="$product/Lowverhead.app"
# Sign inside out. embed.sh records the public signing identity in Info.plist.
sign=(codesign --force --sign "$identity" --options runtime --timestamp=none)
if [[ $# == 3 ]]; then sign+=(--keychain "$3"); fi
for component in "$app"/Contents/Frameworks/*.framework "$app/Contents/Library/LoginItems/LaunchAtLogin.app"; do
  "${sign[@]}" "$component"
done
"${sign[@]}" --identifier local.lowverhead.collector "$product/LowverheadCollector"
CollectorHelper/embed.sh "$product" "$identity"
codesign --verify --strict "$app/Contents/Helpers/LowverheadCollector"
"${sign[@]}" --entitlements "$product/Stats.entitlements" "$app"
codesign --verify --deep --strict -R="identifier \"local.lowverhead.app\" and certificate leaf = H\"$identity\"" "$app"
