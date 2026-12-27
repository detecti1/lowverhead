// Run with the current user's permissions. Only aggregate results leave this process.
import Foundation
import Darwin

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(1)
}

func rounded(_ value: Double) -> String { String(format: "%.3f", value) }

func childCPUms() -> Double {
    var usage = rusage()
    guard getrusage(RUSAGE_CHILDREN, &usage) == 0 else { fail("Cannot read child CPU time") }
    func milliseconds(_ time: timeval) -> Double {
        Double(time.tv_sec) * 1000 + Double(time.tv_usec) / 1000
    }
    return milliseconds(usage.ru_utime) + milliseconds(usage.ru_stime)
}

struct TimerSample {
    let wall = DispatchTime.now().uptimeNanoseconds
    let cpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)

    func elapsed() -> String {
        let end = TimerSample()
        let wallMs = Double(end.wall - wall) / 1e6
        let cpuMs = Double(end.cpu - cpu) / 1e6
        return "wallMs=\(rounded(wallMs)) selfCpuMs=\(rounded(cpuMs))"
    }
}

struct Sample {
    let start, timestamp, cpuTicks, footprint: UInt64

    func cpuPercent(since previous: Sample) -> Double? {
        guard previous.start == start, timestamp > previous.timestamp, cpuTicks >= previous.cpuTicks else {
            return nil
        }
        // Both clocks use Mach absolute time units. A busy core is 100%.
        return 100 * Double(cpuTicks - previous.cpuTicks) / Double(timestamp - previous.timestamp)
    }
}

struct Scan {
    var samples: [pid_t: Sample] = [:]
    var denied = 0, exited = 0, otherErrors = 0

    init() {
        let begin = TimerSample()
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { fail("Cannot size PID list") }
        var pids = [pid_t](repeating: 0, count: Int(count) + 128)
        let listed = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard listed > 0, listed < pids.count else { fail("Missing or truncated PID list") }
        var usage = rusage_info_current()
        for pid in pids.prefix(Int(listed)) {
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: (rusage_info_t?).self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, $0)
                }
            }
            if status == 0 {
                samples[pid] = Sample(start: usage.ri_proc_start_abstime, timestamp: mach_absolute_time(),
                                      cpuTicks: usage.ri_user_time + usage.ri_system_time, footprint: usage.ri_phys_footprint)
            } else {
                switch errno {
                case EPERM, EACCES: denied += 1
                case ESRCH: exited += 1
                default: otherErrors += 1
                }
            }
        }
        let timing = begin.elapsed()
        print("scan listed=\(listed) readable=\(samples.count) denied=\(denied) exited=\(exited) other=\(otherErrors) \(timing)")
        guard !samples.isEmpty else { fail("No readable processes") }
    }
}

typealias Row = (pid: pid_t, value: Double)

func parse(_ line: Substring) -> Row? {
    let fields = line.split(whereSeparator: \.isWhitespace)
    guard fields.count == 2 else { return nil }
    var token = fields[0]
    while token.last == "*" { token.removeLast() }
    guard token.allSatisfy(\.isNumber), let pid = pid_t(token) else { return nil }
    var metric = fields[1]
    if metric.last == "+" || metric.last == "-" { metric.removeLast() }
    let units: [Character: Double] = ["B": 1, "K": 1024, "M": 1048576, "G": 1073741824, "T": 1099511627776]
    let factor = metric.last.flatMap { units[$0] }
    if factor != nil { metric.removeLast() }
    guard let value = Double(metric), value.isFinite, value >= 0 else { return nil }
    return (pid, value * (factor ?? 1))
}

func baseline(_ path: String, _ args: [String]) -> [Row] {
    let children = childCPUms()
    let begin = TimerSample()
    let command = Process()
    command.executableURL = URL(fileURLWithPath: path)
    command.arguments = args
    command.environment = ["LC_ALL": "C"]
    let pipe = Pipe()
    command.standardOutput = pipe
    do { try command.run() } catch { fail("Cannot launch \(path): \(error)") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    command.waitUntilExit()
    let timing = begin.elapsed()
    print("\(path) \(timing) childCpuMs=\(rounded(childCPUms() - children))")
    let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
    guard command.terminationStatus == 0,
          let header = lines.firstIndex(where: { $0.split(whereSeparator: \.isWhitespace).first == "PID" }) else {
        fail("Missing baseline from \(path)")
    }
    let body = lines.dropFirst(header + 1)
    let rows = body.compactMap(parse)
    guard !rows.isEmpty, rows.count == body.count, Set(rows.map(\.pid)).count == rows.count else {
        fail("Unexpected baseline rows from \(path)")
    }
    return rows
}

func compare(_ baseline: [Row], _ candidate: [pid_t: Double], limit: Int = 8) -> String {
    // Keep the reference in command order, including processes missing from libproc.
    let head = baseline.prefix(limit).map(\.pid)
    let ranked = candidate.sorted {
        $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
    }.prefix(limit).map(\.key)
    let overlap = Set(head).intersection(ranked).count
    let sameRank = zip(head, ranked).filter(==).count
    let errors = baseline.compactMap { row in candidate[row.pid].map { abs($0 - row.value) } }.sorted()
    let headErrors = baseline.prefix(limit).compactMap { row in candidate[row.pid].map { abs($0 - row.value) } }
    let coverage = "matched=\(errors.count)/\(baseline.count) candidate=\(candidate.count)"
    let ranks = "headReadable=\(headErrors.count)/\(head.count) overlap=\(overlap) sameRank=\(sameRank)"
    guard let maxError = errors.last else { return "\(coverage) \(ranks) noComparableValues" }
    let headMAE = headErrors.isEmpty ? "NA" : rounded(headErrors.reduce(0, +) / Double(headErrors.count))
    let p95 = errors[Int(ceil(Double(errors.count) * 0.95)) - 1]
    return "\(coverage) \(ranks) headMAE=\(headMAE) p95Abs=\(rounded(p95)) maxAbs=\(rounded(maxError))"
}

// Compare both sources using a single mapping, as in RAM.ProcessReader.
func grouped(_ rows: [Row], owners: [pid_t: pid_t]) -> [pid_t: Double] {
    var totals = [pid_t: Double]()
    for row in rows { totals[owners[row.pid] ?? row.pid, default: 0] += row.value }
    return totals
}

#if TEST
let old = Sample(start: 1, timestamp: 10, cpuTicks: 10, footprint: 0)
precondition(Sample(start: 1, timestamp: 20, cpuTicks: 25, footprint: 0).cpuPercent(since: old) == 150)
precondition(Sample(start: 2, timestamp: 20, cpuTicks: 25, footprint: 0).cpuPercent(since: old) == nil)
precondition(Sample(start: 1, timestamp: 20, cpuTicks: 5, footprint: 0).cpuPercent(since: old) == nil)
precondition(parse(" 42* 12M+ ")?.value == 12 * 1048576)
precondition(parse("0 123B-")?.value == 123)
precondition(parse("42x 2M") == nil && parse("42*1 2M") == nil && parse("-1 3.2") == nil)
precondition(grouped([(1, 1), (2, 3), (3, 5)], owners: [2: 1]) == [1: 4, 3: 5])
let result = compare([(1, 10), (2, 6), (3, 4)], [2: 7, 3: 4], limit: 2)
precondition(result == "matched=2/3 candidate=2 headReadable=1/2 overlap=1 sameRank=0 headMAE=1.000 p95Abs=1.000 maxAbs=1.000")
print("PASS")
#else
let first = Scan()
Thread.sleep(forTimeInterval: 1)
let second = Scan()
let ps = baseline("/bin/ps", ["-Aceo pid,pcpu", "-r"])
var cpu: [pid_t: Double] = [:]
for (pid, sample) in second.samples {
    if let previous = first.samples[pid] { cpu[pid] = sample.cpuPercent(since: previous) }
}
print("cpu_pp", compare(ps, cpu))
let top = baseline("/usr/bin/top", ["-l", "1", "-o", "mem", "-stats", "pid,mem"])
let last = Scan()
let mib = 1048576.0
let reference: [Row] = top.map { ($0.pid, $0.value / mib) }
let native = last.samples.mapValues { Double($0.footprint) / mib }
print("footprint_MiB", compare(reference, native))

guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -1), "responsibility_get_pid_responsible_for_pid")
else { fail("Cannot validate RAM groups without responsible PID lookup") }
let responsible = unsafeBitCast(symbol, to: (@convention(c) (pid_t) -> pid_t).self)
var owners = [pid_t: pid_t]()
for pid in Set(reference.map(\.pid)).union(native.keys) {
    let owner = responsible(pid)
    owners[pid] = owner == -1 ? pid : owner
}
let expected: [Row] = grouped(reference, owners: owners).map { ($0.key, $0.value) }.sorted {
    $0.value == $1.value ? $0.pid < $1.pid : $0.value > $1.value
}
let actual = grouped(native.map { ($0.key, $0.value) }, owners: owners)
let missing = Set(reference.filter { native[$0.pid] == nil }.compactMap { owners[$0.pid] })
let incomplete = expected.prefix(8).filter { missing.contains($0.pid) }.count
print("combined_MiB headMissingMembers=\(incomplete)", compare(expected, actual))
// Isolate value differences from membership changes on the common PID set.
// Do not treat this diagnostic subset as an alternative ranking.
let head = Set(expected.prefix(8).map(\.pid))
let members = reference.filter { head.contains(owners[$0.pid] ?? $0.pid) }
let shared = members.filter { native[$0.pid] != nil }
let expectedSubset = grouped(shared, owners: owners)
let nativeSubset = grouped(shared.compactMap { row -> Row? in
    native[row.pid].map { (row.pid, $0) }
}, owners: owners)
let differences = expectedSubset.compactMap { pid, value in nativeSubset[pid].map { abs($0 - value) } }
if !differences.isEmpty {
    print("commonMembers=\(shared.count)/\(members.count) commonGroups=\(differences.count)/\(head.count)",
          "groupMAE_MiB=\(rounded(differences.reduce(0, +) / Double(differences.count)))")
}
#endif
