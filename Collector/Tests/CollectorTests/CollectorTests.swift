import XCTest
@testable import Collector

private func sample(owner: Int32 = 1, start: UInt64 = 1, time: UInt64 = 10, cpu: UInt64 = 10,
                    ram: UInt64 = 0, read: UInt64 = 1, write: UInt64 = 1, wakes: UInt64 = 0) -> ProcessSample {
    ProcessSample(responsiblePID: owner, start: start, timestamp: time, cpuTicks: cpu,
                  footprint: ram, bytesRead: read, bytesWritten: write, idleWakeups: wakes)
}

private func snapshot(_ samples: [Int32: ProcessSample], denied: Int = 0, failed: Int = 0, ns: UInt64 = 1) -> ProcessSnapshot {
    ProcessSnapshot(timestampNS: ns, samples: samples, denied: denied, exited: 0, failed: failed)
}

final class CollectorTests: XCTestCase {
    func testNativeSnapshotRoundTrip() throws {
        let scan = try ProcessScanner.scan()
        XCTAssertGreaterThan(scan.listed, 0)
        XCTAssertNotNil(scan.samples[getpid()])
        let data = try PropertyListEncoder().encode(scan)
        XCTAssertEqual(try PropertyListDecoder().decode(ProcessSnapshot.self, from: data), scan)
    }

    func testRAMGroupsBeforeLimiting() throws {
        let scan = snapshot([1: sample(ram: 5), 2: sample(ram: 4), 3: sample(owner: 3, ram: 8)])
        XCTAssertEqual(try scan.ram(combined: true, limit: 1), [ProcessUsage(pid: 1, usage: 9)])
        XCTAssertEqual(try scan.ram(combined: false, limit: 1), [ProcessUsage(pid: 3, usage: 8)])
        XCTAssertEqual(try scan.ram(combined: true, limit: 0), [])
        let tied = snapshot([9: sample(ram: 5), 2: sample(ram: 5), 0: sample()])
        XCTAssertEqual(try tied.ram(combined: false, limit: 2).map(\.pid), [2, 9])
        XCTAssertEqual(try tied.ram(combined: false, limit: 15).map(\.pid), [2, 9, 0])
        XCTAssertEqual(try tied.ram(combined: false, limit: 0), [])
    }

    func testPerProcessIntervalsAndDiskOrdering() throws {
        let old = snapshot([1: sample(), 2: sample(), 3: sample()])
        let new = snapshot([1: sample(time: 20, cpu: 25, read: 2, write: 8),
                            2: sample(time: 40, cpu: 25, read: 8, write: 4),
                            3: sample(time: 20)])
        XCTAssertEqual(try new.cpu(since: old, limit: 3).map(\.usage), [150, 50, 0])
        let disk = try new.disk(since: old, limit: 3)
        XCTAssertEqual(disk.map(\.pid), [2, 1])
        XCTAssertEqual(disk.map(\.read), [7, 1])
        XCTAssertEqual(disk.map(\.write), [3, 7])
        let first = try XCTUnwrap(disk.first)
        let last = try XCTUnwrap(disk.last)
        XCTAssertEqual(first.elapsedSeconds / last.elapsedSeconds, 3, accuracy: 1e-9)
    }

    func testPowerSelectsBeforeSortingDisplayedTenths() throws {
        var ratio = mach_timebase_info_data_t()
        mach_timebase_info(&ratio)
        func ticks(_ ns: UInt64) -> UInt64 {
            ns * UInt64(ratio.denom) / UInt64(ratio.numer)
        }
        let old = snapshot([0: sample(), 1: sample(wakes: 70), 2: sample(), 3: sample(), 4: sample()])
        let new = snapshot([0: sample(cpu: ticks(900_000_000)),
                            1: sample(cpu: 10 + ticks(40_900_000), wakes: 110),
                            2: sample(cpu: 10 + ticks(50_000_000)),
                            3: sample(cpu: 10 + ticks(40_910_000)),
                            4: sample(start: 2, cpu: ticks(800_000_000)),
                            5: sample(cpu: ticks(700_000_000))], ns: 1_000_000_001)
        XCTAssertEqual(try new.power(since: old, limit: 1), [ProcessUsage(pid: 2, usage: 5)])
        XCTAssertEqual(try new.power(since: old, limit: 2), [
            ProcessUsage(pid: 1, usage: 6), ProcessUsage(pid: 2, usage: 5)
        ])
        let all = try new.power(since: old, limit: 8)
        XCTAssertEqual(all.map(\.pid), [1, 2, 3, 5, 4, 0])
        XCTAssertEqual(all.map(\.usage), [6, 5, 4, 0, 0, 0])
        XCTAssertEqual(try new.power(since: new, limit: 1), [])
        XCTAssertThrowsError(try snapshot([1: sample(wakes: 69)], ns: 2_000).power(since: old, limit: 1))
    }

    func testMissingReusedAndInvalidSamples() throws {
        let old = snapshot([1: sample(), 2: sample(), 3: sample(), 4: sample()])
        let new = snapshot([2: sample(start: 2, time: 20, read: 9),
                            3: sample(time: 10, read: 9),
                            4: sample(time: 20, cpu: 0, read: 0, write: 9),
                            5: sample(time: 20, read: 9)])
        XCTAssertEqual(try new.cpu(since: old, limit: 5), [])
        XCTAssertEqual(try new.disk(since: old, limit: 5), [])
        XCTAssertEqual(try snapshot([:]).ram(combined: false, limit: 5), [])
    }

    func testIncompleteScansRejectRankings() {
        let samples: [Int32: ProcessSample] = [1: sample()]
        let good = snapshot(samples)
        for error in [CollectorError.permissionDenied, .scanFailed] {
            let bad = error == .permissionDenied ? snapshot(samples, denied: 1) : snapshot(samples, failed: 1)
            XCTAssertFalse(bad.isComplete)
            XCTAssertThrowsError(try bad.ram(combined: true, limit: 1)) {
                XCTAssertEqual($0 as? CollectorError, error)
            }
            for (old, new) in [(bad, good), (good, bad)] {
                XCTAssertThrowsError(try new.cpu(since: old, limit: 1)) { XCTAssertEqual($0 as? CollectorError, error) }
                XCTAssertThrowsError(try new.power(since: old, limit: 1)) { XCTAssertEqual($0 as? CollectorError, error) }
                XCTAssertThrowsError(try new.disk(since: old, limit: 1)) { XCTAssertEqual($0 as? CollectorError, error) }
            }
        }
    }

    func testConcurrentRequestsShareFailureAndRetryOnDemand() throws {
        let started = expectation(description: "scan started")
        let finished = expectation(description: "both callers received the error")
        finished.expectedFulfillmentCount = 2
        let release = DispatchSemaphore(value: 0)
        var calls = 0
        let source = SnapshotSource {
            calls += 1
            if calls == 1 {
                started.fulfill()
                _ = release.wait(timeout: .now() + 5)
                throw CollectorError.scanFailed
            }
            return snapshot([:])
        }
        XCTAssertEqual(calls, 0)
        let request = {
            do {
                _ = try source.snapshot()
                XCTFail("Expected shared scan failure")
            } catch {
                XCTAssertEqual(error as? CollectorError, .scanFailed)
            }
            finished.fulfill()
        }
        DispatchQueue.global().async { request() }
        wait(for: [started], timeout: 5)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { release.signal() }
        request()
        wait(for: [finished], timeout: 5)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(try source.snapshot(), snapshot([:]))
        XCTAssertEqual(calls, 2)
    }
}
