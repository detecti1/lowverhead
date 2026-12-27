"""Print only fixed, relative 30-second metrics from a completed paired run."""
import csv
import json
import statistics
import sys
from pathlib import Path

from run import APPS, COUNTERS, paired_samples, read_samples, report, stored_differences


def export(folder, stream):
    summary = json.loads((folder / "report.json").read_text())
    if summary["differences"] != [] or stored_differences(summary["settings"]):
        raise ValueError("Stored settings differ")
    if not all(summary["settings"][name]["version"] for name in APPS):
        raise ValueError("Missing application version")
    rows = read_samples(folder / "samples.csv")
    processes = summary["processes"]
    apps = paired_samples(rows, [processes[name]["pid"] for name in APPS])
    output = []
    for name, series in apps.items():
        steps = len(series) - 1
        if (steps < 180 or steps % 30 or series[0]["birth"] != processes[name]["birth"]
                or report(series, steps) != summary["results"][name]):
            raise ValueError(f"Incomplete or mismatched samples for {name}")
        for start in range(0, steps, 30):
            a, b = series[start], series[start + 30]
            deltas = [b[k] - a[k] for k in COUNTERS]
            memory = [r["footprint"] for r in series[start + 1:start + 31]]
            output.append([name, start, start + 30, *(round(d, 9) for d in deltas),
                           round(statistics.mean(memory) / 2**20, 3)])
    writer = csv.writer(stream, lineterminator="\n")
    writer.writerow(["app", "start_step", "end_step", *COUNTERS, "mean_footprint_MiB"])
    writer.writerows(output)


if __name__ == "__main__":
    export(Path(sys.argv[1]), sys.stdout)
