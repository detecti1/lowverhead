"""Serialized calls to the same job, changing only client order or operation."""
import csv
from pathlib import Path
import statistics
import subprocess
import sys
import time

work, label, pin = sys.argv[1:]
probe = Path(work) / "Lowverhead.app/Contents/MacOS/TrustProbe"
peers = []
writer = csv.writer(sys.stdout, lineterminator="\n")
writer.writerow(("phase", "index", "client", "status", "roundtrip_ns", "trust_ns", "static_ns",
                 "handler_ns", "service_ns", "footprint_bytes", "instructions", "irq", "idle"))
count = 0


def send(peer, operation):
    p = peers[peer]
    print(operation, file=p.stdin, flush=True)
    fields = p.stdout.readline().split()
    if len(fields) != 2 or fields[0] not in ("ok", "restricted"):
        raise RuntimeError("Probe failed or connection closed")
    return fields[0], int(fields[1])


def window(name, pattern, hz, operation="ping"):
    global count
    # Each measured interval ends at the next message, including the tail of
    # the previous reply and the service's own one-line measurement overhead.
    send(0, "ping")
    count += 1
    start = time.monotonic()
    responses = []
    for i, peer in enumerate(pattern + [pattern[-1]]):
        target = start + i / hz
        time.sleep(max(0, target - time.monotonic()))
        if time.monotonic() - target > 0.1:
            raise RuntimeError("Missed request deadline")
        responses.append(send(peer, operation if i < len(pattern) else "ping"))
    trace = (Path(work) / "trace").read_text().splitlines()
    if len(trace) != count + len(responses):
        raise RuntimeError("Incomplete or unexpected requests")
    rows = [list(map(int, r.split(","))) for r in trace[count:]]
    count = len(trace)
    cpu = []
    for i, peer in enumerate(pattern):
        a, b = rows[i:i + 2]
        deltas = [b[j] - a[j] for j in (0, 5, 6, 7)]
        if min(deltas) < 0 or not 0 <= a[2] <= a[1] <= deltas[0]:
            raise RuntimeError("Invalid counter delta")
        writer.writerow((name, i, peer, *responses[i], *a[1:4], deltas[0], a[4], *deltas[1:]))
        cpu.append(deltas[0] / 1e6)
    sys.stdout.flush()
    print(name, "requests", len(pattern), "full", sum(bool(r[2]) for r in rows[:-1]),
          "mean service ms", round(statistics.mean(cpu), 3), file=sys.stderr, flush=True)


try:
    for _ in range(4):
        client = subprocess.Popen([probe, label, pin], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        peers.append(client)
        if client.stdout.readline().strip() != "ready":
            raise RuntimeError("Client did not start")
    window("single-1Hz", [0] * 12, 1)
    window("single-A", [0] * 40, 4)
    window("alternating-A", [1, 2, 3, 0] * 10, 4)
    window("grouped", [i for i in (1, 2, 3, 0) for _ in range(10)], 4)
    window("alternating-B", [1, 2, 3, 0] * 10, 4)
    window("single-B", [0] * 40, 4)
    window("memory-1Hz", [0] * 12, 1, "ram")
finally:
    for client in peers:
        client.stdin.close()
        client.wait()
