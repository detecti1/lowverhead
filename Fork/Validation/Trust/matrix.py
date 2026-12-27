"""Count both peers outside the uninstrumented transport, including XPC dispatch."""
import csv
import math
import os
from pathlib import Path
import re
import subprocess
import sys
import time

directory, label, pin, variant = sys.argv[1:]
work = Path(directory)
probe = work / "Lowverhead.app/Contents/MacOS/TrustProbe"
writer = csv.writer(sys.stdout, lineterminator="\n")
writer.writerow(("variant", "operation", "hz", "requests", "status", "role", "elapsed_s",
                 "cpu_ms", "instructions", "cycles", "irq", "idle", "energy_nj",
                 "footprint_bytes", "p50_ns", "p95_ns"))


def request(op):
    print(op, file=client.stdin, flush=True)
    fields = client.stdout.readline().split()
    if len(fields) != 2 or fields[0] not in (("ok", "restricted") if op == "ram" else ("ok",)):
        raise RuntimeError("Probe failed")
    return fields[0], int(fields[1])


def snapshot():
    data = subprocess.check_output([work / "counters", "0", str(client.pid), service], text=True)
    app, helper = csv.DictReader(data.splitlines())
    return app, helper


def window(op, hz, seconds):
    before = snapshot()
    start = time.monotonic()
    samples = []
    for i in range(hz * seconds):
        target = start + i / hz
        time.sleep(max(0, target - time.monotonic()))
        if time.monotonic() - target > 0.1:
            raise RuntimeError("Missed request deadline")
        samples.append(request(op))
    time.sleep(max(0, start + seconds - time.monotonic()))
    after = snapshot()
    elapsed = time.monotonic() - start
    if elapsed > seconds + 0.1 or len(set(status for status, _ in samples)) > 1:
        raise RuntimeError("Invalid measurement window")
    times = sorted(t for _, t in samples) or [0]
    for role, a, b in zip(("client", "service"), before, after):
        if a["birth"] != b["birth"]:
            raise RuntimeError("Process changed")
        cpu = round((float(b["cpu_s"]) - float(a["cpu_s"])) * 1000, 6)
        delta = [int(b[k]) - int(a[k]) for k in ("instructions", "cycles", "irq", "idle", "nJ")]
        if min(cpu, *delta) < 0:
            raise RuntimeError("Invalid counters")
        writer.writerow((variant, op, hz, len(samples), samples[0][0] if samples else "idle",
                         role, round(elapsed, 6), cpu, *delta, b["footprint"],
                         times[math.ceil(.5 * len(times)) - 1], times[math.ceil(.95 * len(times)) - 1]))
    sys.stdout.flush()


with subprocess.Popen([probe, label, pin], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as client:
    if client.stdout.readline().strip() != "ready":
        raise RuntimeError("Probe did not start")
    for _ in range(3):
        request("ping")
    job = subprocess.check_output(["launchctl", "print", f"gui/{os.getuid()}/{label}"], text=True)
    service = re.search(r"^\s*pid = (\d+)$", job, re.M)[1]
    window("idle", 0, 3)
    window("ping", 1, 10)
    window("ping", 4, 10)
    window("ram", 1, 5)
