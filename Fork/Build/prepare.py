"""Configure only the disposable source tree created by Fork/build.sh."""

from pathlib import Path
import json
import plistlib
import re
import shutil
import subprocess
import xml.etree.ElementTree as ET

if Path(".git").exists():
    raise SystemExit("Run Fork/build.sh instead of modifying the checkout")

project = Path("Stats.xcodeproj")
pbx = project / "project.pbxproj"
data = plistlib.loads(subprocess.check_output(["plutil", "-convert", "xml1", "-o", "-", pbx]))
objects = data["objects"]
targets = {t["name"]: t for t in objects.values() if t["isa"] == "PBXNativeTarget"}
app = targets["Stats"]

# Keep module names, the project and the scheme stable for upstream merges.
for target in targets.values():
    for config in objects[target["buildConfigurationList"]]["buildConfigurations"]:
        settings = objects[config]["buildSettings"]
        identifier = settings["PRODUCT_BUNDLE_IDENTIFIER"]
        settings["PRODUCT_BUNDLE_IDENTIFIER"] = identifier.replace("eu.exelban.Stats", "local.lowverhead.app", 1)
        if target is app:
            settings.update(PRODUCT_NAME="Lowverhead", PRODUCT_MODULE_NAME="Stats",
                            INFOPLIST_KEY_CFBundleDisplayName="Lowverhead",
                            MARKETING_VERSION="0.1.0", REGISTER_APP_GROUPS="NO")
        if target is targets["Kit"]:
            # Kit also ships a second copy of the original remote installer.
            settings["EXCLUDED_SOURCE_FILE_NAMES"] = "*.sh *.py"

# Retain the login item and local frameworks. Drop upstream installers,
# fan binaries, extension and menu icon generation (rendered separately).
for key in app["buildPhases"].copy():
    phase = objects[key]
    if ((phase["isa"] == "PBXCopyFilesBuildPhase"
         and phase["dstPath"] != "Contents/Library/LoginItems"
         and phase.get("name") != "Embed Frameworks")
            or phase.get("name") == "Generate menu bar icon"):
        app["buildPhases"].remove(key)
    else:
        phase["files"] = [f for f in phase["files"]
                          if objects[f].get("fileRef") != targets["Remote"]["productReference"]]
app["dependencies"] = [d for d in app["dependencies"]
                       if objects[objects[d]["target"]]["name"] not in ("WidgetsExtension", "Remote")]
pbx.write_bytes(plistlib.dumps(data))

scheme = project / "xcshareddata/xcschemes/Stats.xcscheme"
tree = ET.parse(scheme)
entries = tree.find("BuildAction/BuildActionEntries")
for entry in list(entries):
    if entry.find("BuildableReference").get("BlueprintName") == "Helper":
        entries.remove(entry)
tree.write(scheme, encoding="utf-8", xml_declaration=True)

resources = Path("Stats/Supporting Files")
info = resources / "Info.plist"
metadata = plistlib.loads(info.read_bytes())
del metadata["SMPrivilegedExecutables"], metadata["TeamId"]
metadata.update(CFBundleDisplayName="Lowverhead", CFBundleVersion="1")
info.write_bytes(plistlib.dumps(metadata))

# Setup and About load this asset by its internal name.
(resources / "Stats.icon").rename(resources / "Upstream.icon")
shutil.copytree("Fork/Branding/Lowverhead.icon", resources / "Stats.icon")

# A few locales translate the product name itself. Override only app labels,
# preserving credits, donation recipients and the original localization keys.
labels = json.loads(Path("Fork/Branding/Localizable.json").read_text())
for path in resources.glob("*.lproj/Localizable.strings"):
    locale = path.parent.stem
    overrides = labels.get(locale, labels.get(locale.split("-")[0], {}))
    if not overrides:
        continue
    source = path.read_text()
    for key, value in overrides.items():
        line = f'"{key}" = {json.dumps(value, ensure_ascii=False)};'
        source, count = re.subn(rf'^"{re.escape(key)}" = .*$', lambda _: line, source, flags=re.M)
        if count != 1:
            raise SystemExit(f"Review {key} in {path}")
    path.write_text(source)

# Ad Hoc builds cannot share the signed WidgetKit app group. Keep the
# optional defaults nil so module initialization never reads a team ID.
suite = r'UserDefaults(suiteName: "\(Bundle.main.object(forInfoDictionaryKey: "TeamId") as! String).eu.exelban.Stats.widgets")'
row = '''            PreferencesRow("macOS widgets", component: self.switchView(
                action: #selector(self.toggleSystemWidgetsUpdatesState),
                state: self.systemWidgetsUpdatesState
            ))
'''
settings = Path("Stats/Views/AppSettings.swift")
for path in [settings, Path("Kit/module/module.swift"), *Path("Modules").glob("*/widget.swift")]:
    source = path.read_text()
    if path == settings:
        if row not in source:
            raise SystemExit(f"Review WidgetKit settings in {path}")
        source = source.replace(row, "")
    path.write_text(source.replace(suite, "Optional<UserDefaults>.none"))

for folder in ("Stats", "Kit", "Modules"):
    for path in Path(folder).rglob("*.swift"):
        if '"TeamId"' in path.read_text() or "eu.exelban.Stats.widgets" in path.read_text():
            raise SystemExit(f"Review app group access in {path}")

# The app needs the upstream library-validation exception to load embedded
# locally signed frameworks (no Team ID). Never grant it to the collector.
entitlements = resources / "Stats.entitlements"
permissions = plistlib.loads(entitlements.read_bytes())
del permissions["com.apple.security.application-groups"]
entitlements.write_bytes(plistlib.dumps(permissions))
