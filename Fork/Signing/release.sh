#!/bin/bash
# Release job only. The app is tested in a later step after this keychain is gone.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
: "${RELEASE_CERTIFICATE_P12:?Missing base64 PKCS12}"
: "${RELEASE_CERTIFICATE_PASSWORD:?Missing PKCS12 password}"
: "${RELEASE_SIGNER_SHA1:?Missing public certificate fingerprint}"
[[ $RELEASE_SIGNER_SHA1 =~ ^[0-9a-f]{40}$ ]] || exit 2
package=$RELEASE_CERTIFICATE_P12
password=$RELEASE_CERTIFICATE_PASSWORD
unset RELEASE_CERTIFICATE_P12 RELEASE_CERTIFICATE_PASSWORD
work=$(mktemp -d "${TMPDIR:-/tmp}/lowverhead-release.XXXXXXXX")
keychain="$work/release.keychain-db"
cleanup() {
    local result=$?
    rm -f "$work/signing.p12" || result=1
    if [[ -f $keychain ]]; then security delete-keychain "$keychain" || result=1; fi
    rmdir "$work" || result=1
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
printf '%s' "$package" | /usr/bin/base64 -D > "$work/signing.p12"
unset package
unlock=$(/usr/bin/openssl rand -hex 32)
security create-keychain -p "$unlock" "$keychain"
security unlock-keychain -p "$unlock" "$keychain"
printf '%s\n' "$password" | python3 -B Fork/Signing/import-p12.py "$work/signing.p12" "$RELEASE_SIGNER_SHA1" "$keychain"
unset password
rm -f "$work/signing.p12"
security set-key-partition-list -S apple-tool:,apple: -s -k "$unlock" "$keychain" >/dev/null
unset unlock
Fork/Signing/sign.sh "$1" "$RELEASE_SIGNER_SHA1" "$keychain"
