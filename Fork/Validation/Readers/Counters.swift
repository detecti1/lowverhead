import Foundation

// The parent and reaped children have separate CPU and wakeup accounting.
struct Counters {
    let instant: UInt64
    let usage: rusage_info_current

    init(_ pid: pid_t = getpid()) {
        var record = rusage_info_current()
        let status = withUnsafeMutablePointer(to: &record) {
            $0.withMemoryRebound(to: (rusage_info_t?).self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, $0)
            }
        }
        guard status == 0 else { perror("proc_pid_rusage"); exit(1) }
        instant = mach_absolute_time()
        usage = record
    }

    func report(_ label: String, since previous: Counters) {
        let a = previous.usage, b = usage
        guard a.ri_proc_start_abstime == b.ri_proc_start_abstime else {
            fputs("PID reused\n", stderr)
            exit(1)
        }
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        let elapsed = Double(instant - previous.instant)
        let seconds = elapsed * Double(scale.numer) / Double(scale.denom) / 1e9
        let cpu = (b.ri_user_time - a.ri_user_time) + (b.ri_system_time - a.ri_system_time)
        let child = (b.ri_child_user_time - a.ri_child_user_time) + (b.ri_child_system_time - a.ri_child_system_time)
        let idle = (b.ri_pkg_idle_wkups - a.ri_pkg_idle_wkups) + (b.ri_child_pkg_idle_wkups - a.ri_child_pkg_idle_wkups)
        let irq = (b.ri_interrupt_wkups - a.ri_interrupt_wkups) + (b.ri_child_interrupt_wkups - a.ri_child_interrupt_wkups)
        print(label, String(format: "%.2fs cpu_pct=%.3f child_pct=%.3f footprint_MiB=%.1f idle/s=%.2f interrupt/s=%.2f",
                            seconds, Double(cpu) * 100 / elapsed, Double(child) * 100 / elapsed,
                            Double(b.ri_phys_footprint) / 1048576, Double(idle) / seconds, Double(irq) / seconds),
              "ri_energy_nj_delta=\(b.ri_energy_nj - a.ri_energy_nj)")
        fflush(stdout)
    }
}

#if OBSERVE
@main
enum Observer {
    static func main() {
        guard CommandLine.arguments.count == 2, let pid = pid_t(CommandLine.arguments[1]), pid > 0 else {
            fputs("Pass one PID\n", stderr)
            exit(2)
        }
        var last = Counters(pid)
        for i in 1...3 {
            Thread.sleep(forTimeInterval: 10)
            let next = Counters(pid)
            next.report("window \(i)", since: last)
            last = next
        }
    }
}
#endif
