"""Sample already-running Lowverhead and Stats on macOS. No launch or configuration changes."""
import csv
import json
import math
import plistlib
import statistics
import subprocess
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
APPS = ("Stats", "Lowverhead")
SERVICES = {"local.lowverhead.collector", "eu.exelban.Stats.SMC.Helper"}


def inventory():
    peers = {}
    for line in subprocess.check_output(["ps", "-axo", "pid=,time=,comm="], text=True).splitlines():
        pid, cpu, path = line.strip().split(None, 2)
        exe = Path(path)
        if exe.name in APPS and path.endswith(f"/{exe.name}.app/Contents/MacOS/{exe.name}"):
            role = exe.name
        elif exe.name in SERVICES and exe.parent == Path("/Library/PrivilegedHelperTools"):
            role = exe.name
        elif "/Stats.app/Contents/PlugIns/" in path and exe.name == "WidgetsExtension":
            role = "Stats widget"
        else:
            continue
        if role in peers:
            raise SystemExit(f"Ambiguous process: {role}")
        minutes, seconds = cpu.split(":")
        peers[role] = (int(pid), int(minutes) * 60 + float(seconds), exe)
    if not set(APPS) <= peers.keys():
        raise SystemExit("Run one copy each of Stats and Lowverhead first")
    return peers


def settings(path):
    info = plistlib.loads((path.parents[1] / "Info.plist").read_bytes())
    prefs = Path.home() / "Library/Preferences" / (info["CFBundleIdentifier"] + ".plist")
    config = plistlib.loads(prefs.read_bytes()) if prefs.is_file() else {}
    allowed = ("state", "widget", "updateInterval", "updateTopInterval", "updateSMARTInterval",
               "updateICMPInterval", "processes", "hid", "unknown", "reader", "combinedProcesses")
    modules = ("CPU", "RAM", "Sensors", "GPU", "Network", "Battery", "Disk", "Bluetooth", "Clock")
    keys = {f"{m}_{k}" for m in modules for k in allowed}
    return dict(version=info["CFBundleShortVersionString"], stored={k: config[k] for k in sorted(keys & config.keys())})


def read_samples(path):
    with path.open() as src:
        return [{k: (float(v) if "." in v else int(v)) for k, v in row.items()} for row in csv.DictReader(src)]


def report(rows, steps):
    if [r["step"] for r in rows] != list(range(steps+1)) or len({r["birth"] for r in rows}) != 1:
        raise ValueError("Incomplete samples or process restarted")
    def delta(key):
        return rows[-1][key] - rows[0][key]
    duration = delta("elapsed")
    cpu = delta("cpu_s")
    intervals = []
    for a, b in zip(rows, rows[1:]):
        dt = b["elapsed"] - a["elapsed"]
        if not 0.5 < dt < 1.5:
            raise ValueError("Sampling gap, repeat the run")
        intervals.append((b["cpu_s"] - a["cpu_s"]) * 100 / dt)
    return dict(seconds=duration, cpu_pct=100*cpu/duration,
                cpu_with_children_pct=100*(cpu + delta("children_s"))/duration,
                median_pct=statistics.median(intervals), p95_pct=sorted(intervals)[math.ceil(.95*steps)-1],
                instructions_per_s=delta("instructions")/duration, cycles_per_s=delta("cycles")/duration,
                effective_GHz=delta("cycles")/cpu/1e9 if cpu else None,
                ipc=delta("instructions")/delta("cycles") if delta("cycles") else None,
                process_mJ=delta("nJ")/1e6, irq=delta("irq")+delta("child_irq"),
                idle=delta("idle")+delta("child_idle"),
                rss_MiB=statistics.mean(r["rss"] for r in rows)/2**20,
                footprint_MiB=statistics.mean(r["footprint"] for r in rows)/2**20)


def main(steps=180):
    folder = Path(tempfile.mkdtemp(prefix="lowverhead-pair-"))
    print(folder, flush=True)
    binary = folder / "counters"
    subprocess.run(["xcrun", "clang", "-O2", "-Wall", "-Werror", str(HERE / "counters.c"), "-o", binary], check=True)
    start = inventory()
    executables = {k: start[k][2].stat() for k in APPS}
    config = {name: settings(start[name][2]) for name in APPS}
    x, y = (c["stored"] for c in config.values())
    differences = sorted(k for k in x.keys() | y.keys() if x.get(k) != y.get(k))
    print("Stored setting differences:", differences, flush=True)
    order = [*APPS, *sorted(start.keys() - set(APPS))]
    data = folder / "samples.csv"
    with data.open("w") as out:
        subprocess.run([binary, str(steps), *(str(start[k][0]) for k in order)], stdout=out, check=True)
    end = inventory()
    if any(start[k][0] != end[k][0] or settings(end[k][2]) != config[k] for k in APPS):
        raise SystemExit("Main process or settings changed")
    for name, old in executables.items():
        new = end[name][2].stat()
        if (old.st_dev, old.st_ino, old.st_mtime_ns) != (new.st_dev, new.st_ino, new.st_mtime_ns):
            raise SystemExit(f"{name} was replaced during sampling")
    rows = read_samples(data)
    result = {}
    for name in sorted(start.keys() | end.keys()):
        if name not in start or name not in end or start[name][0] != end[name][0]:
            result[name] = {"unavailable": "process changed"}
            continue
        pid, previous, _ = start[name]
        samples = [r for r in rows if r["pid"] == pid]
        if samples:
            result[name] = report(samples, steps)
        else:
            result[name] = {"ps_cpu_s_only": round(end[name][1] - previous, 2)}
    payload = dict(settings=config, differences=differences, results=result)
    (folder / "report.json").write_text(json.dumps(payload, indent=2))
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
