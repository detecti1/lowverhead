#!/bin/bash
# Run under the logged-in user. Do not install or contact the system collector.
set -euo pipefail
[[ $EUID != 0 ]] || exit 2
cd "$(dirname "$0")/../../.."
here=$PWD/Fork/Validation/Trust
pin=$(Fork/Signing/identity.sh)
template="$PWD/build/Lowverhead.app"
codesign --verify --deep --strict -R="identifier \"local.lowverhead.app\" and certificate leaf = H\"$pin\"" "$template"
work=$(mktemp -d /private/tmp/lowverhead-trust.XXXXXXXX)
domain=gui/$EUID
label=local.lowverhead.validation.$(uuidgen)
job=$domain/$label
cleanup() {
    if launchctl print "$job" >/dev/null 2>&1; then
        launchctl bootout "$job"
        for attempt in {1..50}; do
            if ! launchctl print "$job" >/dev/null 2>&1; then break; fi
            sleep 0.1
        done
        if launchctl print "$job" >/dev/null 2>&1; then echo "Check $job and $work" >&2; exit 1; fi
        echo "Temporary job unloaded" >&2
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
mkdir "$work/Collector"
cp -R Collector/{Package.swift,Sources,Tests} "$work/Collector/"
variant=${1:-trace}
baseline=80a0a5a9a6f3d372ae683c20b313204999d6959c
case "$variant" in
    trace) python3 "$here/instrument.py" "$work/Collector" ;;
    A|B|C|D)
        # Swap only the two independent factors. Keep the probe and wire format fixed.
        if [[ $variant == A || $variant == C ]]; then
            git archive "$baseline" Collector/Sources/CollectorClient/CollectorClient.swift | tar -x -C "$work"
        fi
        if [[ $variant == A || $variant == B ]]; then
            git archive "$baseline" Collector/Sources/LowverheadCollector/{Service,ClientTrust}.swift | tar -x -C "$work"
        fi
        xcrun clang -O2 "$here/../Application/counters.c" -o "$work/counters"
        ;;
    *) exit 2 ;;
esac
args=(--package-path "$work/Collector" -c release)
swift build "${args[@]}" --product LowverheadCollector >&2
bin=$(swift build "${args[@]}" --show-bin-path)
cp "$bin/LowverheadCollector" "$work/Service"
swift build "${args[@]}" --product CollectorClient -Xswiftc -enable-testing >&2
app=$work/Lowverhead.app
ditto "$template" "$app"
xcrun swiftc -O -I "$bin" -I "$bin/Modules" -L "$bin" -lCollectorClient "$here/Probe.swift" -o "$work/Probe"
mv "$app/Contents/MacOS/Lowverhead" "$work/original"
mv "$work/Probe" "$app/Contents/MacOS/TrustProbe"
plutil -replace CFBundleExecutable -string TrustProbe "$app/Contents/Info.plist"
codesign -f -s "$pin" --options runtime --timestamp=none "$app"
codesign -f -s "$pin" --options runtime --timestamp=none -i local.lowverhead.collector "$work/Service"
codesign --verify --strict --deep "$app"
codesign --verify --strict "$work/Service"
cat > "$work/job.plist" <<PLIST
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array>
<string>$work/Service</string><string>$label</string>
<string>$pin</string><string>$EUID</string>
</array>
<key>MachServices</key><dict><key>$label</key><true/></dict>
<key>StandardOutPath</key><string>$work/trace</string>
</dict></plist>
PLIST
launchctl bootstrap "$domain" "$work/job.plist"
if [[ $variant == trace ]]; then
    python3 -B "$here/measure.py" "$work" "$label" "$pin"
else
    python3 -B "$here/matrix.py" "$work" "$label" "$pin" "$variant"
fi
