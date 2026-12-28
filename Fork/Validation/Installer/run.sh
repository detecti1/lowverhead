#!/bin/bash
# Exercise the real transaction with private directories and stand-ins for root and launchd.
set -euo pipefail
[[ $EUID != 0 ]] || exit 1
cd "$(dirname "$0")/../../.."
app="$PWD/build/Lowverhead.app"
"$app/Contents/MacOS/Lowverhead" --collector-preflight
work=$(mktemp -d "${TMPDIR:-/tmp}/lowverhead-install-check.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
export TEST_ROOT="$work/Library"
mkdir -p "$TEST_ROOT/LaunchDaemons"
label=local.lowverhead.collector
binary=$TEST_ROOT/PrivilegedHelperTools/$label
plist=$TEST_ROOT/LaunchDaemons/$label.plist
script=$work/check
cat > "$script" <<'MOCK'
launchctl() {
    case $1 in
        print) [[ -e $TEST_ROOT/loaded ]] ;;
        bootstrap) [[ -f $3 ]] && touch "$TEST_ROOT/loaded" ;;
        bootout)
            if [[ -f $TEST_ROOT/delay ]]; then
                [[ ! -f $TEST_ROOT/stopping ]] || return 1
                touch "$TEST_ROOT/stopping"
            else
                rm "$TEST_ROOT/loaded"
                if [[ -f $TEST_ROOT/interrupt ]]; then kill -TERM "$$"; fi
            fi ;;
        *) return 1 ;;
    esac
}
sleep() {
    if [[ -e $TEST_ROOT/stopping && $i == 50 ]]; then
        rm "$TEST_ROOT/loaded" "$TEST_ROOT/stopping" "$TEST_ROOT/delay"
    fi
}
chown() { :; }
sudo() {
    shift 4
    if [[ $1 == /bin/cat ]]; then "$@"; return; fi
    [[ $2 == --collector-check ]] || return 1
    # Consume the failure only when the new job reaches its handshake.
    if [[ -e $TEST_ROOT/fail ]]; then
        rm "$TEST_ROOT/fail"
        return 1
    fi
}
MOCK
# Reject a changed fixture rather than accidentally using system paths or privilege escalation.
sed -e 's|/Library|"$TEST_ROOT"|g' -e 's/\$EUID == 0/\$EUID != 0/' \
    -e 's/$(stat -f %u "$1") == 0/$(stat -f %u "$1") == "$EUID"/' CollectorHelper/manage.sh >> "$script"
if grep -E '/Library|/usr/bin/sudo|/bin/launchctl' "$script"; then exit 1; fi
pin=$(plutil -extract LowverheadSigningCertificate raw "$app/Contents/Info.plist")
digest=$(plutil -extract LowverheadCollectorSHA256 raw "$app/Contents/Info.plist")
other=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
manage() { /bin/bash "$script" "$1" "${2:-$EUID}" "$app" "${3:-$pin}" "${4:-$digest}"; }
reject() { if manage "$@"; then echo "Unexpected success: $1" >&2; exit 1; fi; }
reject_handshake() {
    touch "$TEST_ROOT/fail"
    reject install
    [[ ! -e $TEST_ROOT/fail ]] || { echo "Install failed before handshake" >&2; exit 1; }
}
ln -s "$TEST_ROOT/LaunchDaemons" "$TEST_ROOT/PrivilegedHelperTools"
reject install
unlink "$TEST_ROOT/PrivilegedHelperTools"
reject_handshake
[[ -d $TEST_ROOT/PrivilegedHelperTools && $(stat -f %Lp "$TEST_ROOT/PrivilegedHelperTools") == 755 ]]
reject install "$EUID" "$pin" "$other$other"
reject install "$EUID" "$pin" "${other}${other:0:24}"
[[ ! -e $plist && ! -e $binary && ! -e $TEST_ROOT/loaded ]] || exit 1
manage install
[[ -e $TEST_ROOT/loaded && $(stat -f %Lp "$plist") == 644 && $(stat -f %Lp "$binary") == 755 ]] || exit 1
reject remove $((EUID + 1))
reject install "$EUID" "$other"
# Simulate upgrading a deployed legacy CDHash binding, including rollback.
# Some plutil versions insert at an array index even with -replace.
plutil -remove ProgramArguments.2 "$plist"
plutil -insert ProgramArguments.2 -string "$other" "$plist"
[[ $(plutil -extract ProgramArguments.3 raw "$plist") == "$EUID" ]] || exit 1
cp "$plist" "$work/previous"
# The simulated job never executes this file. Distinguish it from the upgrade.
printf 'legacy collector fixture\n' > "$work/previous-binary"
cp "$work/previous-binary" "$binary"
for reason in delay interrupt; do
    touch "$TEST_ROOT/$reason"
    reject install
    rm -f "$TEST_ROOT/$reason"
    [[ -e $TEST_ROOT/loaded && ! -e $TEST_ROOT/stopping ]]
    cmp "$plist" "$work/previous"
    cmp "$binary" "$work/previous-binary"
done
reject_handshake
cmp "$plist" "$work/previous"
cmp "$binary" "$work/previous-binary"
[[ -e $TEST_ROOT/loaded ]] || exit 1
manage install
cmp "$binary" "$app/Contents/Helpers/LowverheadCollector"
[[ $(plutil -extract ProgramArguments.2 raw "$plist") == "$pin" ]] || exit 1
manage remove
[[ ! -e $plist && ! -e $binary && ! -e $TEST_ROOT/loaded ]] || exit 1
ln -s "$work/previous" "$binary"
reject install
[[ -L $binary && -f $work/previous ]] || exit 1
echo 'Passed simulated install, rollback, upgrade, uninstall, owner, digest and symlink checks'
