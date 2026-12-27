import Foundation

func smcKeys() -> [String] {
    var known = Set(CommandLine.arguments.dropFirst())
    let fanCount = Int(SMC.shared.getValue("FNum") ?? 0)
    for i in 0..<fanCount { known.insert("F\(i)Ac") }
    let keys = SMC.shared.getAllKeys().filter { key in
        guard known.contains(key) else { return false }
        let value = SMC.shared.getValue(key) ?? 0
        if key.hasPrefix("T") { return value != 0 && value <= 110 }
        if key.hasPrefix("I") { return value <= 100 }
        return true
    }
    guard !keys.isEmpty else { fail("No matching SMC keys") }
    print("SMC keys=\(keys.count)", keys.joined(separator: " "))
    return keys
}

let keys = smcKeys()
var missing = [String: Int]()
let full = Energy(filtered: false)
let filtered = Energy(filtered: true)
var a = full.sample()
var b = filtered.sample()
guard a.labels == b.labels, a.labels.count == filtered.count else {
    fail("Channel mismatch: \(a.labels) vs \(b.labels)")
}
print("Energy Model full=\(full.count) filtered=\(filtered.count)", a.labels)
var smcTime = Timing(), fullTime = Timing(), filteredTime = Timing()
var differences = a.labels.map { _ in [Double]() }
let firstA = a, firstB = b
let rounds = 40
for round in 0..<rounds {
    Thread.sleep(forTimeInterval: 0.2)
    autoreleasepool {
        let readings = smcTime.measure { keys.map { SMC.shared.getValue($0) } }
        for (key, value) in zip(keys, readings) {
            guard let value else { missing[key, default: 0] += 1; continue }
            guard value.isFinite else { fail("Non-finite SMC value: \(key)") }
        }
        let previousA = a, previousB = b
        if round.isMultiple(of: 2) {
            a = fullTime.measure { full.sample() }
            b = filteredTime.measure { filtered.sample() }
        } else {
            b = filteredTime.measure { filtered.sample() }
            a = fullTime.measure { full.sample() }
        }
        let wattsA = a.watts(since: previousA), wattsB = b.watts(since: previousB)
        for i in differences.indices { differences[i].append(abs(wattsA[i] - wattsB[i])) }
    }
}
smcTime.printSummary("SMC")
print("SMC nil counts", missing.keys.sorted().map { "\($0)=\(missing[$0]!)" }.joined(separator: " "))
fullTime.printSummary("full")
filteredTime.printSummary("filtered")
let meanA = a.watts(since: firstA), meanB = b.watts(since: firstB)
for i in differences.indices {
    print(a.labels[i], String(format: "mean W full=%.5f filtered=%.5f", meanA[i], meanB[i]),
          "abs delta W p50/p90=\(percentiles(differences[i]))",
          meanA[i] == 0 || meanB[i] == 0 ? "UNCHANGED COUNTER" : "")
}
if keys.allSatisfy({ missing[$0] == rounds }) { fail("No numeric SMC readings") }
if !meanA.contains(where: { $0 > 0 }) || !meanB.contains(where: { $0 > 0 }) {
    fail("No advancing energy counters in at least one subscription")
}
