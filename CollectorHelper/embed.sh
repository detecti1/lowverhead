#!/bin/bash
# Run on the unsigned staging bundle before signing the outer app.
set -euo pipefail
contents="$1/Lowverhead.app/Contents" identity=$2
[[ $identity =~ ^[0-9a-f]{40}$ ]] || exit 2
cd "$(dirname "$0")/.."
mkdir -p "$contents/Helpers"
helper="$contents/Helpers/LowverheadCollector"
install -m 755 "$1/LowverheadCollector" "$helper"
codesign -f -s "$identity" --options runtime --timestamp=none --identifier local.lowverhead.collector "$helper"
installer="$contents/Resources/manage-collector.sh"
install -m 644 CollectorHelper/manage.sh "$installer"
codesign --verify --strict -R="identifier \"local.lowverhead.collector\" and certificate leaf = H\"$identity\"" "$helper"
plutil -insert LowverheadSigningCertificate -string "$identity" "$contents/Info.plist"
for file in "$helper" "$installer"; do
    digest=$(shasum -a 256 "$file" | cut -d' ' -f1)
    key=LowverheadCollectorSHA256
    if [[ $file == "$installer" ]]; then key=LowverheadInstallerSHA256; fi
    plutil -insert "$key" -string "$digest" "$contents/Info.plist"
done
