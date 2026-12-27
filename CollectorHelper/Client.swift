import Foundation
import Collector

private func fail(_ message: String) -> Never {
    fputs(message + "\n", stderr)
    exit(1)
}

// Run the reference command only in the unprivileged validator.
private func reference() -> [(Int32, Double)] {
    let top = Process()
    top.executableURL = URL(fileURLWithPath: "/usr/bin/top")
    top.arguments = ["-l", "1", "-o", "mem", "-stats", "pid,mem"]
    top.environment = ["LC_ALL": "C"]
    let pipe = Pipe()
    top.standardOutput = pipe
    do { try top.run() } catch { fail("Cannot start top") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    top.waitUntilExit()
    let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
    guard top.terminationStatus == 0, let header = lines.firstIndex(where: { $0.hasPrefix("PID ") }),
          lines.count > header + 1 else { fail("Missing reference") }
    let scales: [Character: Double] = ["B": 1, "K": 1024, "M": 1048576, "G": 1073741824, "T": 1099511627776]
    return lines.dropFirst(header + 1).map {
        let parts = $0.split(whereSeparator: \.isWhitespace)
        guard parts.count == 2, let pid = Int32(parts[0].prefix(while: \.isNumber)) else { fail("Invalid PID") }
        var value = parts[1]
        if value.last == "+" || value.last == "-" { value.removeLast() }
        guard let unit = value.popLast(), let scale = scales[unit], let number = Double(value) else {
            fail("Invalid memory value")
        }
        return (pid, number * scale)
    }
}

private func compare(_ label: String, _ rows: [ProcessUsage], _ baseline: [(Int32, Double)]) {
    let expected = baseline.prefix(8)
    guard rows.count == expected.count, Set(rows.map(\.pid)).count == rows.count,
          rows.allSatisfy({ $0.usage >= 0 && $0.usage.isFinite }) else { fail("Malformed ranking") }
    let errors = expected.compactMap { pid, value in
        rows.first { $0.pid == pid }.map { abs($0.usage - value) / 1048576 }
    }
    guard !errors.isEmpty else { fail("No matching rows") }
    let same = zip(rows, expected).filter { $0.0.pid == $0.1.0 }.count
    print(label, "overlap=\(errors.count)/\(expected.count) sameRank=\(same)",
          String(format: "matchedMAE_MiB=%.3f", errors.reduce(0, +) / Double(errors.count)))
}

@main
enum Client {
    static func main() {
        let args = CommandLine.arguments
        guard geteuid() != 0, args.count == 5, ["system", "gui"].contains(args[3]) else { exit(2) }
        let system = args[3] == "system"
        let expected = args[4]
        let rows = expected == "compare" ? reference() : []
        var buffer = [UInt8](repeating: 0, count: 8192)
        alarm(10)
        let start = DispatchTime.now().uptimeNanoseconds
        let size = get_ram(args[1], args[2], system ? 1 : 0, &buffer, buffer.count)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        alarm(0)
        if expected == "reject-client" && size == -3 { print("rejected client"); return }
        if expected == "reject-server" && size == -2 { print("rejected server"); return }
        guard ["scan", "compare"].contains(expected), size > 0,
              let report = try? JSONDecoder().decode(Report.self, from: Data(buffer.prefix(Int(size)))),
              report.readable > 0 else { fail("Unexpected reply (\(size))") }
        print("readable=\(report.readable) denied=\(report.denied) exited=\(report.exited) failed=\(report.failed)",
              String(format: "scanCPU_ms=%.3f roundTrip_ms=%.3f", Double(report.cpuNS)/1e6, elapsed))
        if report.denied != 0 || report.failed != 0 {
            guard report.individual == nil, report.combined == nil, !system, expected == "scan" else {
                fail("Incomplete scan")
            }
            print("rankings withheld")
            return
        }
        guard let individual = report.individual, let combined = report.combined else { fail("Missing rankings") }
        if expected == "scan" { return }
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -1), "responsibility_get_pid_responsible_for_pid")
        else { fail("Missing responsible PID lookup") }
        let owner = unsafeBitCast(symbol, to: (@convention(c) (pid_t) -> pid_t).self)
        var totals = [Int32: Double]()
        for (pid, bytes) in rows {
            let id = owner(pid)
            totals[id == -1 ? pid : id, default: 0] += bytes
        }
        compare("individual", individual, rows)
        compare("combined", combined, totals.map { ($0.key, $0.value) }.sorted {
            $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1
        })
    }
}
