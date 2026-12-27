"""Build and run the read-only sensor benchmark on Apple Silicon."""
from pathlib import Path
import re
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]


def sensor_keys(chip):
    # Use the current catalog, including platform unions and numbered keys.
    match = re.fullmatch(r"Apple ([MA]\d+)(?: (Pro|Max|Ultra))?", chip)
    if not match:
        raise SystemExit(f"Unsupported chip: {chip}")
    generation = match[1].lower()
    platforms = {"all", "apple", generation + "Gen", generation + (match[2] or "")}
    source = (ROOT / "Modules/Sensors/values.swift").read_text()
    catalog = source.split("internal let SensorsList: [Sensor] = [")[1].split("\n]")[0]
    keys = set()
    for line in catalog.splitlines():
        if not line.strip().startswith("Sensor("):
            continue
        row = re.search(r'Sensor\(key: "(.{4})".*platforms: (.*)\)', line)
        if not row:
            raise ValueError(line)
        if platforms.intersection(re.findall(r"\.(\w+)", row[2])):
            keys.update(row[1].replace("%", str(i)) for i in range(10))
    if not keys:
        raise ValueError("Empty sensor catalog")
    return sorted(keys)


with tempfile.TemporaryDirectory(prefix="lowverhead-sensors-") as directory:
    build = Path(directory)
    header = build / "bridge.h"
    header.write_text('#import <Foundation/Foundation.h>\n#import "Modules/Sensors/bridge.h"\n')
    binary = build / "sensors"
    subprocess.run([
        "xcrun", "swiftc", "-O", "-module-cache-path", build / "cache",
        "-I", ROOT, "-import-objc-header", header, "-lIOReport",
        ROOT / "SMC/smc.swift", HERE / "Energy.swift", HERE / "main.swift", "-o", binary,
    ], check=True)
    chip = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    print(chip, flush=True)
    raise SystemExit(subprocess.run([binary, *sensor_keys(chip)]).returncode)
