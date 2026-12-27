#!/bin/bash
# One-time, explicit enrollment. Never called by a build.
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
[[ $EUID != 0 ]] || exit 2
name="Lowverhead Local Signing"
dir="$HOME/Library/Application Support/Lowverhead/Signing"
login=$(security login-keychain | cut -d '"' -f2)
[[ -f $login ]] || { echo 'No login keychain' >&2; exit 1; }
if [[ -e "$dir/identity" ]] || security find-certificate -c "$name" "$login" >/dev/null 2>&1; then
    echo 'Existing Lowverhead signing identity. Refusing to generate another.' >&2
    exit 1
fi
mkdir -p "$dir"
work=$(mktemp -d /private/tmp/lowverhead-enroll.XXXXXXXX)
trap 'rm -f "$work/request.cnf" "$work/cert.pem" "$work/import-key"; rmdir "$work"' EXIT
xcrun clang -Wno-deprecated-declarations -framework Foundation -framework Security \
    "$(dirname "$0")/import-key.m" -o "$work/import-key"
cat > "$work/request.cnf" <<EOF
[req]
distinguished_name=dn
prompt=no
x509_extensions=signing
[dn]
CN=$name
[signing]
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
subjectKeyIdentifier=hash
EOF
# Only the public certificate goes to disk. The private key is non-extractable
# in the login keychain and only codesign is preauthorized to use it.
openssl req -x509 -newkey rsa:3072 -sha256 -nodes -days 3652 -config "$work/request.cnf" \
    -keyout /dev/stdout -out "$work/cert.pem" | openssl rsa -outform DER |
    "$work/import-key" "$login"
security add-certificates -k "$login" "$work/cert.pem"
# Apple's certificate requirement language and codesign use the SHA-1 fingerprint.
identity=$(openssl x509 -in "$work/cert.pem" -noout -fingerprint -sha1 |
    cut -d= -f2 | tr -d ':' | tr 'A-F' 'a-f' | grep -Ex '[0-9a-f]{40}')
security find-identity -p codesigning "$login" | grep -Fi "$identity" >/dev/null
( set -C; printf '%s\n' "$identity" > "$dir/identity" )
openssl x509 -in "$work/cert.pem" -noout -subject -dates
echo "Pinned $name in $dir/identity"
