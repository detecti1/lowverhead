#!/bin/bash
# Only run with trusted, locally built Release test products. Signs a disposable
# client of the installed service, never the upstream probe or the installed app.
set -euo pipefail
[[ $EUID != 0 && ( $# -eq 2 || $# -eq 1 ) ]] || { echo "Usage: $0 [upstream-test-output] fork-test-output" >&2; exit 2; }
up=$(cd "$1" && pwd -P)
fork=$(cd "${2:-$1}" && pwd -P)
cd "$(dirname "$0")/../../.."
work=$(mktemp -d /private/tmp/lowverhead-panels.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
pin=$(Fork/Signing/identity.sh)
for side in upstream fork; do
    if [[ $side == upstream && $# == 1 ]]; then continue; fi
    out=$up
    id=local.lowverhead.panels.$(uuidgen)
    args=()
    if [[ $side == fork ]]; then
        out=$fork
        args+=(-DLOWVERHEAD_RANKINGS)
    fi
    products=$out/DerivedData/Build/Products/Release
    app=$work/$side.app
    base=$app/Contents
    mkdir -p "$base/MacOS" "$base/Resources" "$base/Frameworks"
    cp "$products/Stats.app/Contents/Resources/Assets.car" "$base/Resources/"
    for lib in Kit CPU RAM Battery Net Sensors; do
        ditto "$products/Stats.app/Contents/Frameworks/$lib.framework" "$base/Frameworks/$lib.framework"
        if [[ $lib != Kit ]]; then args+=(-module-alias "Stats$lib=$lib"); fi
    done
    plutil -create xml1 "$base/Info.plist"
    plutil -insert CFBundleIdentifier -string "$id" "$base/Info.plist"
    plutil -insert CFBundleExecutable -string Panels "$base/Info.plist"
    plutil -insert CFBundlePackageType -string APPL "$base/Info.plist"
    plutil -insert LSUIElement -bool true "$base/Info.plist"
    xcrun swiftc -O -module-cache-path "$out/Modules" -F "$products" -Xcc -I"$out/source/Kit/lldb" \
        -Xlinker -rpath -Xlinker @executable_path/../Frameworks "${args[@]}" Fork/Validation/Readers/Counters.swift \
        Fork/Validation/Popups/{Single,main}.swift -o "$base/MacOS/Panels"
    if [[ $side == fork ]]; then
        plutil -insert LowverheadSigningCertificate -string "$pin" "$base/Info.plist"
        for target in "$base"/Frameworks/*.framework; do
            codesign -f -s "$pin" --options runtime --timestamp=none "$target"
        done
        # The enrolled self-signed leaf has no Apple Team ID. Match the app's
        # framework loading entitlement, without its location or group entitlements.
        plutil -create xml1 "$work/libraries.plist"
        plutil -insert 'com\.apple\.security\.cs\.disable-library-validation' -bool true "$work/libraries.plist"
        # Use the normal signed client role while keeping the preferences domain unique.
        codesign -f -s "$pin" --identifier local.lowverhead.app --options runtime --timestamp=none --entitlements "$work/libraries.plist" "$app"
        codesign --verify --deep --strict "$app"
        mkdir -p "$work/check/Library/Application Support"
        CFFIXED_USER_HOME="$work/check" "$base/MacOS/Panels" check 0 1
    fi
done
if [[ $# == 1 ]]; then
    python3 -B Fork/Validation/Popups/single.py "$work"
else
    python3 -B Fork/Validation/Popups/observe.py "$work"
fi
