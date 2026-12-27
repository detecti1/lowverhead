#!/bin/bash
# Called only by check.sh, once per test.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd /
mode=$1 uid=$2 source_dir=$3
shift 3
[[ $uid =~ ^[1-9][0-9]*$ && $source_dir =~ ^/private/tmp/lowverhead-build\.[[:alnum:]]+$ && $# == 4 ]]
if [[ $mode == system && $EUID == 0 ]]; then
    domain=system
    client=(/usr/bin/sudo -H -u "#$uid" --)
elif [[ $mode == gui && $EUID == "$uid" && $EUID != 0 ]]; then
    domain=gui/$uid
    client=(/usr/bin/env)
else
    exit 2
fi
label="local.lowverhead.ram.$(uuidgen)"
job=$domain/$label
work=$(mktemp -d /private/tmp/lowverhead-job.XXXXXXXX)
loaded=false
unload() {
    launchctl bootout "$job" || return 1
    for attempt in {1..50}; do
        if ! launchctl print "$job" >/dev/null 2>&1; then
            loaded=false
            echo "verified unload: $job"
            return 0
        fi
        sleep 0.1
    done
    return 1
}
cleanup() {
    local result=$?
    if "$loaded" || launchctl print "$job" >/dev/null 2>&1; then
        unload || { echo "Check $job and $work" >&2; exit 1; }
    fi
    rm -f "$work"/{Service,Service-B,Client,Client-B,job.plist}
    rmdir "$work"
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
for file in Service Client Service-B Client-B; do
    install -m 755 "$source_dir/$file" "$work/$file"
    digest=$(shasum -a 256 "$work/$file" | cut -d' ' -f1)
    [[ $digest == "$1" ]]
    codesign --verify --strict "$work/$file"
    shift
done
chmod 755 "$work"
hash() {
    codesign -dvvvv "$work/$1" 2>&1 | sed -n 's/^CDHash=//p' | grep -Ex '[0-9a-f]{40}'
}
[[ $(hash Client) != $(hash Client-B) && $(hash Service) != $(hash Service-B) ]]
start() {
    local suffix=$1
    cat > "$work/job.plist" <<PLIST
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array>
<string>$work/Service$suffix</string><string>$label</string>
<string>$(hash "Client$suffix")</string><string>$uid</string>
</array>
<key>MachServices</key><dict><key>$label</key><true/></dict>
</dict></plist>
PLIST
    chmod 644 "$work/job.plist"
    launchctl bootstrap "$domain" "$work/job.plist"
    loaded=true
}
ask() {
    "${client[@]}" "$work/Client$1" "$label" "$(hash "Service$2")" "$mode" "$3"
}
start ""
ask "" "" scan
ask -B "" reject-client
ask "" -B reject-server
launchctl kickstart -k "$job"
ask "" "" scan
if [[ $mode == system ]]; then
    for run in 1 2 3; do ask "" "" compare; done
fi
unload
start -B
ask "" -B reject-client
ask -B "" reject-server
ask -B -B scan
unload
start ""
ask "" "" scan
unload
