"""Add timing boundaries to a disposable copy of the real service, without changing its policy."""
from pathlib import Path
import sys

src = Path(sys.argv[1]) / "Sources/LowverheadCollector"


def insert(name, changes):
    file = src / name
    content = file.read_text()
    for marker, replacement in changes:
        if content.count(marker) != 1:
            raise RuntimeError(f"Review instrumentation against {name}: {marker}")
        content = content.replace(marker, replacement)
    file.write_text(content)


insert("ClientTrust.swift", [
    ("from peer: xpc_connection_t) -> Bool", "from peer: xpc_connection_t, full: inout UInt64) -> Bool"),
    ("        var bundle: SecStaticCode?", """        let begin = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
        defer { full = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - begin }
        var bundle: SecStaticCode?"""),
])
insert("Service.swift", [
    ("guard trust.accepts(message, from: sender)", """var full: UInt64 = 0
                let before = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
                guard trust.accepts(message, from: sender, full: &full)"""),
    ("let reply = Request(message)", """let trusted = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
                let reply = Request(message)"""),
    ("reply.send(to: sender, for: message)", r"""let handled = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
                var usage = rusage_info_current()
                let rc = withUnsafeMutablePointer(to: &usage) {
                    $0.withMemoryRebound(to: (rusage_info_t?).self, capacity: 1) {
                        proc_pid_rusage(getpid(), RUSAGE_INFO_CURRENT, $0)
                    }
                }
                guard rc == 0 else { exit(2) }
                print(before, trusted - before, full, handled - trusted, usage.ri_phys_footprint,
                      usage.ri_instructions, usage.ri_interrupt_wkups, usage.ri_pkg_idle_wkups, separator: ",")
                fflush(stdout)
                reply.send(to: sender, for: message)"""),
])
