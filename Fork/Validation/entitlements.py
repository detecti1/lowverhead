"""Check effective entitlements on the signed, unpacked application."""
from pathlib import Path
import plistlib
import subprocess
import sys


def check(component, expected):
    data = subprocess.check_output(["codesign", "-d", "--entitlements", "-", "--xml", component])
    actual = plistlib.loads(data) if data else {}
    if actual != expected:
        raise SystemExit(f"Unexpected entitlements on {component}: {actual!r}")


app = Path(sys.argv[1])
contents = app / "Contents"
check(app, {
    "com.apple.security.cs.disable-library-validation": True,
    "com.apple.security.personal-information.location": True,
})
check(contents / "Helpers/LowverheadCollector", {})
check(contents / "Library/LoginItems/LaunchAtLogin.app", {})
for framework in (contents / "Frameworks").glob("*.framework"):
    check(framework, {})
