#!/bin/bash
set -euo pipefail
out=$(cd "${1:?Pass the Output directory of build.sh HEAD test}" && pwd -P)
case ${2:-single} in
  single|cycle|alignment|staggered|rankings|resident|intervals|hotspots) ;;
  *) echo "Usage: $0 build-output [single|cycle|alignment|staggered|rankings|resident|intervals|hotspots]" >&2; exit 2 ;;
esac
products="$out/DerivedData/Build/Products/Release"
cd "$(dirname "$0")"
work=$(mktemp -d "$out/reader.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
bundle="$work/ReaderProbe.app/Contents"
mkdir -p "$work/home/Library/Application Support" "$bundle/MacOS" "$bundle/Resources"
cp "$products/Stats.app/Contents/Resources/Assets.car" "$bundle/Resources/"
plutil -create xml1 "$bundle/Info.plist"
plutil -insert CFBundleIdentifier -string "local.lowverhead.reader.$(uuidgen)" "$bundle/Info.plist"
plutil -insert CFBundleExecutable -string ReaderProbe "$bundle/Info.plist"
plutil -insert LSUIElement -bool true "$bundle/Info.plist"
aliases=()
if [[ -f $out/source/Fork/Integration/ProcessRankings.swift ]]; then
  aliases+=(-DLOWVERHEAD_RANKINGS Rankings.swift Intervals.swift)
elif [[ ${2:-single} == rankings || ${2:-single} == intervals ]]; then
  echo 'This check requires a Lowverhead integration build' >&2
  exit 2
fi
if [[ ${2:-single} == hotspots ]]; then
  aliases+=(-DLOWVERHEAD_HOTSPOTS Hotspots.swift)
fi
for framework in CPU GPU RAM Disk Net Battery Sensors Clock; do
  aliases+=(-module-alias "Stats$framework=$framework")
done
xcrun swiftc -O -module-cache-path "$out/Modules" -F "$products" -Xcc -I"$out/source/Kit/lldb" \
  -Xlinker -rpath -Xlinker "$products" "${aliases[@]}" Counters.swift Cycle.swift main.swift -o "$bundle/MacOS/ReaderProbe"
CFFIXED_USER_HOME="$work/home" "$bundle/MacOS/ReaderProbe" "${2:-single}"
