#!/bin/bash
# Run on the unsigned staging bundle before signing the outer app.
set -euo pipefail
root=$1 contents="$2/Contents"
cd "$root"
args=(--package-path Collector --scratch-path "$root/.collector-build" -c release --arch arm64)
swift build "${args[@]}" --product LowverheadCollector
bin=$(swift build "${args[@]}" --show-bin-path)
mkdir -p "$contents/Helpers"
helper="$contents/Helpers/LowverheadCollector"
install -m 755 "$bin/LowverheadCollector" "$helper"
codesign -f -s - --options runtime --timestamp=none --identifier local.lowverhead.collector "$helper"
installer="$contents/Resources/manage-collector.sh"
install -m 644 CollectorHelper/manage.sh "$installer"
hash=$(codesign -dvvvv "$helper" 2>&1 | sed -n 's/^CDHash=//p' | grep -Ex '[0-9a-f]{40}')
plutil -insert LowverheadCollectorCDHash -string "$hash" "$contents/Info.plist"
for file in "$helper" "$installer"; do
    digest=$(shasum -a 256 "$file" | cut -d' ' -f1)
    key=LowverheadCollectorSHA256
    if [[ $file == "$installer" ]]; then key=LowverheadInstallerSHA256; fi
    plutil -insert "$key" -string "$digest" "$contents/Info.plist"
done
