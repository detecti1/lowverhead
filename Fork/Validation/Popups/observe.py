"""Launch each popup pair with isolated data. Print only numeric summaries."""
import csv
import os
from pathlib import Path
import subprocess
import sys
import time

FIELDS = ("side", "module", "phase", "seconds", "callbacks", "nonempty", "cpu_s", "children_s",
          "instructions", "cycles", "nJ", "irq", "idle", "initial_footprint", "end_footprint")
MODULES = ("CPU", "RAM", "Battery", "Network", "Sensors")
SIDES = ("upstream", "fork")


def service():
    path = "/Library/PrivilegedHelperTools/local.lowverhead.collector"
    peers = subprocess.check_output(["ps", "-axo", "pid=,time=,rss=,comm="], text=True)
    for line in peers.splitlines():
        pid, cpu, rss, binary = line.split(None, 3)
        if binary == path:
            minutes, sec = cpu.split(":")
            return pid, 60 * int(minutes) + float(sec), int(rss)
    raise SystemExit("No system collector")


def launch(work, seconds):
    jobs = {}
    start = time.time() + 8
    try:
        for module in MODULES:
            for side in SIDES:
                home = work / f"{side}-{module}"
                (home / "Library/Application Support").mkdir(parents=True)
                with (home / "probe.log").open("w") as log:
                    jobs[home] = subprocess.Popen(
                        [work / (side + ".app/Contents/MacOS/Panels"), module, str(start), str(seconds)],
                        env=dict(os.environ, CFFIXED_USER_HOME=str(home)), stdout=log, stderr=subprocess.STDOUT)
        end = start + seconds * 2 + 10
        checkpoints = [phase + tick for phase in (0, seconds + 3) for tick in range(0, seconds + 1, 30)]
        baseline = None
        while checkpoints or any(p.poll() is None for p in jobs.values()):
            for home, process in jobs.items():
                if process.poll() not in (None, 0):
                    failures = [line for line in (home / "probe.log").read_text().splitlines()
                                if line.startswith("Popup probe failed:")]
                    raise SystemExit(f"{home.name} exited {process.returncode} {failures}")
            if time.time() > end:
                raise SystemExit("Popup timeout")
            if checkpoints and time.time() >= start + checkpoints[0]:
                sample = service()
                if baseline is None:
                    baseline = sample
                if sample[0] != baseline[0]:
                    raise SystemExit("Collector restarted")
                print("SERVICE", checkpoints.pop(0), round(time.time() - start, 3),
                      round(sample[1] - baseline[1], 2), sample[2], sep=",", file=sys.stderr, flush=True)
            time.sleep(0.25)
        if checkpoints:
            raise SystemExit("Incomplete collector samples")
        rows = []
        for home, process in jobs.items():
            side, module = home.name.split("-")
            result = [line.split(",") for line in (home / "probe.log").read_text().splitlines()
                      if line.startswith("RESULT,")]
            if process.returncode or [r[1:3] for r in result] != [[module, "open"], [module, "closed"]]:
                raise SystemExit(f"Incomplete run for {home.name}")
            for row in result:
                if len(row) != len(FIELDS) or any(float(v) < 0 for v in row[3:]):
                    raise SystemExit(f"Invalid data for {home.name}")
                rows.append([side] + row[1:])
        writer = csv.writer(sys.stdout, lineterminator="\n")
        writer.writerow(FIELDS)
        writer.writerows(rows)
    finally:
        for p in jobs.values():
            if p.poll() is None:
                p.terminate()
            p.wait()


if __name__ == "__main__":
    launch(Path(sys.argv[1]), 180)
