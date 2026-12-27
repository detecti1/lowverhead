#!/bin/bash
# Temporary user-domain check for the production transport. Never installs a daemon.
set -euo pipefail
[[ $EUID != 0 ]] || exit 2
cd "$(dirname "$0")"
work=$(mktemp -d /private/tmp/lowverhead-client.XXXXXXXX)
domain=gui/$EUID
label=local.lowverhead.collector.$(uuidgen)
job=$domain/$label
cleanup() {
    if launchctl print "$job" >/dev/null 2>&1; then
        launchctl kill SIGCONT "$job" 2>/dev/null || true
        launchctl bootout "$job"
        for attempt in {1..50}; do
            if ! launchctl print "$job" >/dev/null 2>&1; then break; fi
            sleep 0.1
        done
        if launchctl print "$job" >/dev/null 2>&1; then echo "Check $job and $work" >&2; exit 1; fi
        echo "Verified unload $job"
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
args=(--package-path ../Collector --scratch-path "$work/build" -c release)
swift build "${args[@]}" --product LowverheadCollector
bin=$(swift build "${args[@]}" --show-bin-path)
cp "$bin/LowverheadCollector" "$work/Service"
swift build "${args[@]}" --product CollectorClient -Xswiftc -enable-testing
app=$work/Probe.app
probe=$app/Contents/MacOS/Probe
mkdir -p "$app/Contents/"{MacOS,Resources}
cat > "$app/Contents/Info.plist" <<PLIST
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.lowverhead.probe</string>
<key>CFBundleExecutable</key><string>Probe</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
echo original > "$app/Contents/Resources/check"
xcrun swiftc -I "$bin" -I "$bin/Modules" -L "$bin" -lCollectorClient Probe.swift -o "$probe"
for file in "$app" "$work/Service"; do
    codesign -f -s - --options runtime "$file"
    codesign --verify --strict "$file"
done
cdhash() {
    codesign -dvvvv "$1" 2>&1 | sed -n 's/^CDHash=//p' | grep -Ex '[0-9a-f]{40}'
}
client=$(cdhash "$app")
service=$(cdhash "$work/Service")
cat > "$work/job.plist" <<PLIST
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array>
<string>$work/Service</string><string>$label</string>
<string>$client</string><string>$EUID</string>
</array>
<key>MachServices</key><dict><key>$label</key><true/></dict>
</dict></plist>
PLIST
launchctl bootstrap "$domain" "$work/job.plist"
"$probe" "$label" "$service" scan
"$probe" "$label" "$client" reject
launchctl kill SIGSTOP "$job"
"$probe" "$label" "$service" timeout
launchctl kill SIGCONT "$job"
"$probe" "$label" "$service" scan
echo changed > "$app/Contents/Resources/check"
[[ $(cdhash "$app") == "$client" ]]
"$probe" "$label" "$service" reject
codesign -f -s - --options runtime,hard "$app"
[[ $(cdhash "$app") != "$client" ]]
"$probe" "$label" "$service" reject
