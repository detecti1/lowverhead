#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ $EUID == 0 ]]; then
    echo "Run as a regular user" >&2
    exit 1
fi

domain="gui/$EUID"
label="local.lowverhead.validation.$(uuidgen)"
tmp=$(mktemp -d /private/tmp/lowverhead-xpc.XXXXXXXX)
loaded=false
cleanup() {
    local result=$?
    if "$loaded" || launchctl print "$domain/$label" >/dev/null 2>&1; then
        launchctl bootout "$domain/$label" || result=1
        for attempt in {1..30}; do
            launchctl print "$domain/$label" >/dev/null 2>&1 || break
            sleep 0.1
        done
        if launchctl print "$domain/$label" >/dev/null 2>&1; then
            echo "Failed to unload $domain/$label" >&2
            result=1
        else
            echo "unloaded: $domain/$label"
        fi
    fi
    rm -f "$tmp/first" "$tmp/second" "$tmp/server" "$tmp/job.plist"
    rmdir "$tmp"
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

build() {
    xcrun clang -arch arm64 -mmacosx-version-min=12.0 -fblocks -Wall -Wextra -Werror \
        -framework Security -framework CoreFoundation "$3" probe.c -o "$tmp/$1"
    codesign --force --sign - --options runtime --identifier "local.lowverhead.validation.$2" "$tmp/$1"
    codesign --verify --strict "$tmp/$1"
}
cdhash() {
    codesign -dvvvv "$tmp/$1" 2>&1 | sed -n 's/^CDHash=//p' | grep -Ex '[0-9a-f]{40}'
}
build first client '-DBUILD_NAME="first"'
build second client '-DBUILD_NAME="second"'
trusted=$(cdhash first)
other=$(cdhash second)
if [[ "$trusted" == "$other" ]]; then
    echo "Expected two distinct CDHashes" >&2
    exit 1
fi
build server server "-DTRUSTED_CLIENT=\"$trusted\""
server=$(cdhash server)

cat > "$tmp/job.plist" <<PLIST
<plist version="1.0">
<dict>
    <key>Label</key><string>$label</string>
    <key>ProgramArguments</key><array><string>$tmp/server</string><string>$label</string></array>
    <key>MachServices</key><dict><key>$label</key><true/></dict>
</dict>
</plist>
PLIST

launchctl bootstrap "$domain" "$tmp/job.plist"
loaded=true
launchctl print "$domain/$label" >/dev/null
"$tmp/first" "$label" "$server" | grep -Fx "accepted: logical CPU count matches"
"$tmp/second" "$label" "$server" | grep -Fx "rejected: code requirement mismatch, no data"
"$tmp/first" "$label" "$other" | grep -Fx "rejected: server signature mismatch"
"$tmp/first" "$label" "$server" | grep -Fx "accepted: logical CPU count matches"
