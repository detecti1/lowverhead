#!/bin/bash
# Build a committed revision without changing tracked resources or installing Stats.
set -euo pipefail
cd "$(dirname "$0")/../.."
progress="$PWD/Fork/Build/progress.py"
revision=$(git rev-parse --verify "${1:-HEAD}^{commit}")
case "${2:-release}" in
  release) args=(build) ;;
  test) args=(ENABLE_TESTABILITY=YES build-for-testing) ;;
  *) echo "Usage: $0 [revision] [release|test]" >&2; exit 2 ;;
esac
out=$(mktemp -d "${TMPDIR:-/tmp}/lowverhead-build.XXXXXX")
out=$(cd "$out" && pwd -P)
echo "Source: $revision"
echo "Output: $out"
mkdir "$out/source"
git archive "$revision" | tar -x -C "$out/source"
cd "$out/source"
if [[ ${2:-release} == test && -f Fork/Integration/ProcessRankings.swift && -f Tests/RAM.swift ]]; then
  # The upstream RAM test file only covers top parsing. Keep the Xcode file reference.
  echo "Excluding Tests/RAM.swift (legacy top parser) from the Lowverhead test build"
  : > Tests/RAM.swift
fi
# XCTest loads these frameworks into a host process, unlike the arm64 release.
host_arch=$(uname -m)
echo "Building ${2:-release} target for $host_arch"
xcodebuild -project Stats.xcodeproj -scheme Stats -configuration Release \
  -destination "platform=macOS,arch=$host_arch" -derivedDataPath "$out/DerivedData" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
  CODE_SIGN_ENTITLEMENTS= ARCHS="$host_arch" ONLY_ACTIVE_ARCH=YES "${args[@]}" 2>&1 |
  tee "$out/build.log" | python3 -u "$progress" || {
    grep -m 10 'error:' "$out/build.log" || tail -30 "$out/build.log"
    exit 1
}
products="$out/DerivedData/Build/Products/Release"
app="$products/Stats.app"
echo "[${SECONDS}s] Verifying Stats.app signature"
codesign --verify --deep --strict "$app"
echo "Build only (upstream bundle IDs): $app"
if [[ ${2:-release} == test ]]; then
  # Load the test bundle directly. Never launch the host with the user's Stats identity.
  mkdir "$out/home"
  echo "[${SECONDS}s] Running XCTest"
  CFFIXED_USER_HOME="$out/home" DYLD_FRAMEWORK_PATH="$products" \
    "$(xcrun -f xctest)" "$app/Contents/PlugIns/Tests.xctest" 2>&1 |
    tee "$out/xctest.log" | python3 -u "$progress" || {
    grep -E 'error:|failed' "$out/xctest.log" || tail -30 "$out/xctest.log"
    exit 1
  }
  # Older upstream snapshots have no Lowverhead preview test.
  if [[ -f Fork/Validation/Sensors/Preview.swift ]]; then
    echo "[${SECONDS}s] Building sensor preview"
    xcrun swiftc -target "$host_arch-apple-macosx$(sw_vers -productVersion)" \
      -F "$products" -I "$products" -I Kit/lldb -I Modules/Sensors \
      -framework Kit -framework Sensors Fork/Validation/Sensors/Preview.swift -o "$out/preview"
    echo "[${SECONDS}s] Running sensor preview"
    CFFIXED_USER_HOME="$out/home" DYLD_FRAMEWORK_PATH="$products" "$out/preview"
  fi
fi
echo "[${SECONDS}s] Validation complete"
