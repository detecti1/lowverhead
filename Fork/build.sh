#!/bin/bash
# Build a local arm64 application without installing it or starting any services.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(pwd -P)
identity=$(Fork/Signing/identity.sh)
out=$(mktemp -d "${TMPDIR:-/tmp}/lowverhead.XXXXXX")
out=$(cd "$out" && pwd -P)
Fork/Build/compile.sh "$out" "$@"
cd "$out/source"
app="$out/product/Lowverhead.app"
Fork/Signing/sign.sh "$out/product" "$identity"
"$app/Contents/MacOS/Lowverhead" --collector-preflight

dest="$root/build/Lowverhead.app"
if [[ -L "$dest" || ( -d "$dest" && $(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist") != local.lowverhead.app ) ]]; then
  echo "Refusing to replace an unrelated application at $dest" >&2
  exit 1
fi
mkdir -p "$dest"
rsync -aI --delete "$app/" "$dest/"
codesign --verify --deep --strict "$dest"
codesign -d -r- "$dest" 2>&1
echo "Built $dest"
