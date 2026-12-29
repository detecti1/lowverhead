import Foundation
@testable import Kit
@testable import StatsCPU
@testable import StatsRAM
@testable import StatsDisk
@testable import StatsBattery
@testable import StatsNet

private func require(_ condition: Bool, _ reason: String) {
    guard condition else { fputs("Ranking regression: \(reason)\n", stderr); exit(1) }
}

private func waitUntil(_ ready: () -> Bool, _ reason: String) {
    let limit = Date(timeIntervalSinceNow: 2)
    while !ready() && Date() < limit {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
    }
    require(ready(), reason)
}

private func check<Row: Codable>(_ reader: NativeProcessReader<Row>, _ kind: ModuleType, _ matches: @escaping (Row) -> Bool) {
    reader.setInterval(30)
    var callbacks = [[Row]]()
    reader.callbackHandler = { if let rows = $0 { callbacks.append(rows) } }
    reader.lock()
    reader.start()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    require(callbacks.isEmpty && !reader.active, "hidden read")
    reader.unlock()
    reader.start()
    // The isolated probe has no pinned signing certificate, so this exercises the actual rejection path.
    waitUntil({ !callbacks.isEmpty }, "missing rejection callback")
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    require(callbacks.count == 1, "\(kind) received \(callbacks.count) startup callbacks")
    require(callbacks[0].isEmpty && RankingService.header(kind) != localizedString("Process"), "stale rows")

    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let tokenLock = NSLock()
    var tokens = [UUID]()
    reader.fetch = { module, token, limit, combined in
        require(module == kind && limit == (kind == .disk ? 5 : 8) && combined == (kind == .RAM), "settings")
        let first = tokenLock.withLock {
            tokens.append(token)
            return tokens.count == 1
        }
        if first {
            entered.signal()
            require(release.wait(timeout: .now() + 2) == .success, "delayed reply was never released")
        }
        return [.init(pid: 123, name: "fixture", usage: 27.5, read: 17, write: 29)]
    }
    reader.read()
    require(entered.wait(timeout: .now() + 1) == .success, "scan did not start")
    // A timer tick or another consumer must not submit a second pending scan.
    DispatchQueue.concurrentPerform(iterations: 16) { _ in reader.read() }
    reader.pause()
    callbacks.removeAll()
    release.signal()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    require(callbacks.isEmpty && reader.value == nil, "late callback after pause")
    reader.start()
    waitUntil({ !callbacks.isEmpty }, "missing resume callback")
    require(tokenLock.withLock { tokens.count == 2 && tokens[0] != tokens[1] }, "duplicate scan or baseline not reset")
    require(callbacks.count == 1 && callbacks[0].count == 1 && matches(callbacks[0][0]), "model conversion")
    require(RankingService.header(kind) == localizedString("Process"), "error not cleared")

    // Lose the service while valid rows are on screen, then recover in the same session.
    let sample = reader.fetch
    reader.fetch = { _, _, _, _ in throw CocoaError(.xpcConnectionInterrupted) }
    reader.read()
    waitUntil({ callbacks.count >= 2 }, "lost connection produced no callback")
    require(callbacks.count == 2 && callbacks[1].isEmpty && reader.value?.isEmpty == true, "stale ranking during outage")
    require(RankingService.header(kind) != localizedString("Process"), "outage hidden")
    reader.fetch = sample
    reader.read()
    waitUntil({ callbacks.count >= 3 }, "missing recovery callback")
    require(callbacks.count == 3 && callbacks[2].count == 1 && matches(callbacks[2][0]), "recovery data")
    require(RankingService.header(kind) == localizedString("Process"), "outage status remained after recovery")
    reader.stop()
    require(reader.value == nil && callbacks.last?.isEmpty == true, "stale data after stop")
    print(kind.stringValue, "passed hidden, rejected, concurrent, delayed, pause, resume, reconnect and stop")
}

// Turning rankings off discards an in-flight measurement even if the settings
// preview keeps the reader running. Re-enabling must use a fresh service token.
private func checkLimit<Row>(_ reader: NativeProcessReader<Row>, _ kind: ModuleType) {
    let key = "\(kind.stringValue)_processes"
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let lock = NSLock()
    var tokens = [UUID]()
    var counts = [Int]()
    defer { reader.stop(); Store.shared.remove(key) }
    reader.setInterval(60)
    reader.fetch = { _, token, limit, _ in
        require(limit == 8, "service called with disabled ranking")
        let first = lock.withLock { tokens.append(token); return tokens.count == 1 }
        if first {
            entered.signal()
            require(release.wait(timeout: .now() + 3) == .success, "blocked old ranking")
        }
        return [.init(pid: 123, name: "fixture", usage: 40, read: 1, write: 2)]
    }
    reader.callbackHandler = { counts.append($0?.count ?? 0) }
    reader.unlock()
    reader.start()
    require(entered.wait(timeout: .now() + 1) == .success, "ranking did not start")
    Store.shared.set(key: key, value: 0)
    reader.read()
    waitUntil({ counts == [0] }, "zero rows did not invalidate pending \(kind) result")
    Store.shared.set(key: key, value: 8)
    reader.read()
    waitUntil({ counts.count == 2 }, "re-enabled \(kind) not sampled")
    release.signal()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    require(counts == [0, 1] && lock.withLock { tokens.count == 2 && tokens[0] != tokens[1] },
            "re-enabled \(kind) reused a baseline or accepted a stale reply")
}

func checkRankings() {
    let store = Store.shared
    func needsWizard() -> Bool {
        !store.exist(key: "setupProcess") && !store.exist(key: "runAtLoginInitialized")
    }
    require(needsWizard(), "fresh profile skipped setup")
    store.copyStatsPreferences(["setupProcess": true, "runAtLoginInitialized": true, "NSWindow Frame": "fixture"])
    require(needsWizard(), "excluded preferences skipped setup")
    store.copyStatsPreferences(["RAM_combinedProcesses": true, "LowverheadCollectorReady": true,
                                "setupProcess": false, "runAtLoginInitialized": true,
                                "access_token": "fixture", "Clock_ntpEnabled": true, "Network_connectivityEnabled": true,
                                "fan_1": 3000, "NSWindow Frame": "fixture", "remote_machine": "fixture"])
    require(store.bool(key: "RAM_combinedProcesses", defaultValue: false), "missing copied preference")
    require(!needsWizard() && store.bool(key: "setupProcess", defaultValue: false), "wizard after Stats import")
    for key in ["LowverheadCollectorReady", "runAtLoginInitialized", "access_token", "Clock_ntpEnabled", "Network_connectivityEnabled",
                "fan_1", "NSWindow Frame", "remote_machine"] {
        require(!store.exist(key: key), "migrated excluded preference \(key)")
    }
    checkLimit(StatsCPU.ProcessReader(.CPU), .CPU)
    checkLimit(StatsNet.ProcessReader(.network), .network)
    check(StatsCPU.ProcessReader(.CPU), .CPU) { $0.usage == 27.5 && $0.pid == 123 }
    check(StatsRAM.ProcessReader(.RAM), .RAM) { $0.usage == 27.5 && $0.name == "fixture" }
    check(StatsNet.ProcessReader(.network), .network) { $0.download == 17 && $0.upload == 29 && $0.pid == 123 }
    let battery = StatsBattery.ProcessReader(.battery)
    require(battery.popup && !battery.preview, "Battery ranking visibility")
    check(battery, .battery) { $0.usage == 27.5 && $0.pid == 123 }
    check(StatsDisk.ProcessReader(.disk), .disk) { $0.read == 17 && $0.write == 29 && $0.pid == 123 }
}
