import Collector

// Validation contract. Never serialize the system-wide process table.
struct Report: Codable {
    let readable, denied, exited, failed: Int
    let cpuNS: UInt64
    let individual, combined: [ProcessUsage]?
}
