import Foundation
@testable import Kit

func check(_ ok: Bool, line: Int = #line) {
    if !ok { fputs("History check failed at line \(line)\n", stderr); exit(1) }
}

let args = CommandLine.arguments
guard args.count == 3, let minute = Double(args[2]), minute.isFinite else { exit(2) }
let files = FileManager.default
guard getuid() != 0, let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
      let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
      support.resolvingSymlinksInPath().path == URL(fileURLWithPath: home + "/Library/Application Support").resolvingSymlinksInPath().path else {
    fputs("Expected an isolated history directory\n", stderr)
    exit(1)
}

DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
    fputs("History probe timed out\n", stderr)
    exit(1)
}
let db = DB.shared
check(files.fileExists(atPath: support.appendingPathComponent("Lowverhead/lldb/CURRENT").path))
let key = "Sensors@HistoryProbe"
let field = "GPU/~1"
let fraction = 37.0 / 1379
let path = "/field:GPU~1~01"
func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: minute + seconds) }
func record(_ values: [String: Double], _ seconds: Double, duration: Double = 1) {
    db.recordHistory(key: key, value: values, at: date(seconds), duration: duration)
}

switch args[1] {
case "write":
    record([field: 0, "idle": 0], 58, duration: 2)
    record([field: 6], 61, duration: 3) // Two seconds before the boundary, one after.
    db.flush()
    exit(0)
case "append":
    record([field: 12], 65, duration: 2)
    db.flush()
    record([field: 5], 63, duration: 2) // Older than the persisted snapshot.
    record([:], 122)
    record([field: 0, "fraction": fraction], 241)
    for invalid in [Double.nan, .infinity, -.infinity] {
        record([field: 9, "bad": invalid], 242)
        record([field: 9], 243, duration: invalid)
    }
    record([field: 9], 244, duration: 0)
    struct Nested: Encodable {
        let active = true
        let samples = [4.0]
    }
    db.recordHistory(key: key, value: Nested(), at: date(301))
case "replay": break
default: exit(2)
}

// Compare the stored + pending view and a fresh process reading the flushed database.
db.loadHistory(key: key, from: date(0), to: date(360)) { buckets in
    check(buckets.map(\.timestamp) == [0, 60, 120, 240, 300].map(date))
    func verify(_ index: Int, _ recorded: Double, _ snapshot: [String: Double]) {
        let bucket = buckets[index]
        check(bucket.recordedAt == date(recorded))
        check((try? JSONDecoder().decode([String: Double].self, from: bucket.snapshot)) == snapshot)
    }
    verify(0, 61, [field: 6])
    verify(1, 65, [field: 12])
    verify(2, 122, [:])
    verify(3, 241, [field: 0, "fraction": fraction])
    check(Set(buckets[0].values.keys) == [path, "/field:idle"])
    check(buckets[1].values.count == 1 && buckets[2].values.isEmpty)
    check(buckets[3].values.count == 2 && buckets[3].values[path]?.count == 1)
    check(buckets[3].values["/field:fraction"]?.average == fraction)
    check(buckets[4].values.count == 1 && buckets[4].values["/field:samples/index:0"]?.average == 4)
    let first = buckets[0].values[path], second = buckets[1].values[path]
    check(first?.minimum == 0 && first?.maximum == 6 && first?.count == 2 && first?.duration == 4)
    check(second?.minimum == 5 && second?.maximum == 12 && second?.count == 3 && second?.duration == 5)
    var preview = PreviewHistory(hours: 1, now: date(241))
    preview.buckets = buckets
    check(preview.points(field).suffix(5).map { $0?.value } == [3, 8, nil, nil, 0])
    check(preview.points("idle").suffix(5).map { $0?.value } == [0, nil, nil, nil, nil])
    if args[1] == "append" { db.flush() }
    print("PASS history \(args[1])")
    exit(0)
}
dispatchMain()
