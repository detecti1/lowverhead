"""Apply Lowverhead labels to a temporary copy of the upstream translation tables."""
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


def apply_labels(resources):
    branding = Path(__file__).resolve().parent.parent / "Branding"
    labels = json.loads((branding / "Localizable.json").read_text())
    additions = json.loads((branding / "Strings.json").read_text())
    for path in resources.glob("*.lproj/Localizable.strings"):
        locale = path.parent.stem
        overrides = labels.get(locale, labels.get(locale.split("-")[0], {}))
        source = path.read_text()
        for key, value in overrides.items():
            line = f'"{key}" = {json.dumps(value, ensure_ascii=False)};'
            source, count = re.subn(rf'^"{re.escape(key)}" = .*$', lambda _: line, source, flags=re.M)
            if count != 1:
                raise SystemExit(f"Review {key} in {path}")
        for key, translations in additions.items():
            if re.search(rf'^"{re.escape(key)}"\s*=', source, re.M):
                raise SystemExit(f"Upstream already defines {key} in {path}")
            value = translations.get(locale, translations["en"])
            source += f'\n"{key}" = {json.dumps(value, ensure_ascii=False)};\n'
        path.write_text(source)


if __name__ == "__main__":
    root = Path(__file__).resolve().parents[2]
    with tempfile.TemporaryDirectory() as temp:
        resources = Path(temp) / "Stats/Supporting Files"
        for path in (root / "Stats/Supporting Files").glob("*.lproj/Localizable.strings"):
            target = resources / path.parent.name
            target.mkdir(parents=True)
            shutil.copy(path, target)
        apply_labels(resources)
        command = [sys.executable, root / "Kit/scripts/i18n.py"]
        if sys.argv[1:] == ["scan"]:
            # The upstream scanner searches for Swift files relative to the tables.
            for folder in ("Stats", "Kit", "Modules", "Widgets", "SMC", "LaunchAtLogin", "Fork"):
                for path in (root / folder).rglob("*.swift"):
                    relative = path.relative_to(root)
                    if folder == "Fork":
                        if "Validation" in relative.parts:
                            continue
                        relative = Path("Stats") / relative
                    target = Path(temp) / relative
                    target.parent.mkdir(parents=True, exist_ok=True)
                    target.symlink_to(path)
            command.append("scan")
        sys.exit(subprocess.call(command, cwd=temp))
