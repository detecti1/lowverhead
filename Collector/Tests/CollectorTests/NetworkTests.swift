import XCTest
import Collector
import CollectorProtocol
@testable import LowverheadCollector

final class NetworkTests: XCTestCase {
    func testOrdinaryServiceWithholdsIncompleteResults() throws {
        try XCTSkipIf(geteuid() == 0)
        let service = Rankings()
        guard case .permissionDenied = service.handle(.networkTotals),
              case .permissionDenied = service.handle(.networkSample),
              case .permissionDenied = service.handle(.network(token: UUID(), limit: 5)) else { return XCTFail() }
    }

    func testUnresolvedLiveSourceInvalidatesWholeSnapshot() {
        let first = UnsafeRawPointer(bitPattern: 1)!
        let second = UnsafeRawPointer(bitPattern: 2)!
        let row: NSDictionary = ["processID": 7, "uniqueProcessID": 11, "rxBytes": 10, "txBytes": 20]
        var sources: [NetworkStatistics.Source: NSDictionary?] = [first: row, second: nil]
        XCTAssertNil(NetworkStatistics.aggregate(sources))
        sources[second] = row
        XCTAssertEqual(NetworkStatistics.aggregate(sources)?[7]?.download, 20)
        sources.removeValue(forKey: second)
        XCTAssertEqual(NetworkStatistics.aggregate(sources)?[7]?.download, 10)
        XCTAssertEqual(NetworkStatistics.aggregate([:]), [:])
    }

    func testLoopbackCountersDisappearWhenTheSocketCloses() throws {
        let api = try XCTUnwrap(NetworkStatistics.shared)
        let pid = getpid()
        let before = try api.snapshot()[pid]
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return XCTFail("socket") }
        let during: NetworkCounter
        do {
            defer { close(fd) }
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let payload = [UInt8](repeating: 7, count: 512)
            var size = socklen_t(address.sin_len)
            var timeout = timeval(tv_sec: 1, tv_usec: 0)
            guard setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0
            else { return XCTFail("SO_RCVTIMEO") }
            try withUnsafeMutablePointer(to: &address) { ptr in
                try ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { destination in
                    guard Darwin.bind(fd, destination, size) == 0, getsockname(fd, destination, &size) == 0,
                          sendto(fd, payload, payload.count, 0, destination, size) == payload.count
                    else { throw CollectorError.scanFailed }
                }
            }
            var received = payload
            XCTAssertEqual(recv(fd, &received, received.count, 0), payload.count)
            during = try XCTUnwrap(api.snapshot()[pid])
            XCTAssertEqual(during.download, (before?.download ?? 0) + Int64(payload.count))
            XCTAssertEqual(during.upload, (before?.upload ?? 0) + Int64(payload.count))
        }
        XCTAssertEqual(try api.snapshot()[pid], before)
    }

    func testSharedTotalsKeepTheScanUptimeAcrossTransport() throws {
        var now = 1.0, scans = 0
        var bytes: Int64 = 0
        let source = NetworkRankings(scan: {
            scans += 1
            return [1: NetworkCounter(identity: 1, download: bytes, upload: 0)]
        }, now: { now })
        func sample() throws -> (Int64, TimeInterval) {
            let data = try JSONEncoder().encode(source.totals(includeUptime: true))
            guard case let .networkSample(1, download, 0, uptime) = try JSONDecoder().decode(Reply.self, from: data)
            else { throw CollectorError.scanFailed }
            return (download, uptime)
        }
        _ = try source.ranking(token: UUID(), limit: 1)
        now = 1.040
        let first = try sample()
        XCTAssertEqual(first.1, 1)
        XCTAssertEqual(scans, 1)
        now = 1.065
        bytes = 65_000
        let second = try sample()
        XCTAssertEqual(scans, 2)
        XCTAssertEqual(second.0 - first.0, 65_000)
        XCTAssertEqual(second.1 - first.1, 0.065, accuracy: 1e-9)
    }

    func testRankingAndTotalsShareOnlyTheSnapshot() throws {
        var time = 0.0, scans = 0
        var samples: NetworkSnapshot = [
            1: NetworkCounter(identity: 1, download: 10, upload: 20),
            2: NetworkCounter(identity: 2, download: 30, upload: 40),
            3: NetworkCounter(identity: 3, download: 50, upload: 60),
            4: NetworkCounter(identity: 4, download: 70, upload: 80)
        ]
        let source = NetworkRankings(scan: { scans += 1; return samples }, now: { time })
        let first = UUID(), second = UUID()
        guard case .networkTotals(4, 160, 200) = try source.totals(includeUptime: false),
              case .warmingUp = try source.ranking(token: first, limit: 5) else { return XCTFail() }
        XCTAssertEqual(scans, 1)

        time = 1
        samples[1]?.download += 1
        guard case .warmingUp = try source.ranking(token: second, limit: 1) else { return XCTFail() }
        time = 2
        samples[1] = NetworkCounter(identity: 1, download: 21, upload: 0)
        samples[2]?.upload += 12
        samples[3] = NetworkCounter(identity: 30, download: 10000, upload: 20000)
        samples[4] = nil
        guard case let .network(rows) = try source.ranking(token: first, limit: 5),
              case let .network(short) = try source.ranking(token: second, limit: 1),
              case .networkTotals(3, 10051, 20052) = try source.totals(includeUptime: false) else { return XCTFail() }
        XCTAssertEqual(scans, 3)
        XCTAssertEqual(rows.map(\.pid), [2, 1])
        XCTAssertEqual(rows.map(\.upload), [6, 0])
        XCTAssertEqual(rows.map(\.download), [0, 5])
        XCTAssertEqual(short.map(\.upload), [12])
        time += 180
        guard case .warmingUp = try source.ranking(token: first, limit: 5) else { return XCTFail() }
    }
}
