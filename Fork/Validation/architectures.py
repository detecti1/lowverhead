"""Check the release binaries before signing and after unpacking."""
import subprocess


def verify_arm64(contents, helper):
    binaries = [
        contents / "MacOS/Lowverhead",
        contents / "Library/LoginItems/LaunchAtLogin.app/Contents/MacOS/LaunchAtLogin",
        helper,
    ]
    for framework in (contents / "Frameworks").glob("*.framework"):
        binaries.append(framework / framework.stem)
    for binary in binaries:
        archs = subprocess.check_output(["lipo", "-archs", binary], text=True).strip()
        if archs != "arm64":
            raise SystemExit(f"{binary}: expected arm64 only, found {archs}")
    print(f"Verified {len(binaries)} arm64 release binaries")
