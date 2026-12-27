#!/bin/bash
# Print only the explicitly enrolled leaf. Never pick by name or fall back to ad hoc.
set -euo pipefail
file="$HOME/Library/Application Support/Lowverhead/Signing/identity"
if [[ ! -f $file ]]; then
    echo "No local signing identity. Run Fork/Signing/create.sh once on this Mac." >&2
    exit 1
fi
identity=$(cat "$file")
[[ $identity =~ ^[0-9a-f]{40}$ ]] || { echo "Invalid signing identity in $file" >&2; exit 1; }
login=$(/usr/bin/security login-keychain | cut -d '"' -f2)
# A self-signed leaf is deliberately not a system trust anchor.
if ! /usr/bin/security find-identity -p codesigning "$login" | grep -Fi "$identity" >/dev/null; then
    echo "Missing pinned code signing identity in the login keychain" >&2
    exit 1
fi
printf '%s\n' "$identity"
