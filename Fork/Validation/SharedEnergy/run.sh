#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d "${TMPDIR:-/tmp}/lowverhead-energy.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
printf '#import <Foundation/Foundation.h>\n#import "Modules/Sensors/bridge.h"\n' > "$work/bridge.h"
xcrun swiftc -O -module-cache-path "$work/cache" -I ../../.. -import-objc-header "$work/bridge.h" \
    -lIOReport ../Sensors/Energy.swift main.swift -o "$work/energy"
"$work/energy"
