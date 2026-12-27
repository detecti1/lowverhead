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

struct Counter {
    let name: String
    let unit: String
    let raw: Int64
}

struct Sample {
    let time: Double
    var counters = [Counter]()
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

    func sample(aneOnly: Bool = false) -> Sample {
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
                  !aneOnly || name.hasPrefix("ANE"),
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
            sample.counters.append(Counter(name: name, unit: unit, raw: raw))
            sample.labels.append("\(metric) \(name) [\(unit)]")
            sample.energy.append(Double(raw) / scale)
        }
        return sample
    }
}
