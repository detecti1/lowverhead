#!/bin/bash
# Passed by value to /bin/bash -c by the verified application. No persistent
# privileged installer. Only the signed, read-only collector can run as root.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077
cd /
[[ $EUID == 0 && $# == 5 ]] || exit 2
action=$1 uid=$2 app=$3 certificate=$4 digest=$5
[[ $action == install || $action == remove ]] || exit 2
[[ $uid =~ ^[1-9][0-9]*$ && $app == /*.app && $certificate =~ ^[0-9a-f]{40}$ && $digest =~ ^[0-9a-f]{64}$ ]] || exit 2
label=local.lowverhead.collector
job=system/$label
tools=/Library/PrivilegedHelperTools
jobs=/Library/LaunchDaemons
binary=$tools/$label
plist=$jobs/$label.plist
lock=$tools/.$label.lock
as_user=(sudo -H -u "#$uid" --)

safe_path() {
    [[ ! -L $1 && $(stat -f %u "$1") == 0 ]] && (( (8#$(stat -f %Lp "$1") & 022) == 0 ))
}
safe_path /Library || exit 1
for dir in "$tools" "$jobs"; do
    if [[ $action == install && ! -e $dir && ! -L $dir ]]; then
        mkdir -m 755 "$dir"
    fi
    [[ -d $dir ]] && safe_path "$dir" || { echo "Unsafe directory $dir" >&2; exit 1; }
done
shlock -p "$$" -f "$lock" || { echo 'Collector installation busy' >&2; exit 1; }
work=
phase=idle
loaded=false
registered() { launchctl print "$job" >/dev/null 2>&1; }
wait_unloaded() {
    for i in {1..50}; do
        if ! registered; then return 0; fi
        sleep 0.1
    done
    return 1
}
rollback() {
    # A pending bootout must finish before we can restore the old registration.
    if [[ $phase == stopping ]]; then
        wait_unloaded || return 1
        launchctl bootstrap system "$plist"
        return $?
    fi
    if registered; then
        launchctl bootout "$job" || return 1
        wait_unloaded || return 1
    fi
    for file in "$binary" "$plist"; do
        if [[ -f $work/${file##*/} ]]; then
            mv -f "$work/${file##*/}" "$file" || return 1
        else
            rm -f "$file" || return 1
        fi
    done
    if "$loaded"; then launchctl bootstrap system "$plist" || return 1; fi
}
cleanup() {
    local result=$?
    if [[ $phase != idle ]] && ! rollback; then
        echo "Could not restore $job. Backups at $work" >&2
        rm -f "$lock"
        exit 1
    fi
    if [[ -n $work ]]; then
        rm -f "$work"/{new,new.plist,"$label","$label.plist"}
        rmdir "$work"
    fi
    rm -f "$lock"
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

work=$(mktemp -d "$tools/.$label.XXXXXXXX")
if registered; then loaded=true; fi
for file in "$binary" "$plist"; do
    [[ ! -L $file ]] || exit 2
    if [[ -e $file ]]; then
        [[ -f $file ]] && safe_path "$file" || exit 1
        cp -p "$file" "$work/"
    fi
done
if [[ -f $plist ]]; then
    [[ $(plutil -extract Label raw "$plist") == "$label" ]] || exit 2
    [[ $(plutil -extract ProgramArguments.0 raw "$plist") == "$binary" ]] || exit 2
    [[ $(plutil -extract ProgramArguments.3 raw "$plist") == "$uid" ]] || {
        echo 'Collector belongs to another user' >&2; exit 1;
    }
elif "$loaded" || [[ -f $binary ]]; then
    echo "Unrecognized existing installation of $label" >&2
    exit 1
fi
if [[ $action == install ]]; then
    # Never read a user-controlled source with root's access rights.
    "${as_user[@]}" /bin/cat "$app/Contents/Helpers/LowverheadCollector" > "$work/new"
    [[ $(shasum -a 256 "$work/new" | cut -d' ' -f1) == "$digest" ]] || exit 2
    codesign --verify --strict -R="identifier \"$label\" and certificate leaf = H\"$certificate\"" "$work/new" || exit 1
    cat > "$work/new.plist" <<PLIST
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array>
<string>$binary</string><string>$label</string>
<string>$certificate</string><string>$uid</string>
</array>
<key>MachServices</key><dict><key>$label</key><true/></dict>
</dict></plist>
PLIST
    plutil -lint "$work/new.plist" >/dev/null
    chown root:wheel "$work/new" "$work/new.plist"
    chmod 755 "$work/new"
    chmod 644 "$work/new.plist"
fi
if "$loaded"; then
    phase=stopping
    launchctl bootout "$job" || { phase=idle; exit 1; }
    wait_unloaded || exit 1
fi
phase=replacing
if [[ $action == install ]]; then
    mv -f "$work/new" "$binary"
    mv -f "$work/new.plist" "$plist"
    launchctl bootstrap system "$plist" || exit 1
    # The unprivileged app verifies the live service identity. Roll back if it fails.
    "${as_user[@]}" "$app/Contents/MacOS/Lowverhead" --collector-check || exit 1
else
    rm -f "$plist" "$binary"
fi
phase=idle
echo "$action complete"
