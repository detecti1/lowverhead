import Darwin

public enum CollectorError: Error, Equatable {
    case permissionDenied
    case scanFailed
}

public struct ProcessSample: Codable, Sendable, Equatable {
    public let responsiblePID: Int32
    /// All three times use Mach absolute time units.
    public let start, timestamp, cpuTicks: UInt64
    public let footprint, bytesRead, bytesWritten, idleWakeups: UInt64
}

public struct ProcessSnapshot: Codable, Sendable, Equatable {
    /// Like top, POWER uses one monotonic timestamp per scan.
    public let timestampNS: UInt64
    public let samples: [Int32: ProcessSample]
    public let denied, exited, failed: Int

    public var listed: Int { samples.count + denied + exited + failed }
    public var isComplete: Bool { denied == 0 && failed == 0 }
}

public enum ProcessScanner {
    private typealias ResponsiblePID = @convention(c) (pid_t) -> pid_t
    private static let responsible: ResponsiblePID? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -1),
                                 "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: ResponsiblePID.self)
    }()

    public static func scan() throws -> ProcessSnapshot {
        let timestampNS = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { throw CollectorError.scanFailed }
        // Allow the process list to grow between the sizing call and enumeration.
        var pids = [pid_t](repeating: 0, count: Int(count) + 128)
        let listed = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard listed > 0, listed < pids.count else { throw CollectorError.scanFailed }

        var samples = [pid_t: ProcessSample](minimumCapacity: Int(listed))
        var denied = 0, exited = 0, failed = 0
        // V2 contains every counter we need and does not depend on the build SDK's current flavor.
        var usage = rusage_info_v2()
        for pid in pids.prefix(Int(listed)) {
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: (rusage_info_t?).self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
                }
            }
            guard status == 0 else {
                switch errno {
                case EPERM, EACCES: denied += 1
                case ESRCH: exited += 1
                default: failed += 1
                }
                continue
            }
            let timestamp = mach_absolute_time()
            // Match RAM.ProcessReader when responsibility lookup is unavailable.
            let owner = responsible?(pid) ?? pid
            samples[pid] = ProcessSample(
                responsiblePID: owner == -1 ? pid : owner,
                start: usage.ri_proc_start_abstime, timestamp: timestamp,
                cpuTicks: usage.ri_user_time + usage.ri_system_time,
                footprint: usage.ri_phys_footprint, bytesRead: usage.ri_diskio_bytesread,
                bytesWritten: usage.ri_diskio_byteswritten, idleWakeups: usage.ri_pkg_idle_wkups
            )
        }
        return ProcessSnapshot(timestampNS: timestampNS, samples: samples, denied: denied, exited: exited, failed: failed)
    }
}
