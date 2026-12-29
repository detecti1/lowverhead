"""Verify an unpacked Lowverhead release without executing target code."""
import hashlib
from pathlib import Path
import plistlib
import re
import subprocess
import sys


def verify(app, pin):
    if not re.fullmatch(r"[0-9a-f]{40}", pin):
        raise SystemExit("Invalid release certificate fingerprint")

    contents = app / "Contents"
    helper = contents / "Helpers/LowverheadCollector"
    installer = contents / "Resources/manage-collector.sh"
    for component, identifier in ((app, "local.lowverhead.app"), (helper, "local.lowverhead.collector")):
        requirement = f'identifier "{identifier}" and certificate leaf = H"{pin}"'
        subprocess.run(["codesign", "--verify", "--deep", "--strict", "--all-architectures",
                        "-R=" + requirement, component], check=True)

    for executable in (contents / "MacOS/Lowverhead", helper):
        subprocess.run(["lipo", executable, "-verify_arch", "arm64"], check=True)

    info = plistlib.loads((contents / "Info.plist").read_bytes())
    if info.get("LowverheadSigningCertificate") != pin:
        raise SystemExit("Embedded certificate fingerprint differs from the release signer")
    for path, key in ((helper, "LowverheadCollectorSHA256"), (installer, "LowverheadInstallerSHA256")):
        if hashlib.sha256(path.read_bytes()).hexdigest() != info.get(key):
            raise SystemExit(f"Embedded digest mismatch for {path.name}")
    installer.read_text(encoding="utf-8")


if __name__ == "__main__":
    verify(Path(sys.argv[1]), sys.argv[2])
