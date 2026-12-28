import Collector
import CollectorProtocol
import Foundation

// Network I/O must not serialize CPU, memory, POWER or disk scans.
final class NetworkRankings {
    private struct Reading {
        let time: TimeInterval
        let snapshot: NetworkSnapshot
        var activity: [Int32: TimeInterval] = [:]
    }

    private let lock = NSLock()
    private let scan: () throws -> NetworkSnapshot
    private let now: () -> TimeInterval
    private var latest: Reading?
    private var totalsTime: TimeInterval?
    private var baselines: [UUID: Reading] = [:]

    init(scan: @escaping () throws -> NetworkSnapshot = NetworkScanner.scan,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.scan = scan
        self.now = now
    }

    private func sample(after previous: TimeInterval?) throws -> Reading {
        if let latest, latest.time != previous, now() - latest.time < 0.05 { return latest }
        let snapshot = try scan()
        let reading = Reading(time: now(), snapshot: snapshot)
        latest = reading
        return reading
    }

    func totals(includeUptime: Bool) throws -> Reply {
        lock.lock()
        defer { lock.unlock() }
        let current = try sample(after: totalsTime)
        totalsTime = current.time
        var download: Int64 = 0, upload: Int64 = 0
        for counter in current.snapshot.values {
            download += counter.download
            upload += counter.upload
        }
        if includeUptime {
            return .networkSample(count: current.snapshot.count, download: download, upload: upload, uptime: current.time)
        }
        return .networkTotals(count: current.snapshot.count, download: download, upload: upload)
    }

    func ranking(token: UUID, limit: Int) throws -> Reply {
        lock.lock()
        defer { lock.unlock() }
        let time = now()
        baselines = baselines.filter { time - $0.value.time < 180 }
        let previous = baselines.removeValue(forKey: token)
        var current = try sample(after: previous?.time)
        if baselines.count >= 16, let oldest = baselines.min(by: { $0.value.time < $1.value.time }) {
            baselines.removeValue(forKey: oldest.key)
        }
        defer { baselines[token] = current }
        guard let previous, current.time > previous.time else { return .warmingUp }
        let elapsed = current.time - previous.time
        func rate(_ bytes: Int64) -> Int {
            let value = Double(bytes) / elapsed
            return value >= Double(Int.max) ? Int.max : Int(value)
        }
        var rows: [NetworkUsage] = []
        for (pid, new) in current.snapshot {
            guard let old = previous.snapshot[pid], old.identity == new.identity else { continue }
            let download = max(0, new.download - old.download)
            let upload = max(0, new.upload - old.upload)
            if download == 0 && upload == 0 {
                current.activity[pid] = previous.activity[pid] ?? previous.time
            }
            rows.append(NetworkUsage(pid: pid, download: rate(download), upload: rate(upload)))
        }
        // Upstream reverses a stable ascending sort of nettop's PID-ordered rows.
        func key(_ row: NetworkUsage) -> (Int, Int, TimeInterval, Int32) {
            (max(row.download, row.upload), min(row.download, row.upload),
             current.activity[row.pid] ?? current.time, row.pid)
        }
        rows.sort { key($0) > key($1) }
        return .network(Array(rows.prefix(limit)))
    }
}
