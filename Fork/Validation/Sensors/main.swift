import Foundation

func fail(_ reason: String) -> Never {
    fputs("ERROR \(reason)\n", stderr)
    exit(1)
}

func percentiles(_ values: [Double]) -> String {
    let sorted = values.sorted()
    let p90 = Int(ceil(Double(sorted.count) * 0.9)) - 1
    return String(format: "%.4f/%.4f", sorted[(sorted.count - 1) / 2], sorted[p90])
}

struct Timing {
    var cpu = [Double]()
    var wall = [Double]()

    mutating func measure<T>(_ read: () -> T) -> T {
        let start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        let before = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
        let value = read()
        let used = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - before
        let elapsed = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - start
        cpu.append(Double(used) / 1e6)
        wall.append(Double(elapsed) / 1e6)
        return value
    }

    func printSummary(_ label: String) {
        print("\(label) n=\(cpu.count) ms p50/p90 cpu=\(percentiles(cpu)) wall=\(percentiles(wall))")
    }
}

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

// Match SensorsReader.IOSensors() in traversal order. Multiple channels may
// map to one output. Compare every channel, including those overwritten later.
func output(_ name: String) -> String? {
    if name.hasSuffix("CPU Energy") { return "CPU" }
    if name.hasSuffix("GPU Energy") { return "GPU" }
    if name.hasPrefix("ANE") { return "ANE" }
    if name.hasPrefix("DRAM") { return "RAM" }
    if name.hasPrefix("PCI") && name.hasSuffix("Energy") { return "PCI" }
    return nil
}

func channels(_ report: CFDictionary) -> NSArray {
    guard let dict = report as? [String: Any], let items = dict["IOReportChannels"] as? NSArray else {
        fail("Missing IOReportChannels")
    }
    return items
}

struct Sample {
    let time: Double
    var labels = [String]()
    var energy = [Double]()

    func watts(since previous: Sample) -> [Double] {
        guard labels == previous.labels, time > previous.time else { fail("Channel or clock changed") }
        return energy.indices.map { i in
            let power = (energy[i] - previous.energy[i]) / (time - previous.time)
            guard power.isFinite, power >= 0 else { fail("Invalid power: \(labels[i]) \(power)") }
            return power
        }
    }
}

struct Energy {
    let config: CFMutableDictionary
    let subscription: IOReportSubscriptionRef
    let count: Int

    init(filtered: Bool) {
        guard let group = IOReportCopyChannelsInGroup("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue(),
              let copy = (group as NSDictionary).mutableCopy() as? NSMutableDictionary else {
            fail("Energy Model unavailable")
        }
        if filtered {
            let selection = NSMutableArray()
            for case let item as NSDictionary in channels(group) {
                guard let name = IOReportChannelGetChannelName(item as CFDictionary)?.takeUnretainedValue() as? String,
                      output(name) != nil else { continue }
                selection.add(item)
            }
            copy["IOReportChannels"] = selection
        }
        config = copy as CFMutableDictionary
        count = channels(config).count
        var subscribed: Unmanaged<CFMutableDictionary>?
        guard count > 0, let handle = IOReportCreateSubscription(nil, config, &subscribed, 0, nil) else {
            fail("Cannot subscribe to \(count) channels")
        }
        subscribed?.release()
        subscription = handle
    }

    func sample() -> Sample {
        guard let report = IOReportCreateSamples(subscription, config, nil)?.takeRetainedValue() else {
            fail("Cannot sample Energy Model")
        }
        let items = channels(report) as CFArray
        var sample = Sample(time: Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9)
        guard CFArrayGetCount(items) == count else { fail("Unexpected sample size") }
        for i in 0..<count {
            let item = unsafeBitCast(CFArrayGetValueAtIndex(items, i), to: CFDictionary.self)
            guard let group = IOReportChannelGetGroup(item)?.takeUnretainedValue() as? String, group == "Energy Model",
                  let name = IOReportChannelGetChannelName(item)?.takeUnretainedValue() as? String,
                  let unit = IOReportChannelGetUnitLabel(item)?.takeUnretainedValue() as? String else { continue }
            let raw = IOReportSimpleGetIntegerValue(item, 0)
            guard let metric = output(name) else { continue }
            let scale: Double
            switch unit {
            case "mJ": scale = 1e3
            case "uJ": scale = 1e6
            case "nJ": scale = 1e9
            default: fail("Unknown unit: \(name) \(unit)")
            }
            guard raw >= 0 else { fail("Invalid counter: \(name) \(raw)") }
            sample.labels.append("\(metric) \(name) [\(unit)]")
            sample.energy.append(Double(raw) / scale)
        }
        return sample
    }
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
