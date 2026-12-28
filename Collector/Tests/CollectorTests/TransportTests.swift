import XCTest
import XPC
@testable import Collector
@testable import CollectorClient
import CollectorProtocol
@testable import LowverheadCollector

final class TransportTests: XCTestCase {
    func testCertificateRequirementsAreRoleSpecific() throws {
        let pin = String(repeating: "012345abcd", count: 4)
        let app = try XCTUnwrap(codeRequirement(for: .app, certificate: pin))
        let service = try XCTUnwrap(codeRequirement(for: .collector, certificate: pin))
        XCTAssertEqual(app, "identifier \"local.lowverhead.app\" and certificate leaf = H\"\(pin)\"")
        XCTAssertEqual(service, "identifier \"local.lowverhead.collector\" and certificate leaf = H\"\(pin)\"")
        for invalid in ["", String(pin.dropLast()), pin + "0", pin.uppercased(), pin + " or true"] {
            XCTAssertNil(codeRequirement(for: .app, certificate: invalid))
        }
    }

    func testHandshakePreservesOldClientsAndDetectsOldDaemons() {
        let legacy = xpc_dictionary_create_empty()
        let current = Request.ping.message
        XCTAssertEqual(xpc_dictionary_get_int64(current, "v1"), 11)
        for opcode: Int64 in [1, 6, 9] {
            xpc_dictionary_set_int64(legacy, "v1", opcode)
            guard case .ping? = Request(legacy) else { return XCTFail("Legacy ping rejected") }
        }
        guard case .ping? = Request(current) else { return XCTFail() }
        XCTAssertEqual(xpc_dictionary_get_int64(Request.networkTotals.message, "v1"), 8)
        XCTAssertEqual(xpc_dictionary_get_int64(Request.networkSample.message, "v1"), 10)
        let token = UUID()
        XCTAssertEqual(xpc_dictionary_get_int64(Request.cpu(token: token, limit: 8).message, "v1"), 3)
        XCTAssertEqual(xpc_dictionary_get_int64(Request.disk(token: token, limit: 8).message, "v1"), 4)
    }

    func testStrictRequestFields() {
        let token = UUID()
        guard case .cpu(token, 15)? = Request(Request.cpu(token: token, limit: 15).message),
              case .network(token, 8)? = Request(Request.network(token: token, limit: 8).message),
              case .networkTotals? = Request(Request.networkTotals.message),
              case .networkSample? = Request(Request.networkSample.message),
              case .power(token, 8)? = Request(Request.power(token: token, limit: 8).message),
              case .disk(token, 1)? = Request(Request.disk(token: token, limit: 1).message),
              case .ram(true, 3)? = Request(Request.ram(combined: true, limit: 3).message) else {
            return XCTFail("Valid request rejected")
        }
        XCTAssertNil(Request(Request.cpu(token: token, limit: 16).message))
        XCTAssertNil(Request(Request.disk(token: token, limit: 0).message))
        XCTAssertNil(Request(Request.power(token: token, limit: 16).message))
        XCTAssertNil(Request(Request.network(token: token, limit: 16).message))
        XCTAssertNil(Request(Request.ram(combined: true, limit: 16).message))
        let unknown = Request.ping.message
        xpc_dictionary_set_int64(unknown, "v1", 12)
        XCTAssertNil(Request(unknown))
        let badToken = Request.cpu(token: token, limit: 1).message
        xpc_dictionary_set_string(badToken, "token", token.uuidString)
        XCTAssertNil(Request(badToken))
        for message in [Request.networkTotals.message, Request.networkSample.message] {
            xpc_dictionary_set_int64(message, "pid", 1)
            XCTAssertNil(Request(message))
        }
        let badRAM = Request.ram(combined: false, limit: 1).message
        xpc_dictionary_set_string(badRAM, "combined", "true")
        XCTAssertNil(Request(badRAM))
        let badPing = Request.ping.message
        xpc_dictionary_set_string(badPing, "path", "/")
        XCTAssertNil(Request(badPing))
        XCTAssertThrowsError(try CollectorClient(signingCertificate: "invalid").ping()) {
            XCTAssertEqual($0 as? CollectorClientError, .untrusted)
        }
    }

    func testRepliesExposeOnlyRequestedCounters() throws {
        let usage = ProcessUsage(pid: 7, usage: 2.5)
        let process: NSDictionary = ["_0": [["pid": 7, "usage": 2.5]]]
        let disk = DiskUsage(pid: 7, read: 2, write: 3, elapsedSeconds: 0.5)
        let network = NetworkUsage(pid: 7, download: 4, upload: 5)
        let cases: [(Reply, NSDictionary)] = [
            (.cpu([usage]), ["cpu": process]),
            (.ram([usage]), ["ram": process]),
            (.power([usage]), ["power": process]),
            (.disk([disk]), ["disk": ["_0": [["pid": 7, "read": 2, "write": 3, "elapsedSeconds": 0.5]]]]),
            (.network([network]), ["network": ["_0": [["pid": 7, "download": 4, "upload": 5]]]]),
            (.networkTotals(count: 1, download: 4, upload: 5), ["networkTotals": ["count": 1, "download": 4, "upload": 5]]),
            (.networkSample(count: 1, download: 4, upload: 5, uptime: 1.25),
             ["networkSample": ["count": 1, "download": 4, "upload": 5, "uptime": 1.25]])
        ]
        for (reply, expected) in cases {
            let data = try JSONEncoder().encode(reply)
            XCTAssertEqual(try JSONSerialization.jsonObject(with: data) as? NSDictionary, expected)
        }
    }

    func testReplyRejectsExtraFieldsAndOversizedValidJSON() throws {
        let message = xpc_dictionary_create_empty()
        var data = try JSONEncoder().encode(Reply.pong)
        data.append(Data(repeating: 0x20, count: 4096 - data.count))
        data.withUnsafeBytes { xpc_dictionary_set_data(message, "v1", $0.baseAddress, $0.count) }
        guard case .pong? = Reply.decode(message) else { return XCTFail() }
        xpc_dictionary_set_string(message, "path", "/")
        XCTAssertNil(Reply.decode(message))
        xpc_dictionary_set_value(message, "path", nil)
        data.append(0x20)
        data.withUnsafeBytes { xpc_dictionary_set_data(message, "v1", $0.baseAddress, $0.count) }
        XCTAssertNil(Reply.decode(message))
    }

    func testConcurrentReadersShareDenialAndResumeFromLastCompleteScan() {
        var scans = 0, time = 0.0
        let rankings = Rankings(source: SnapshotSource {
            scans += 1
            let sample = ProcessSample(responsiblePID: 1, start: 1, timestamp: UInt64(scans),
                                       cpuTicks: 0, footprint: 32, bytesRead: UInt64(scans), bytesWritten: 0, idleWakeups: 0)
            let samples = Dictionary(uniqueKeysWithValues: (Int32(1)...16).map { ($0, sample) })
            return ProcessSnapshot(timestampNS: UInt64(scans), samples: samples, denied: scans == 2 ? 1 : 0, exited: 0, failed: 0)
        }, now: { time })
        let requests = (0..<16).map { _ in Request.disk(token: UUID(), limit: 15) }
        for round in 1...3 {
            time = Double(round)
            DispatchQueue.concurrentPerform(iterations: requests.count) { index in
                switch (round, rankings.handle(requests[index])) {
                case (1, .warmingUp), (2, .permissionDenied): break
                case (3, .disk(let rows)):
                    XCTAssertEqual(rows.map(\.pid), Array(Int32(1)...15))
                    XCTAssertEqual(rows.map(\.read), Array(repeating: 2, count: 15))
                default: XCTFail("Unexpected reply in round \(round)")
                }
            }
            XCTAssertEqual(scans, round)
        }
    }

    func testIncompleteScanNeverEstablishesBaseline() {
        let token = UUID()
        var time = 0.0
        let rankings = Rankings(source: SnapshotSource {
            ProcessSnapshot(timestampNS: UInt64(time * 1e9), samples: [:], denied: time == 0 ? 1 : 0, exited: 0, failed: time == 1 ? 1 : 0)
        }, now: { time })
        guard case .permissionDenied = rankings.handle(.cpu(token: token, limit: 1)) else { return XCTFail() }
        time = 1
        guard case .scanFailed = rankings.handle(.ram(combined: true, limit: 1)) else { return XCTFail() }
        time = 2
        guard case .warmingUp = rankings.handle(.cpu(token: token, limit: 1)) else { return XCTFail() }
        time = 3
        guard case .cpu(let rows) = rankings.handle(.cpu(token: token, limit: 1)) else { return XCTFail() }
        XCTAssertTrue(rows.isEmpty)
    }

    func testIndependentBaselinesShareScansAndExpire() {
        let token = UUID()
        var time = 0.0, scans = 0
        let rankings = Rankings(source: SnapshotSource {
            scans += 1
            let usage = ProcessSample(responsiblePID: 1, start: 1, timestamp: UInt64(scans * 10),
                                      cpuTicks: UInt64(scans * 5), footprint: 32,
                                      bytesRead: 0, bytesWritten: UInt64(scans), idleWakeups: UInt64(scans * 10))
            return ProcessSnapshot(timestampNS: UInt64(time * 1e9), samples: [1: usage], denied: 0, exited: 0, failed: 0)
        }, now: { time })
        let cpu = Request.cpu(token: token, limit: 1)
        let disk = Request.disk(token: token, limit: 1)
        let power = Request.power(token: token, limit: 1)
        guard case .pong = rankings.handle(.ping) else { return XCTFail() }
        XCTAssertEqual(scans, 0)
        guard case .warmingUp = rankings.handle(cpu), case .warmingUp = rankings.handle(disk),
              case .warmingUp = rankings.handle(power),
              case .ram(let memory) = rankings.handle(.ram(combined: false, limit: 1)) else { return XCTFail() }
        XCTAssertEqual(memory.first?.usage, 32)
        XCTAssertEqual(scans, 1)
        time += 1
        guard case .cpu(let rows) = rankings.handle(cpu) else { return XCTFail() }
        XCTAssertEqual(rows.first?.usage, 50)
        time += 1
        guard case .disk(let transfers) = rankings.handle(disk),
              case .warmingUp = rankings.handle(.cpu(token: UUID(), limit: 1)) else { return XCTFail() }
        guard case .power(let battery) = rankings.handle(power) else { return XCTFail() }
        XCTAssertEqual(battery.first?.usage, 0.5)
        XCTAssertEqual(transfers.first?.write, 2)
        XCTAssertEqual(scans, 3)
        time += 181
        guard case .warmingUp = rankings.handle(disk) else { return XCTFail() }
    }
}
