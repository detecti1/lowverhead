#!/bin/bash
# Temporary user-domain check for the production transport. Never installs a daemon.
set -euo pipefail
[[ $EUID != 0 ]] || exit 2
cd "$(dirname "$0")"
pin=$(../Fork/Signing/identity.sh)
work=$(mktemp -d /private/tmp/lowverhead-client.XXXXXXXX)
domain=gui/$EUID
label=local.lowverhead.collector.$(uuidgen)
job=$domain/$label
unload() {
    launchctl bootout "$job"
    for attempt in {1..50}; do
        if ! launchctl print "$job" >/dev/null 2>&1; then break; fi
        sleep 0.1
    done
    if launchctl print "$job" >/dev/null 2>&1; then echo "Check $job and $work" >&2; exit 1; fi
}
cleanup() {
    if launchctl print "$job" >/dev/null 2>&1; then
        launchctl kill SIGCONT "$job" 2>/dev/null || true
        unload
        echo "Verified unload $job"
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
# Count accepted connections and dispatched messages only in the disposable service.
# An unavailable reply or a timeout alone cannot establish that XPC blocked a sender.
mkdir "$work/Collector"
cp -R ../Collector/{Package.swift,Sources,Tests} "$work/Collector/"
sed -i '' '/xpc_connection_activate(peer)/i\
            print("peer"); fflush(stdout)
 /guard trust.accepts(message, from: sender)/i\
                print("request"); fflush(stdout)
' "$work/Collector/Sources/LowverheadCollector/Service.swift"
args=(--package-path "$work/Collector" -c release)
swift build "${args[@]}" --product LowverheadCollector
bin=$(swift build "${args[@]}" --show-bin-path)
cp "$bin/LowverheadCollector" "$work/Service"
swift build "${args[@]}" --product CollectorClient -Xswiftc -enable-testing
app=$work/Probe.app
probe=$app/Contents/MacOS/Probe
mkdir -p "$app/Contents/"{MacOS,Resources}
cat > "$app/Contents/Info.plist" <<PLIST
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.lowverhead.app</string>
<key>CFBundleExecutable</key><string>Probe</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
echo original > "$app/Contents/Resources/check"
build_probe() {
    xcrun swiftc -I "$bin" -I "$bin/Modules" -L "$bin" -lCollectorClient "$@" Probe.swift -o "$probe"
    codesign -f -s "$pin" --options runtime --timestamp=none "$app"
    codesign --verify --strict "$app"
}
cdhash() {
    codesign -dvvvv "$1" 2>&1 | sed -n 's/^CDHash=//p' | grep -Ex '[0-9a-f]{40}'
}
build_probe -Onone
first=$(cdhash "$app")
codesign -f -s "$pin" --options runtime --timestamp=none -i local.lowverhead.collector "$work/Service"
codesign --verify --strict "$work/Service"
wrong=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
# A non-root test job must reject a UID other than its own even before listening.
result=0
"$work/Service" "$label" "$pin" "$((EUID + 1))" || result=$?
[[ $result == 2 ]] || exit 1
start_service() {
    cat > "$work/job.plist" <<PLIST
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array>
<string>$work/Service</string><string>$label</string>
<string>$1</string><string>$EUID</string>
</array>
<key>StandardOutPath</key><string>$work/events</string>
<key>MachServices</key><dict><key>$label</key><true/></dict>
</dict></plist>
PLIST
    launchctl bootstrap "$domain" "$work/job.plist"
}
start_service "$pin"
"$probe" "$label" "$pin" scan
"$probe" "$label" "$wrong" reject
# One process and one client across a stalled reply, recovery and service replacement.
mkfifo "$work/requests" "$work/replies"
"$probe" "$label" "$pin" session < "$work/requests" > "$work/replies" &
client=$!
exec 3>"$work/requests" 4<"$work/replies"
request() {
    echo "$1" >&3
    read -r -t 10 response <&4
    [[ $response == "$1" ]]
}
lines=$(wc -l < "$work/events")
request parallel
burst=$(tail -n "+$((lines + 1))" "$work/events")
[[ $(grep -cx peer <<< "$burst") == 1 && $(grep -cx request <<< "$burst") == 16 ]]
echo "16 concurrent requests used one connection"
launchctl kill SIGSTOP "$job"
request timeout
launchctl kill SIGCONT "$job"
request ping
launchctl kickstart -k "$job"
request ping
request parallel
unload
start_service "$pin"
request ping
exec 3>&- 4<&-
wait "$client"
echo "Same client recovered after timeout, restart and re-registration"

# Same leaf and identifier, different executable, same launchd job.
build_probe -O
second=$(cdhash "$app")
[[ $second != "$first" ]] || exit 1
"$probe" "$label" "$pin" scan
echo "Two builds accepted by one service"
ditto "$app" "$work/Control.app"
control="$work/Control.app/Contents/MacOS/Probe"
service_pid() {
    launchctl print "$job" | sed -n 's/^[[:space:]]*pid = //p' | grep -Ex '[0-9]+'
}
expect_drop() {
    local lines
    lines=$(wc -l < "$work/events")
    "$1" "$label" "$pin" dropped
    [[ $(service_pid) == "$pid" ]]
    [[ $(tail -n "+$((lines + 1))" "$work/events") == peer ]] || {
        echo "Expected one peer and no dispatched request" >&2
        tail -6 "$work/events" >&2
        exit 1
    }
}
pid=$(service_pid)
grep -qx request "$work/events"
echo changed > "$app/Contents/Resources/check"
[[ $(cdhash "$app") == "$second" ]] || exit 1
"$probe" "$label" "$pin" reject
codesign -f -s "$pin" --options runtime --timestamp=none -i local.lowverhead.wrong "$app"
expect_drop "$probe"
"$control" "$label" "$pin" scan
[[ $(service_pid) == "$pid" ]]
codesign -f -s - --options runtime -i local.lowverhead.app "$app"
expect_drop "$probe"
"$control" "$label" "$pin" scan
[[ $(service_pid) == "$pid" ]]

# Reverse the pin mismatch too. Keep the real client, service and identifier signed
# as before, and change only the leaf the temporary job requires from senders.
unload
label=local.lowverhead.collector.$(uuidgen)
job=$domain/$label
: > "$work/events"
start_service "$wrong"
launchctl kickstart "$job"
pid=$(service_pid)
expect_drop "$control"
echo "Mismatched client pin rejected"
