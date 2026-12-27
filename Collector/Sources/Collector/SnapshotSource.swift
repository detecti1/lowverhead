import Foundation

/// Overlapping requests share one scan and its outcome. No polling or retained history.
public final class SnapshotSource {
    private final class Scan {
        var result: Result<ProcessSnapshot, Error>?
    }

    private let scan: () throws -> ProcessSnapshot
    private let condition = NSCondition()
    private var active: Scan?

    public init(scan: @escaping () throws -> ProcessSnapshot = ProcessScanner.scan) {
        self.scan = scan
    }

    public func snapshot() throws -> ProcessSnapshot {
        condition.lock()
        if let current = active {
            defer { condition.unlock() }
            while true {
                if let result = current.result { return try result.get() }
                condition.wait()
            }
        }
        let current = Scan()
        active = current
        condition.unlock()

        let result = Result(catching: scan)
        condition.lock()
        current.result = result
        active = nil
        condition.broadcast()
        condition.unlock()
        return try result.get()
    }
}
