#if LOWVERHEAD_RANKINGS
import Foundation
@testable import Kit
@testable import StatsBattery
@testable import StatsNet
@testable import StatsCPU

// Exercise the real warmingUp reply outside the timed service comparison.
private func checkWarmup<Row>(_ reader: NativeProcessReader<Row>, _ kind: ModuleType) {
    let fetch = reader.fetch
    let lock = NSLock()
    var requests = 0
    reader.fetch = { module, token, limit, combined in
        lock.withLock { requests += 1 }
        return try fetch(module, token, limit, combined)
    }
    var replies: [Int] = []
    reader.callbackHandler = { [weak reader] rows in
        if reader?.active == true { replies.append(rows?.count ?? 0) }
    }
    defer { reader.stop() }
    func waitForReply(_ count: Int, within seconds: TimeInterval = 2) {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while replies.count < count && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
        guard replies.count == count else { fail("Missing or duplicate \(kind) reply") }
    }
    func expectFirstRate(after count: Int) {
        waitForReply(count + 1)
        guard replies[count] == 0, RankingService.resultMessage(kind) == nil else { fail("Expected fresh \(kind) baseline") }
        // Distinguish the first fast sample from CPU's one-second fallback.
        waitForReply(count + 2, within: 0.95)
        guard replies[count + 1] > 0 else { fail("Missing first \(kind) rate") }
    }
    reader.setInterval(5)
    reader.unlock()
    reader.start()
    waitForReply(1)
    guard replies == [0], RankingService.resultMessage(kind) == nil else { fail("Expected \(kind) baseline") }
    reader.pause()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
    guard lock.withLock({ requests }) == 1 else { fail("\(kind) warmup fired while hidden") }

    reader.start()
    expectFirstRate(after: 1)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
    guard lock.withLock({ requests }) == 3, reader.interval == 5 else { fail("Unexpected \(kind) polling") }
    reader.pause()
    reader.start()
    waitForReply(4)
    reader.read()
    waitForReply(5)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
    guard lock.withLock({ requests }) == 5 else { fail("Warmup duplicated an intervening read") }

    let key = "\(kind.stringValue)_processes"
    defer { Store.shared.remove(key) }
    Store.shared.set(key: key, value: 0)
    reader.read()
    waitForReply(6)
    guard lock.withLock({ requests }) == 5 else { fail("Disabled \(kind) called the service") }
    Store.shared.set(key: key, value: 8)
    reader.read()
    expectFirstRate(after: 6)

    reader.pause()
    let service = reader.fetch
    reader.fetch = { _, _, _, _ in throw CocoaError(.xpcConnectionInterrupted) }
    reader.start()
    waitForReply(9)
    guard RankingService.resultMessage(kind) != nil else { fail("Missing \(kind) startup error") }
    reader.fetch = service
    reader.read()
    expectFirstRate(after: 9)
}

// Use the same signed client for all readings. Never print a PID or a name.
func singleClient() throws {
    let reader = StatsBattery.ProcessReader(.battery)
    func read(_ kind: ModuleType, _ token: UUID) throws -> [RankingService.Entry] {
        try reader.fetch(kind, token, 8, true)
    }
    let token = UUID()
    let modules: [ModuleType] = [.CPU, .RAM, .battery, .network]
    for kind in modules { _ = try? read(kind, token) }
    Thread.sleep(forTimeInterval: 1)
    for index in 0...30 {
        for kind in modules {
            let rows = try read(kind, token)
            guard rows.count == 8 else { fail("Incomplete ranking in single client check") }
        }
        if index == 0 { print("READY"); fflush(stdout) }
        if index != 30 { Thread.sleep(forTimeInterval: 1) }
    }
    print("END"); fflush(stdout)
    // Bracket the two top samples with the native interval. Keep only aggregate
    // comparisons. Process launches, exits and top itself may change the ranking.
    for round in 1...6 {
        let key = UUID()
        _ = try? read(.battery, key)
        let reference = Process(), pipe = Pipe()
        reference.executableURL = URL(fileURLWithPath: "/usr/bin/top")
        reference.arguments = ["-l", "2", "-n", "8", "-o", "power", "-stats", "pid,power"]
        reference.environment = ["LC_ALL": "C"]
        reference.standardOutput = pipe
        try reference.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        reference.waitUntilExit()
        let native = try read(.battery, key)
        guard reference.terminationStatus == 0,
              let header = output.range(of: "\nPID ", options: .backwards) else { fail("top output") }
        var scores = [Int: Double]()
        for line in output[header.upperBound...].split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            if fields.count == 2, let pid = Int(fields[0]), let score = Double(fields[1]) { scores[pid] = score }
        }
        guard scores.count == 8 && native.count == 8 else { fail("POWER row count") }
        let errors = native.compactMap { row in scores[row.pid].map { abs(row.usage - $0) } }
        print("POWER", round, errors.count, errors.reduce(0, +), errors.max() ?? 0, separator: ",")
    }
    reader.terminate()
    checkWarmup(StatsNet.ProcessReader(.network), .network)
    checkWarmup(StatsCPU.ProcessReader(.CPU), .CPU)
}
#endif
