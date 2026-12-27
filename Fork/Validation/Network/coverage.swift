import Collector
import Foundation

// Only print aggregates. Do not log endpoints or process names.
@main enum Coverage {
    static func baseline() throws -> NetworkSnapshot {
        let task = Process()
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        task.arguments = ["-n", "-P", "-L", "1", "-J", "bytes_in,bytes_out"]
        task.standardOutput = pipe
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        guard task.terminationStatus == 0, lines.first?.hasPrefix(",bytes_in,bytes_out") == true else {
            throw CollectorError.scanFailed
        }
        var rows = NetworkSnapshot()
        for line in lines.dropFirst() {
            let fields = line.split(separator: ",").suffix(3)
            guard fields.count == 3, let suffix = fields.first?.split(separator: ".").last,
                  let pid = Int32(suffix), let rx = Int64(fields[fields.startIndex + 1]),
                  let tx = Int64(fields[fields.startIndex + 2]) else { throw CollectorError.scanFailed }
            rows[pid] = NetworkCounter(identity: 0, download: rx, upload: tx)
        }
        return rows
    }

    static func main() {
        do {
            guard let api = NetworkStatistics.shared else { throw CollectorError.scanFailed }
            var passed = true
            for _ in 0..<3 {
                let first = try baseline()
                let start = ProcessInfo.processInfo.systemUptime
                let native = try api.snapshot()
                let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
                let last = try baseline()
                let stable = Set(first.keys).intersection(last.keys)
                let missing = stable.subtracting(native.keys).count
                let extra = Set(native.keys).subtracting(first.keys).subtracting(last.keys).count
                let outside = stable.filter { pid in
                    guard let value = native[pid], let a = first[pid], let b = last[pid] else { return false }
                    func between(_ v: Int64, _ x: Int64, _ y: Int64) -> Bool { (min(x,y)...max(x,y)).contains(v) }
                    return !between(value.upload, a.upload, b.upload) || !between(value.download, a.download, b.download)
                }.count
                print("uid=\(geteuid()) before=\(first.count) native=\(native.count) after=\(last.count) common=\(stable.count) missing=\(missing) extra=\(extra) outside=\(outside) ms=\(ms)")
                if stable.isEmpty || missing + extra + outside > 0 { passed = false }
            }
            if !passed { exit(1) }
        } catch {
            print("Coverage check failed: \(error)")
            exit(2)
        }
    }
}
