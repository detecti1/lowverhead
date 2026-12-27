#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out=${1:?Pass an empty build directory}
args=(--package-path ../Collector --scratch-path "$out/swift" -c release)
swift build "${args[@]}" --product Collector
bin=$(swift build "${args[@]}" --show-bin-path)
for target in Service Client; do
    flags=(-DNDEBUG)
    if [[ "$target" == Service ]]; then flags+=(-DSERVICE); fi
    xcrun clang -O2 -Wall -Wextra -Werror -fblocks "${flags[@]}" -c transport.c -o "$out/$target.o"
    xcrun swiftc -O -I "$bin" -I "$bin/Modules" -L "$bin" -lCollector -framework Security \
        -import-objc-header transport.h Report.swift "$target.swift" "$out/$target.o" -o "$out/$target"
    codesign -f -s - --options runtime --identifier "local.lowverhead.$target" "$out/$target"
    codesign --verify --strict "$out/$target"
done
# Same signing identifier, different code directory flags. Simulate a rebuild.
for target in Service Client; do
    cp "$out/$target" "$out/$target-B"
    codesign -f -s - --options runtime,hard --identifier "local.lowverhead.$target" "$out/$target-B"
    codesign --verify --strict "$out/$target-B"
done
