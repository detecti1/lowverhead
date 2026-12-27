#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=$(mktemp -d "${TMPDIR:-/tmp}/lowverhead-coverage.XXXXXXXX")
out=$(cd "$out" && pwd -P)
xcrun swiftc -package-name collector -O -module-cache-path "$out/cache" -module-name Collector -emit-module \
    -emit-module-path "$out/Collector.swiftmodule" -emit-library -static \
    Collector/Sources/Collector/*.swift -o "$out/libCollector.a"
xcrun swiftc -package-name collector -O -module-cache-path "$out/cache" -I "$out" -L "$out" -lCollector \
    Collector/Sources/LowverheadCollector/NetworkScanner.swift Fork/Validation/Network/coverage.swift \
    -o "$out/network-coverage"
echo "$out/network-coverage"
