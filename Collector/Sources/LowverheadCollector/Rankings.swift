import Collector
import CollectorProtocol
import Foundation

final class Rankings {
    private enum Reader: Hashable {
        case cpu(UUID), disk(UUID), power(UUID)
    }

    private struct Reading {
        let time: TimeInterval
        let snapshot: ProcessSnapshot
    }

    private let network = NetworkRankings()
    private let source: SnapshotSource
    private let now: () -> TimeInterval
    private let lock = NSLock()
    private var latest: Reading?
    private var baselines: [Reader: Reading] = [:]

    init(source: SnapshotSource = SnapshotSource(),
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.source = source
        self.now = now
    }

    func handle(_ request: Request) -> Reply {
        do {
            switch request {
            case .ping:
                return .pong
            case .networkTotals:
                return try network.totals(includeUptime: false)
            case .networkSample:
                return try network.totals(includeUptime: true)
            case let .network(token, limit):
                return try network.ranking(token: token, limit: limit)
            case let .ram(combined, limit):
                let (current, _) = try sample(for: nil)
                return .ram(try current.ram(combined: combined, limit: limit))
            case let .cpu(token, limit):
                let (current, previous) = try sample(for: .cpu(token))
                guard let previous else { return .warmingUp }
                return .cpu(try current.cpu(since: previous, limit: limit))
            case let .power(token, limit):
                let (current, previous) = try sample(for: .power(token))
                guard let previous else { return .warmingUp }
                return .power(try current.power(since: previous, limit: limit))
            case let .disk(token, limit):
                let (current, previous) = try sample(for: .disk(token))
                guard let previous else { return .warmingUp }
                return .disk(try current.disk(since: previous, limit: limit))
            }
        } catch CollectorError.permissionDenied {
            return .permissionDenied
        } catch {
            return .scanFailed
        }
    }

    // Serialize selection and advancement so an older scan cannot overwrite a newer baseline.
    private func sample(for reader: Reader?) throws -> (ProcessSnapshot, ProcessSnapshot?) {
        lock.lock()
        defer { lock.unlock() }
        let time = now()
        baselines = baselines.filter { time - $0.value.time < 180 }
        let previous = reader.flatMap { baselines[$0] }

        let reading: Reading
        if let latest, time - latest.time < 0.05, previous?.time != latest.time {
            reading = latest
        } else {
            reading = Reading(time: time, snapshot: try source.snapshot())
            latest = reading
        }
        try reading.snapshot.requireComplete()
        if let reader {
            if previous == nil, baselines.count >= 16,
               let oldest = baselines.min(by: { $0.value.time < $1.value.time }) {
                baselines.removeValue(forKey: oldest.key)
            }
            baselines[reader] = reading
        }
        return (reading.snapshot, previous?.snapshot)
    }
}
