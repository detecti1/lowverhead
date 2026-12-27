"""Time one trusted client separately from the parallel visibility experiment."""
import os
from pathlib import Path
import subprocess
import sys
import time

from observe import service

work = Path(sys.argv[1])
home = work / "single"
(home / "Library/Application Support").mkdir(parents=True)
with subprocess.Popen([work / "fork.app/Contents/MacOS/Panels", "single", "0", "1"],
                      env=dict(os.environ, CFFIXED_USER_HOME=str(home)), stdout=subprocess.PIPE, text=True) as probe:
    samples, rounds = [], []
    for line in probe.stdout:
        if line.startswith("POWER,"):
            rounds.append(line.strip())
        if line.strip() in ("READY", "END"):
            samples.append((time.monotonic(), *service()))
    if probe.wait() or len(rounds) != 6 or len(samples) != 2 or samples[0][1] != samples[1][1]:
        raise SystemExit("Single-client run invalid")
    a, b = samples
    print("service_elapsed_s,cpu_s,initial_rss_KiB,end_rss_KiB")
    print(round(b[0]-a[0], 3), round(b[2]-a[2], 2), a[3], b[3], sep=",")
    for row in rounds:
        print(row, file=sys.stderr)
