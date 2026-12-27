"""Summarize only complete one-client, switching and scan phases."""
import csv
import math
import statistics
import sys
from collections import defaultdict

groups = defaultdict(list)
with open(sys.argv[1]) as stream:
    for row in csv.DictReader(stream):
        groups[row["phase"]].append(row)

cases = [
    ("单进程 1 Hz", ["single-1Hz"], 12, 0, 1),
    ("单进程 4 Hz", ["single-A", "single-B"], 40, 0, 4),
    ("四进程分组 4 Hz", ["grouped"], 40, 4, 4),
    ("四进程交替 4 Hz", ["alternating-A", "alternating-B"], 40, 40, 4),
    ("单进程内存 1 Hz", ["memory-1Hz"], 12, 0, 1),
]
print("| 场景 | 请求 | 完整核验 | 身份核验 ms | 其中静态 ms | 请求处理 ms | 服务总计 ms | 单核 CPU % | 往返 P95 ms |")
print("| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
for title, names, count, full, hz in cases:
    rows = []
    for name in names:
        batch = groups[name]
        if ([int(row["index"]) for row in batch] != list(range(count))
                or sum(int(row["static_ns"]) > 0 for row in batch) != full):
            raise ValueError(f"Incomplete or unexpected cache behavior in {name}")
        rows.extend(batch)

    def average(label):
        return statistics.mean(int(row[label]) for row in rows) / 1e6

    times = sorted(int(row["roundtrip_ns"]) / 1e6 for row in rows)
    stats = [average(key) for key in ("trust_ns", "static_ns", "handler_ns", "service_ns")]
    line = [title, str(len(rows)), str(full * len(names))]
    line.extend(f"{v:.3f}" for v in [*stats, stats[-1] * hz / 10, times[math.ceil(.95 * len(rows)) - 1]])
    print("| " + " | ".join(line) + " |")
