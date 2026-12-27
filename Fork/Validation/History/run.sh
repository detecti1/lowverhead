#!/bin/bash
# Pass the output directory of build.sh HEAD test and optionally an older writer build.
set -euo pipefail
[[ $# == 1 || $# == 2 ]] || { echo "Usage: $0 test-build [older-writer-build]" >&2; exit 2; }
out=$1
work=$(mktemp -d "${TMPDIR:-/tmp}/lowverhead-history.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/home/Library/Application Support" "$work/tmp"
minute=$(( $(date +%s) / 60 * 60 - 600 ))

build() {
    local products="$1/DerivedData/Build/Products/Release"
    xcrun swiftc -O -module-cache-path "$work/Modules" -F "$products" -Xcc -I"$1/source/Kit/lldb" \
        -Xlinker -rpath -Xlinker "$products" "$(dirname "$0")/main.swift" -o "$work/probe"
}
probe() {
    HOME="$work/home" CFFIXED_USER_HOME="$work/home" TMPDIR="$work/tmp/" "$work/probe" "$1" "$minute"
}

build "${2:-$out}"
probe write
if [[ $# == 2 ]]; then build "$out"; fi
probe append
probe replay
