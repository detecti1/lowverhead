#!/bin/bash
set -euo pipefail
out=$(cd "${1:?Pass the Output directory of build.sh HEAD test}" && pwd -P)
products="$out/DerivedData/Build/Products/Release"
cd "$(dirname "$0")"
work=$(mktemp -d "$out/menubar.XXXXXXXX")
bundle="$work/Preview.app/Contents"
mkdir -p "$work/home/Library/Application Support" "$bundle/MacOS" "$bundle/Resources"
cp "$products/Stats.app/Contents/Resources/Assets.car" "$bundle/Resources/"
# Test builds use upstream strings. Apply the release labels to the preview copy.
cp -R "$out/source/Stats/Supporting Files/"*.lproj "$bundle/Resources/"
PYTHONPATH="$out/source/Fork/Build" python3 -B -c \
  'from branding import apply_labels; from pathlib import Path; import sys; apply_labels(Path(sys.argv[1]))' "$bundle/Resources"
plutil -create xml1 "$bundle/Info.plist"
plutil -insert CFBundleIdentifier -string "local.lowverhead.preview.$(uuidgen)" "$bundle/Info.plist"
# The unbranded test framework initializes the upstream widget suite in Module.init.
plutil -insert TeamId -string "local.lowverhead.$(uuidgen)" "$bundle/Info.plist"
plutil -insert CFBundleExecutable -string Preview "$bundle/Info.plist"
plutil -insert LSUIElement -bool true "$bundle/Info.plist"
xcrun swiftc -O -module-cache-path "$out/Modules" -F "$products" -Xcc -I"$out/source/Kit/lldb" \
  -Xlinker -rpath -Xlinker "$products" -module-alias StatsCPU=CPU -module-alias StatsRAM=RAM -module-alias StatsNet=Net \
  -module-alias StatsSensors=Sensors Palette.swift CPUPopupChecks.swift NetworkPopupChecks.swift SensorPopupChecks.swift main.swift -o "$bundle/MacOS/Preview"
cd "$work"
CFFIXED_USER_HOME="$work/home" "$bundle/MacOS/Preview" --performance-test > control.log
grep -Fx 'performance-test check paused=true asleep=true pending=1' control.log
grep -F 'performance-test resume paused=false ' control.log
printf 'check\n' | CFFIXED_USER_HOME="$work/home" "$bundle/MacOS/Preview" "$out/source" | tee preview.log
if grep -q '^performance-test ' preview.log; then
  echo "Unexpected performance control during normal launch" >&2
  exit 1
fi
echo "Preview: $work"
