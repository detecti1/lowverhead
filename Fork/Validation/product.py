"""Check the unsigned output of Fork/Build/compile.sh against this checkout."""
import json
from pathlib import Path
import plistlib
import subprocess
import sys

from architectures import verify_arm64


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def check_info(path, **expected):
    info = plistlib.loads(path.read_bytes())
    for key, value in expected.items():
        require(info.get(key) == value, f"{path}: {key} expected {value!r}, found {info.get(key)!r}")
    return info


root = Path(__file__).resolve().parents[2]
product = Path(sys.argv[1])
app = product / "Lowverhead.app/Contents"
verify_arm64(app, product / "LowverheadCollector")
resources = app / "Resources"
identifier = "local.lowverhead.app"
info = check_info(app / "Info.plist", CFBundleIdentifier=identifier, CFBundleDisplayName="Lowverhead",
                  CFBundleName="Lowverhead", CFBundleExecutable="Lowverhead",
                  LowverheadRepositoryURL="https://github.com/detecti1/lowverhead")
require("Serhiy Mytrovtsiy" in info["NSHumanReadableCopyright"], "Missing upstream copyright")
require("SMPrivilegedExecutables" not in info and "TeamId" not in info, "Unexpected helper or team ID")
executable = (app / "MacOS/Lowverhead").read_bytes()
for marker in (b"--mount-path", b"--dmg-path", b"/usr/bin/hdiutil"):
    require(marker not in executable, f"Unexpected updater cleanup in app: {marker!r}")
permissions = plistlib.loads((product / "Stats.entitlements").read_bytes())
require("com.apple.security.application-groups" not in permissions, "Unexpected shared defaults group")

login = app / "Library/LoginItems/LaunchAtLogin.app"
check_info(login / "Contents/Info.plist", CFBundleIdentifier=identifier + ".LaunchAtLogin")
for pattern in ("*.app", "*.appex", "Remote.framework", "*.sh", "*.py", "LaunchServices", "LaunchDaemons"):
    for path in app.rglob(pattern):
        require(path == login, f"Unexpected bundled component: {path}")
for framework in (app / "Frameworks").glob("*.framework"):
    check_info(framework / "Resources/Info.plist", CFBundleIdentifier=f"{identifier}.{framework.stem}")

# The service is still a separate executable at this stage. Check the Mach
# service name in both peers, without starting or installing either one.
for peer in (product / "LowverheadCollector", app / "Frameworks/Kit.framework/Kit"):
    require(b"local.lowverhead.collector\0" in peer.read_bytes(), f"Missing collector service name in {peer}")

require((resources / (info["CFBundleIconFile"] + ".icns")).stat().st_size > 0, "Missing app icon")
for name, size in (("MenuBarIcon.png", 16), ("MenuBarIcon@2x.png", 32)):
    png = (resources / name).read_bytes()
    require(png.startswith(b"\x89PNG\r\n\x1a\n") and png[16:24] == size.to_bytes(4, "big") * 2,
            f"Expected {size}x{size} PNG: {name}")

locales = {p.parent.name for p in (root / "Stats/Supporting Files").glob("*.lproj/Localizable.strings")}
bundled = {p.parent.name for p in resources.glob("*.lproj/Localizable.strings")}
require(locales == bundled and "en.lproj" in bundled, f"Language bundle mismatch: {locales ^ bundled}")
overrides = json.loads((root / "Fork/Branding/Localizable.json").read_text())
for locale in sorted(bundled):
    path = resources / locale / "Localizable.strings"
    labels = plistlib.loads(subprocess.check_output(["plutil", "-convert", "binary1", "-o", "-", path]))
    language = path.parent.stem
    for key, value in overrides.get(language, overrides.get(language.split("-")[0], {})).items():
        require(labels.get(key) == value, f"{locale}: missing branding override for {key}")
    # Only current-app labels undergo the runtime replacement in Lowverhead.appLabel.
    for key in ("Stats Setup", "Welcome to Stats", "welcome_message", "Pause the Stats",
                "Resume the Stats", "Stats was updated to v"):
        require("Lowverhead" in labels.get(key, "").replace("Stats", "Lowverhead"), f"{locale}: {key}")
    credit = labels.get("Independent fork of Stats by Serhiy Mytrovtsiy", "")
    require("Stats" in credit and "Serhiy Mytrovtsiy" in credit, f"{locale}: missing upstream credit")

for source, name in (("LICENSE", "Stats"), ("Fork/Energy/macmon-LICENSE.txt", "macmon"),
                     ("Kit/lldb/LICENSE.txt", "LevelDB"), ("Kit/lldb/Snappy-LICENSE.txt", "Snappy")):
    path = resources / "Licenses" / f"{name}-LICENSE.txt"
    require(path.read_bytes() == (root / source).read_bytes(), f"License mismatch: {name}")
print(f"Verified Lowverhead identity, components, icons, {len(bundled)} locales and bundled licenses")
