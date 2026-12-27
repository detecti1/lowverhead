#!/bin/bash
# The test job is never copied to a LaunchDaemons or LaunchAgents directory.
set -euo pipefail
[[ $EUID != 0 ]] || { echo "Start as a regular user" >&2; exit 2; }
case ${1:-gui} in
    gui|system) domain=${1:-gui} ;;
    *) echo "Usage: $0 [gui|system]" >&2; exit 2 ;;
esac
cd "$(dirname "$0")"
build=$(mktemp -d /private/tmp/lowverhead-build.XXXXXXXX)
trap 'rm -rf "$build"' EXIT
./build.sh "$build"
files=(Service Client Service-B Client-B)
hashes=()
for file in "${files[@]}"; do
    hashes+=("$(shasum -a 256 "$build/$file" | cut -d' ' -f1)")
done
if [[ $domain == gui ]]; then
    /bin/bash lifecycle.sh "$domain" "$EUID" "$build" "${hashes[@]}"
else
    # Pass the reviewed script and expected digests as values, not writable paths.
    /usr/bin/osascript - "$EUID" "$build" "${hashes[@]}" "$(cat lifecycle.sh)" <<'SCRIPT'
on run args
    set command to "/bin/bash -c " & quoted form of item 7 of args & " validation system"
    repeat with i from 1 to 6
        set command to command & " " & quoted form of item i of args
    end repeat
    return do shell script command with administrator privileges
end run
SCRIPT
fi
