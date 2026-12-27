#!/bin/bash
# Build a local arm64 application without installing it or starting any services.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(pwd -P)
identity=$(Fork/Signing/identity.sh)
out=$(mktemp -d "${TMPDIR:-/tmp}/lowverhead.XXXXXX")
out=$(cd "$out" && pwd -P)
mkdir "$out/source"
echo "Build directory: $out"

case "${1:-HEAD}" in
  HEAD) git archive HEAD | tar -x -C "$out/source" ;;
  --worktree)
    git ls-files -z --cached --others --exclude-standard |
      tar --null -T - -cf - | tar -x -C "$out/source" ;;
  *) echo "Usage: $0 [HEAD|--worktree]" >&2; exit 2 ;;
esac
cd "$out/source"
if [[ ! -f Fork/Build/prepare.py || ! -x CollectorHelper/embed.sh ]]; then
  echo "Snapshot lacks Lowverhead build files. Use --worktree for uncommitted changes." >&2
  exit 1
fi
python3 Fork/Build/prepare.py
xcodebuild -project Stats.xcodeproj -scheme Stats -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$out/DerivedData" \
  CODE_SIGNING_ALLOWED=NO DEVELOPMENT_TEAM= ARCHS=arm64 build > "$out/build.log" 2>&1 || {
    grep -m 10 -E '(^|: )error:' "$out/build.log" || tail -30 "$out/build.log"
    exit 1
}

app="$out/DerivedData/Build/Products/Release/Lowverhead.app"
resources="$app/Contents/Resources"
icon_tool="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
for scale in 1 2; do
  name=MenuBarIcon
  if [[ $scale == 2 ]]; then name=MenuBarIcon@2x; fi
  "$icon_tool" Fork/Branding/Lowverhead.icon --export-image --output-file "$resources/$name.png" \
    --platform macOS --rendition Default --width 16 --height 16 --scale "$scale" > /dev/null
done
mkdir "$resources/Licenses"
cp LICENSE "$resources/Licenses/Stats-LICENSE.txt"
cp Fork/Energy/macmon-LICENSE.txt "$resources/Licenses/"
cp Kit/lldb/LICENSE.txt "$resources/Licenses/LevelDB-LICENSE.txt"
cp Kit/lldb/Snappy-LICENSE.txt "$resources/Licenses/"

# Sign inside out. embed.sh records the public signing identity in Info.plist.
sign=(codesign --force --sign "$identity" --options runtime --timestamp=none)
for component in "$app"/Contents/Frameworks/*.framework "$app/Contents/Library/LoginItems/LaunchAtLogin.app"; do
  "${sign[@]}" "$component"
done
CollectorHelper/embed.sh "$out/source" "$app" "$identity"
codesign --verify --strict "$app/Contents/Helpers/LowverheadCollector"
"${sign[@]}" --entitlements "Stats/Supporting Files/Stats.entitlements" "$app"
codesign --verify --deep --strict -R="identifier \"local.lowverhead.app\" and certificate leaf = H\"$identity\"" "$app"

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
