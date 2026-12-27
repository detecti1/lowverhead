#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/lowverhead-energy-live.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
# Compile just the real, UI-independent pieces of Kit. Keep a frozen copy of
# the original ring algorithm for a point-by-point and timing comparison.
{
    echo 'import Foundation'
    echo 'extension Double {'
    sed -n '/^    func power(_ unit:/,/^}/p' Kit/extensions.swift
    sed -n '/^public struct DoubleValue {/,/^}/p' Kit/types.swift
    sed -n '/^public final class LineChartData {/,/^}/p' Kit/plugins/Charts.swift
    git show 623dbb9e:Kit/plugins/Charts.swift |
        sed -n '/^public final class LineChartData {/,/^}/p' | sed 's/LineChartData/OriginalChart/g'
} > "$work/Kit.swift"
xcrun swiftc -O -module-cache-path "$work/cache" -I Fork/Energy/IOReport \
    "$work/Kit.swift" Kit/plugins/Repeater.swift Fork/Energy/EnergyModel.swift \
    Fork/Validation/EnergyLive/main.swift -o "$work/live"
"$work/live"
