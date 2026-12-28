#!/bin/bash
# Run the local release checks on a clean, committed HEAD. Keep logs and
# disposable builds together. No installation or signing identity is needed.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=$(mktemp -d "${TMPDIR:-/tmp}/lowverhead-regression.XXXXXX")
out=$(cd "$out" && pwd -P)
echo "Output: $out"
export HOME="$out/home" CFFIXED_USER_HOME="$out/home" TMPDIR="$out/tmp"
mkdir "$HOME" "$TMPDIR" "$out/unsigned"

environment() {
  echo "macOS $(sw_vers -productVersion) ($(uname -m))"
  xcodebuild -version
  xcrun -f xctest
  if [[ $(uname -m) != arm64 ]]; then
    echo "Run on Apple Silicon without Rosetta."
    exit 1
  fi
}

snapshot() {
  local revision changes
  revision=$(git rev-parse --verify HEAD)
  echo "Commit: $revision"
  changes=$(git --no-optional-locks status --porcelain --untracked-files=normal)
  if [[ -n "$changes" ]]; then
    echo "Commit your changes or run from a clean checkout."
    exit 1
  fi
  # Both build scripts archive HEAD again. Give them a private, fixed HEAD
  # even if the developer switches branches during the tests.
  git init -q "$out/source"
  git -C "$out/source" fetch --quiet --no-tags --depth=1 "$PWD" "$revision"
  git -C "$out/source" checkout -q --detach "$revision"
}

xctest_and_preview() {
  # build.sh also supports older revisions where the preview test is optional.
  if [[ ! -f Fork/Validation/Sensors/Preview.swift ]]; then
    echo "Missing Fork/Validation/Sensors/Preview.swift"
    exit 1
  fi
  Fork/Validation/build.sh HEAD test
}

unsigned_build() {
  Fork/Build/compile.sh "$out/unsigned"
  local product="$out/unsigned/product"
  lipo "$product/Lowverhead.app/Contents/MacOS/Lowverhead" -verify_arch arm64
  lipo "$product/LowverheadCollector" -verify_arch arm64
}

failure=0
step() {
  local name=$1 log="$out/$1.log" start=$SECONDS result
  shift
  if (( failure )); then
    echo "SKIP $name (earlier failure)"
    return
  fi
  echo "RUN  $name ($log)"
  # Keep errexit active inside multi-command steps, including their pipelines.
  set +e
  (set -e; "$@") > "$log" 2>&1
  result=$?
  set -e
  if (( result )); then
    echo "FAIL $name ($((SECONDS - start))s, exit $result) $log"
    tail -20 "$log"
    failure=$result
    return
  fi
  echo "PASS $name ($((SECONDS - start))s)"
  case "$name" in
    environment|snapshot|xctest_and_preview) cat "$log" ;;
    smc) awk '/^Running /' "$log" ;;
    collector) awk '/Executed / {last=$0} END {print last}' "$log" ;;
  esac
}

step environment environment
step snapshot snapshot
if (( !failure )); then cd "$out/source"; fi
step i18n python3 Kit/scripts/i18n.py
step branding python3 Fork/Build/branding.py
step application_samples python3 -B Fork/Validation/Application/test_samples.py -v
step smc python3 Kit/scripts/run-smc-tests.py --read-only
step collector swift test --package-path Collector -c release
step xctest_and_preview xctest_and_preview
step menubar Fork/Validation/Menubar/run.sh "$out"/tmp/lowverhead-build.*
step history Fork/Validation/History/run.sh "$out"/tmp/lowverhead-build.*
step network Fork/Validation/Network/run.sh "$out"/tmp/lowverhead-build.*/DerivedData/Build/Products/Release
step rankings Fork/Validation/Readers/run.sh "$out"/tmp/lowverhead-build.* rankings
step unsigned_build unsigned_build
step product python3 Fork/Validation/product.py "$out/unsigned/product"

echo "SKIP optional diagnostics (run separately in a clean checkout)"
echo "  python3 Fork/Build/branding.py scan"
echo "  swiftlint lint --strict --no-cache"
echo "Out of scope: live sensors, signed packages, launchd, installation and performance measurements."
exit "$failure"
