"""Report Xcode and XCTest milestones while tee keeps the complete log."""
import re
import sys
from threading import Event, Thread
from time import monotonic


def report_progress():
    while not finished.wait(30):
        now = monotonic()
        print(f"[{now - start:.0f}s] Last output {max(0, now - last_output):.0f}s ago")


start = last_output = monotonic()
finished = Event()
reporter = Thread(target=report_progress)
reporter.start()
try:
    for line in sys.stdin.buffer:
        last_output = monotonic()
        task = re.match(rb"^(SwiftDriver|Ld|PhaseScriptExecution|CodeSign) .*\(in target '([^']+)'", line)
        if task:
            print(f"[{last_output - start:.0f}s] {task[1].decode()} {task[2].decode(errors='replace')}")
        elif line.startswith(b"Test Suite ") or line.lstrip().startswith(b"Executed "):
            print(line.decode(errors="replace").rstrip())
finally:
    finished.set()
    reporter.join()
