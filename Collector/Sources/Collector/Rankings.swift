import Darwin

public struct ProcessUsage: Codable, Sendable, Equatable {
    public let pid: Int32
    /// Physical footprint in bytes for RAM, percent of one core for CPU, or top POWER for Battery.
    public let usage: Double

    fileprivate static func higher(_ lhs: Self, _ rhs: Self) -> Bool {
        lhs.usage == rhs.usage ? lhs.pid < rhs.pid : lhs.usage > rhs.usage
    }
}

public struct DiskUsage: Codable, Sendable, Equatable {
    public let pid: Int32
    /// Bytes transferred over the actual sample interval, as in Disk.ProcessReader.
    public let read, write: Int
    public let elapsedSeconds: Double

    fileprivate static func higher(_ lhs: Self, _ rhs: Self) -> Bool {
        let a = (max(lhs.read, lhs.write), min(lhs.read, lhs.write))
        let b = (max(rhs.read, rhs.write), min(rhs.read, rhs.write))
        return a == b ? lhs.pid < rhs.pid : a > b
    }
}

private let timebase: mach_timebase_info_data_t = {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    return info
}()

private let secondsPerTick = Double(timebase.numer) / Double(timebase.denom) / 1e9

extension ProcessSnapshot {
    package func requireComplete() throws {
        if denied > 0 { throw CollectorError.permissionDenied }
        if failed > 0 { throw CollectorError.scanFailed }
    }

    public func ram(combined: Bool, limit: Int) throws -> [ProcessUsage] {
        try requireComplete()
        guard limit > 0 else { return [] }
        let rows: [ProcessUsage]
        if combined {
            var totals = [Int32: Double](minimumCapacity: samples.count)
            for sample in samples.values {
                totals[sample.responsiblePID, default: 0] += Double(sample.footprint)
            }
            rows = totals.map { ProcessUsage(pid: $0.key, usage: $0.value) }
        } else {
            rows = samples.map { ProcessUsage(pid: $0.key, usage: Double($0.value.footprint)) }
        }
        return Array(rows.sorted(by: ProcessUsage.higher).prefix(limit))
    }

    public func cpu(since previous: ProcessSnapshot, limit: Int) throws -> [ProcessUsage] {
        let rows: [ProcessUsage] = try changes(since: previous) { pid, old, new, ticks in
            guard new.cpuTicks >= old.cpuTicks else { return nil }
            let percent = 100 * Double(new.cpuTicks - old.cpuTicks) / Double(ticks)
            return ProcessUsage(pid: pid, usage: percent)
        }
        return Array(rows.sorted(by: ProcessUsage.higher).prefix(max(limit, 0)))
    }

    public func power(since previous: ProcessSnapshot, limit: Int) throws -> [ProcessUsage] {
        try requireComplete()
        try previous.requireComplete()
        guard limit > 0 else { return [] }
        guard timestampNS > previous.timestampNS else { return [] }
        let elapsedUS = (timestampNS - previous.timestampNS) / 1_000
        guard elapsedUS > 0 else { return [] }

        // Apple top-144 uses two different units: top.c selects by CPU ns + 500 per
        // platform idle wake, while power.c charges 500 µs per wake for display.
        let candidates = try samples.map { pid, sample -> (key: UInt64, row: ProcessUsage) in
            guard pid != 0, let old = previous.samples[pid], old.start == sample.start else {
                return (0, ProcessUsage(pid: pid, usage: 0))
            }
            guard sample.cpuTicks >= old.cpuTicks, sample.idleWakeups >= old.idleWakeups else {
                throw CollectorError.scanFailed
            }
            let cpuNS = (sample.cpuTicks - old.cpuTicks) * UInt64(timebase.numer) / UInt64(timebase.denom)
            let wakeCharge = (sample.idleWakeups - old.idleWakeups) * 500
            let tenths = (cpuNS / 1_000 + wakeCharge) * 1_000 / elapsedUS
            return (cpuNS + wakeCharge, ProcessUsage(pid: pid, usage: Double(tenths) / 10))
        }
        // top defaults to descending PID for ties. Battery then sorts just the selected rows.
        return candidates.sorted { ($0.key, $0.row.pid) > ($1.key, $1.row.pid) }
            .prefix(limit).map(\.row).sorted { $0.usage > $1.usage }
    }

    public func disk(since previous: ProcessSnapshot, limit: Int) throws -> [DiskUsage] {
        let rows: [DiskUsage] = try changes(since: previous) { pid, old, new, ticks in
            guard new.bytesRead >= old.bytesRead, new.bytesWritten >= old.bytesWritten else { return nil }
            let read = new.bytesRead - old.bytesRead
            let write = new.bytesWritten - old.bytesWritten
            guard read != 0 || write != 0 else { return nil }
            return DiskUsage(pid: pid, read: Int(clamping: read), write: Int(clamping: write),
                             elapsedSeconds: Double(ticks) * secondsPerTick)
        }
        return Array(rows.sorted(by: DiskUsage.higher).prefix(max(limit, 0)))
    }

    private func changes<Row>(since previous: ProcessSnapshot,
                              measure: (Int32, ProcessSample, ProcessSample, UInt64) -> Row?) throws -> [Row] {
        try requireComplete()
        try previous.requireComplete()
        return samples.compactMap { pid, new in
            guard let old = previous.samples[pid], new.start == old.start,
                  new.timestamp > old.timestamp else { return nil }
            return measure(pid, old, new, new.timestamp - old.timestamp)
        }
    }
}
