@testable import CollectorClient
import Foundation

func fail(_ reason: String) -> Never {
    fputs(reason + "\n", stderr)
    exit(1)
}

func expect(_ expected: CollectorClientError, _ operation: () throws -> Void) {
    do {
        try operation()
        fail("Expected \(expected)")
    } catch {
        guard error as? CollectorClientError == expected else { fail("Expected \(expected), got \(error)") }
    }
}

let args = CommandLine.arguments
guard args.count == 4, geteuid() != 0 else { exit(2) }
let client = CollectorClient(service: args[1], signingCertificate: args[2])
switch args[3] {
case "reject":
    expect(.untrusted, client.ping)
case "dropped":
    // XPC drops an untrusted sender before the service can reply.
    expect(.unavailable, client.ping)
case "session":
    while let op = readLine() {
        switch op {
        case "ping":
            do { try client.ping() } catch { fail("Ping failed: \(error)") }
        case "parallel":
            DispatchQueue.concurrentPerform(iterations: 16) { i in
                if i.isMultiple(of: 2) {
                    do { try client.ping() } catch { fail("Concurrent ping failed: \(error)") }
                } else {
                    expect(.invalidRequest) { _ = try client.ram(combined: false, limit: 16) }
                }
            }
        case "timeout":
            let start = ProcessInfo.processInfo.systemUptime
            expect(.timeout, client.ping)
            guard (1.9..<4).contains(ProcessInfo.processInfo.systemUptime - start) else { fail("Unexpected timeout") }
        default: exit(2)
        }
        print(op)
        fflush(stdout)
    }
    exit(0)
case "scan":
    do {
        try client.ping()
        expect(.invalidRequest) { _ = try client.ram(combined: false, limit: 16) }
        expect(.invalidRequest) { _ = try client.network(token: UUID(), limit: 16) }
        expect(.permissionDenied) { _ = try client.network(token: UUID(), limit: 8) }
        expect(.permissionDenied) { _ = try client.networkTotals() }
        expect(.permissionDenied) { _ = try client.networkSample() }
        let cpu = UUID(), disk = UUID(), power = UUID()
        do {
            let ram = try client.ram(combined: true, limit: 8)
            guard !ram.isEmpty, ram.count <= 8 else { fail("Invalid memory ranking") }
        } catch CollectorClientError.permissionDenied {
            expect(.permissionDenied) { _ = try client.cpu(token: cpu, limit: 8) }
            expect(.permissionDenied) { _ = try client.disk(token: disk, limit: 8) }
            expect(.permissionDenied) { _ = try client.power(token: power, limit: 8) }
            print("Permission denied, all four rankings withheld")
            exit(0)
        }
        expect(.warmingUp) { _ = try client.cpu(token: cpu, limit: 8) }
        expect(.warmingUp) { _ = try client.disk(token: disk, limit: 8) }
        expect(.warmingUp) { _ = try client.power(token: power, limit: 8) }
        sleep(1)
        let usage = try client.cpu(token: cpu, limit: 8)
        let transfers = try client.disk(token: disk, limit: 8)
        let battery = try client.power(token: power, limit: 8)
        guard !battery.isEmpty, battery.count <= 8 else { fail("Invalid POWER ranking") }
        guard !usage.isEmpty, usage.count <= 8, transfers.count <= 8 else { fail("Invalid delta ranking") }
        print("CPU rows=\(usage.count), disk rows=\(transfers.count), POWER rows=\(battery.count)")
    } catch { fail("Failed: \(error)") }
default: exit(2)
}
print("Passed \(args[3])")
