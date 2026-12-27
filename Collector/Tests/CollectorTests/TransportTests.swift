import XCTest
import XPC
@testable import Collector
@testable import CollectorClient
import CollectorProtocol
@testable import LowverheadCollector

final class TransportTests: XCTestCase {
    func testCertificateRequirementsAreRoleSpecific() throws {
        let pin = String(repeating: "a", count: 40)
        let app = try XCTUnwrap(codeRequirement(for: .app, certificate: pin))
        let service = try XCTUnwrap(codeRequirement(for: .collector, certificate: pin))
        XCTAssertNotEqual(app, service)
        XCTAssertTrue(app.contains("local.lowverhead.app"))
        XCTAssertTrue(service.contains(collectorService))
        XCTAssertTrue(service.contains("certificate leaf"))
        for invalid in ["", String(pin.dropLast()), pin + "0", pin.uppercased(), pin + " or true"] {
            XCTAssertNil(codeRequirement(for: .app, certificate: invalid))
        }
    }

    func testHandshakePreservesOldClientsAndDetectsOldDaemons() {
        let legacy = xpc_dictionary_create_empty()
        xpc_dictionary_set_int64(legacy, "v1", 1)
        let current = Request.ping.message
        XCTAssertEqual(xpc_dictionary_get_int64(current, "v1"), 9)
        guard case .ping? = Request(legacy) else { return XCTFail() }
        xpc_dictionary_set_int64(legacy, "v1", 6)
        guard case .ping? = Request(legacy), case .ping? = Request(current) else { return XCTFail() }
        let token = UUID()
        XCTAssertEqual(xpc_dictionary_get_int64(Request.cpu(token: token, limit: 8).message, "v1"), 3)
        XCTAssertEqual(xpc_dictionary_get_int64(Request.disk(token: token, limit: 8).message, "v1"), 4)
    }

    func testStrictRequestFields() {
        let token = UUID()
        guard case .cpu(token, 15)? = Request(Request.cpu(token: token, limit: 15).message),
              case .network(token, 8)? = Request(Request.network(token: token, limit: 8).message),
              case .networkTotals? = Request(Request.networkTotals.message),
              case .power(token, 8)? = Request(Request.power(token: token, limit: 8).message),
              case .disk(token, 1)? = Request(Request.disk(token: token, limit: 1).message),
              case .ram(true, 3)? = Request(Request.ram(combined: true, limit: 3).message) else {
            return XCTFail("Valid request rejected")
        }
        XCTAssertNil(Request(Request.cpu(token: token, limit: 16).message))
        XCTAssertNil(Request(Request.disk(token: token, limit: 0).message))
        XCTAssertNil(Request(Request.power(token: token, limit: 16).message))
        XCTAssertNil(Request(Request.network(token: token, limit: 16).message))
        let badTotals = Request.networkTotals.message
        xpc_dictionary_set_int64(badTotals, "pid", 1)
        XCTAssertNil(Request(badTotals))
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
