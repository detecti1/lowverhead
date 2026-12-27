"""Print only fixed, relative 30-second metrics from a completed paired run."""
import csv
import json
import statistics
import sys
from pathlib import Path

from run import APPS, read_samples, report

COUNTERS = ("elapsed", "cpu_s", "children_s", "instructions", "cycles", "nJ",
            "irq", "child_irq", "idle", "child_idle")


def export(folder, stream):
    summary = json.loads((folder / "report.json").read_text())
    if summary["differences"]:
        raise ValueError("Stored settings differ")
    rows = read_samples(folder / "samples.csv")
    # counters.c samples the two main applications first, in APPS order.
    pids = [r["pid"] for r in rows if r["step"] == 0][:len(APPS)]
    if len(set(pids)) != len(APPS):
        raise ValueError("Missing application")
    output = []
    for name, pid in zip(APPS, pids):
        series = [r for r in rows if r["pid"] == pid]
        steps = len(series) - 1
        if steps < 180 or steps % 30 or report(series, steps) != summary["results"][name]:
            raise ValueError(f"Incomplete or mismatched samples for {name}")
        for start in range(0, steps, 30):
            a, b = series[start], series[start + 30]
            deltas = [b[k] - a[k] for k in COUNTERS]
            if min(deltas) < 0:
                raise ValueError(f"Counter reset for {name}")
            memory = [r["footprint"] for r in series[start + 1:start + 31]]
            output.append([name, start, start + 30, *(round(d, 9) for d in deltas),
                           round(statistics.mean(memory) / 2**20, 3)])
    writer = csv.writer(stream, lineterminator="\n")
    writer.writerow(["app", "start_step", "end_step", *COUNTERS, "mean_footprint_MiB"])
    writer.writerows(output)


if __name__ == "__main__":
    export(Path(sys.argv[1]), sys.stdout)
