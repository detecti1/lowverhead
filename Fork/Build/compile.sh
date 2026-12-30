#!/bin/bash
# Compile a committed snapshot without access to any signing credentials.
set -euo pipefail
out=$1
shift
cd "$(dirname "$0")/../.."
progress="$PWD/Fork/Build/progress.py"
mkdir "$out/source"
echo "Build directory: $out"

case "${1:-HEAD}" in
  HEAD) git archive HEAD | tar -x -C "$out/source" ;;
  --worktree)
    # Match git archive: copy source files without macOS extended attributes.
    git ls-files -z --cached --others --exclude-standard |
      COPYFILE_DISABLE=1 tar --null -T - -cf - | tar -x -C "$out/source" ;;
  *) echo "Usage: $0 [HEAD|--worktree]" >&2; exit 2 ;;
esac
cd "$out/source"
if [[ ! -f Fork/Build/prepare.py || ! -x CollectorHelper/embed.sh ]]; then
  echo "Snapshot lacks Lowverhead build files. Use --worktree for uncommitted changes." >&2
  exit 1
fi
python3 Fork/Build/prepare.py
echo "Building unsigned Lowverhead.app for arm64"
xcodebuild -project Stats.xcodeproj -scheme Stats -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$out/DerivedData" \
  CODE_SIGNING_ALLOWED=NO DEVELOPMENT_TEAM= ARCHS=arm64 ONLY_ACTIVE_ARCH=NO build 2>&1 |
  tee "$out/build.log" | python3 -u "$progress" || {
    grep -m 10 -E '(^|: )error:' "$out/build.log" || tail -30 "$out/build.log"
    exit 1
}

app="$out/DerivedData/Build/Products/Release/Lowverhead.app"
resources="$app/Contents/Resources"
echo "[${SECONDS}s] Exporting menu bar icons"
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

args=(--package-path Collector --scratch-path "$out/.collector-build" -c release --arch arm64)
echo "[${SECONDS}s] Building LowverheadCollector for arm64"
swift build "${args[@]}" --product LowverheadCollector
bin=$(swift build "${args[@]}" --show-bin-path)
mkdir "$out/product"
mv "$app" "$out/product/Lowverhead.app"
install -m 755 "$bin/LowverheadCollector" "$out/product/LowverheadCollector"
cp "Stats/Supporting Files/Stats.entitlements" "$out/product/"
echo "[${SECONDS}s] Unsigned release ready"
