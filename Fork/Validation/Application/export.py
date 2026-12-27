"""Write paired 30-second segments to stdout and the verified window summary to stderr."""
import csv
import json
import statistics
import sys
from pathlib import Path

from run import APPS, COUNTERS, SERVICES, paired_samples, read_samples, report, stored_differences


def service_scope(record):
    if record.keys() == {"ps_cpu_s_only"}:
        return "ps CPU only"
    if "process_mJ" in record:
        return "reported separately"
    return "unmeasured"


def export(folder, stream):
    summary = json.loads((folder / "report.json").read_text())
    if summary["differences"] != [] or stored_differences(summary["settings"]):
        raise ValueError("Stored settings differ")
    if not all(summary["settings"][name]["version"] for name in APPS):
        raise ValueError("Missing application version")
    rows = read_samples(folder / "samples.csv")
    processes = summary["processes"]
    apps = paired_samples(rows, [processes[name]["pid"] for name in APPS])
    services = {app: service_scope(summary["results"].get(key, {})) for key, app in SERVICES.items()}
    lines = [
        "Stored values match for the checked keys. Verify effective settings manually.",
        "CPU and wakeups include reaped children. Other metrics cover only the main process.",
        "Services are excluded. The 30 s ranges show variation within this run."
    ]
    output = []
    for name, series in apps.items():
        steps = len(series) - 1
        if steps < 180 or steps % 30 or series[0]["birth"] != processes[name]["birth"]:
            raise ValueError(f"Incomplete window or changed process for {name}")
        totals = report(series, steps)
        if totals["seconds"] < 180:
            raise ValueError(f"Window shorter than 180 seconds for {name}")
        if totals != summary["results"][name]:
            raise ValueError(f"Mismatched report for {name}")
        segment_cpu = []
        for start in range(0, steps, 30):
            a, b = series[start], series[start + 30]
            deltas = {k: b[k] - a[k] for k in COUNTERS}
            segment_cpu.append(100 * (deltas["cpu_s"] + deltas["children_s"]) / deltas["elapsed"])
            memory = [r["footprint"] for r in series[start + 1:start + 31]]
            output.append([name, start, start + 30, *(round(d, 9) for d in deltas.values()),
                           round(statistics.mean(memory) / 2**20, 3)])
        cpu_seconds = sum(series[-1][k] - series[0][k] for k in ("cpu_s", "children_s"))
        lines.append(
            f"{name} {totals['seconds']:.3f} s, {totals['process_mJ']:.3f} mJ, "
            f"{totals['instructions_per_s']:.0f} instructions/s, {totals['cycles_per_s']:.0f} cycles/s, "
            f"{totals['idle']} idle and {totals['irq']} interrupt wakeups, "
            f"{totals['footprint_MiB']:.2f} MiB mean footprint, CPU {cpu_seconds:.3f} s, "
            f"{totals['cpu_with_children_pct']:.3f}% "
            f"(30 s range {min(segment_cpu):.3f}–{max(segment_cpu):.3f}%), service {services[name]}")
    writer = csv.writer(stream, lineterminator="\n")
    writer.writerow(["app", "start_step", "end_step", *COUNTERS, "mean_footprint_MiB"])
    writer.writerows(output)
    return "\n".join(lines)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: export.py FOLDER")
    try:
        print(export(Path(sys.argv[1]), sys.stdout), file=sys.stderr)
    except (OSError, csv.Error, ValueError, TypeError, KeyError, AttributeError, OverflowError):
        sys.exit("Export failed. Check report.json, samples.csv, matching preferences and output permissions.")
