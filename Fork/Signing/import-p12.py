"""Import a pinned signing backup into an explicit keychain. Password via stdin."""
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def run(*args, data=None):
    return subprocess.run(args, input=data, check=True, stdout=subprocess.PIPE).stdout


def unpack(archive, password):
    pem = run("/usr/bin/openssl", "pkcs12", "-in", archive, "-nodes", "-passin", "stdin", data=password)
    cert = run("/usr/bin/openssl", "x509", data=pem)
    key = run("/usr/bin/openssl", "rsa", "-outform", "DER", data=pem)
    if run("/usr/bin/openssl", "x509", "-pubkey", "-noout", data=cert) != run(
            "/usr/bin/openssl", "rsa", "-inform", "DER", "-pubout", data=key):
        raise SystemExit("Signing key does not match the certificate")
    fingerprint = run("/usr/bin/openssl", "x509", "-noout", "-fingerprint", "-sha1", data=cert)
    pin = fingerprint.decode().split("=")[-1].replace(":", "").strip().lower()
    if not re.fullmatch("[0-9a-f]{40}", pin):
        raise SystemExit("Invalid certificate fingerprint")
    return cert, key, pin


def install(archive, password, expected, keychain):
    cert, key, pin = unpack(archive, password)
    if pin != expected:
        raise SystemExit("Unexpected signing certificate")
    with tempfile.TemporaryDirectory() as scratch:
        tool = Path(scratch) / "import-key"
        public = Path(scratch) / "signer.pem"
        public.write_bytes(cert)
        run("xcrun", "clang", "-Wno-deprecated-declarations", "-framework", "Foundation", "-framework",
            "Security", Path(__file__).with_name("import-key.m"), "-o", tool)
        run(tool, keychain, data=key)
        run("security", "add-certificates", "-k", keychain, public)
        if pin not in run("security", "find-identity", "-p", "codesigning", keychain).decode().lower():
            raise SystemExit("Signing identity unavailable after import")


if __name__ == "__main__":
    if len(sys.argv) != 4 or os.geteuid() == 0 or sys.stdin.isatty():
        raise SystemExit("Usage: import-p12.py file.p12 expected-fingerprint keychain < password-pipe")
    install(sys.argv[1], sys.stdin.buffer.readline().rstrip(b"\r\n"), sys.argv[2], sys.argv[3])
