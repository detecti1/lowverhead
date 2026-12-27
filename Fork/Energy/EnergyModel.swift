// Energy Model sampling and consumer rules adapted from Stats Sensors and GPU.
// Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.

import Foundation
@_implementationOnly import LowverheadIOReport

struct EnergySample {
    struct Counter {
        let name: String
        let unit: String?
        let raw: Int64
    }

    let time: TimeInterval
    let counters: [Counter]
}

// One full subscription, sampled on demand. Only a request that arrived while
// another read was in progress may use its result. No cache across timer ticks.
final class EnergyModel {
    static let shared = EnergyModel()
    private let channels: CFMutableDictionary
    private let subscription: IOReportSubscriptionRef
    private let lock = NSLock()
    private var completed: (end: DispatchTime, sample: EnergySample)?

    private init?() {
        guard let group = IOReportCopyChannelsInGroup("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue(),
              let channels = CFDictionaryCreateMutableCopy(nil, 0, group),
              (channels as NSDictionary)["IOReportChannels"] != nil else { return nil }
        var subscribed: Unmanaged<CFMutableDictionary>?
        defer { subscribed?.release() }
        guard let subscription = IOReportCreateSubscription(nil, channels, &subscribed, 0, nil) else { return nil }
        self.channels = channels
        self.subscription = subscription
    }

    func sample() -> EnergySample? {
        let request = DispatchTime.now()
        lock.lock()
        defer { lock.unlock() }
        if let completed, request < completed.end { return completed.sample }

        guard let report = IOReportCreateSamples(subscription, channels, nil)?.takeRetainedValue(),
              let list = (report as NSDictionary)["IOReportChannels"] as? NSArray else { return nil }
        let time = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
        let items = list as CFArray
        var counters = [EnergySample.Counter]()
        for i in 0..<CFArrayGetCount(items) {
            let item = unsafeBitCast(CFArrayGetValueAtIndex(items, i), to: CFDictionary.self)
            guard let group = IOReportChannelGetGroup(item)?.takeUnretainedValue() as? String, group == "Energy Model",
                  let name = IOReportChannelGetChannelName(item)?.takeUnretainedValue() as? String,
                  name.hasSuffix("CPU Energy") || name.hasSuffix("GPU Energy") ||
                  name.hasPrefix("ANE") || name.hasPrefix("DRAM") ||
                  (name.hasPrefix("PCI") && name.hasSuffix("Energy")) else { continue }
            let unit = IOReportChannelGetUnitLabel(item)?.takeUnretainedValue() as? String
            counters.append(.init(name: name, unit: unit, raw: IOReportSimpleGetIntegerValue(item, 0)))
        }
        let sample = EnergySample(time: time, counters: counters)
        completed = (.now(), sample)
        return sample
    }
}

public final class SensorPowerReader {
    public typealias Values = (cpu: Double, gpu: Double, ane: Double, ram: Double, pci: Double)
    private var joules: Values = (0, 0, 0, 0, 0)
    private var lastTime: TimeInterval?
    private let lock = NSLock()

    public init() {}

    public func read() -> Values? {
        lock.lock()
        defer { lock.unlock() }
        guard let sample = EnergyModel.shared?.sample() else { return nil }
        return update(sample)
    }

    func update(_ sample: EnergySample) -> Values {
        let previous = joules
        // Sensors uses the last matching channel and skips missing units.
        for counter in sample.counters {
            guard let unit = counter.unit else { continue }
            let value = Double(counter.raw).power(unit)
            let name = counter.name
            if name.hasSuffix("CPU Energy") { joules.cpu = value }
            else if name.hasSuffix("GPU Energy") { joules.gpu = value }
            else if name.hasPrefix("ANE") { joules.ane = value }
            else if name.hasPrefix("DRAM") { joules.ram = value }
            else if name.hasPrefix("PCI") && name.hasSuffix("Energy") { joules.pci = value }
        }
        defer { lastTime = sample.time }
        guard let lastTime, sample.time > lastTime else { return (0, 0, 0, 0, 0) }
        let elapsed = sample.time - lastTime
        return ((joules.cpu - previous.cpu) / elapsed, (joules.gpu - previous.gpu) / elapsed,
                (joules.ane - previous.ane) / elapsed, (joules.ram - previous.ram) / elapsed,
                (joules.pci - previous.pci) / elapsed)
    }
}

public final class ANEPowerReader {
    private var previous: (time: TimeInterval, joules: Double)?
    private let lock = NSLock()

    public init() {}

    public func read() -> Double? {
        lock.lock()
        defer { lock.unlock() }
        guard let sample = EnergyModel.shared?.sample() else { return nil }
        return update(sample)
    }

    func update(_ sample: EnergySample) -> Double? {
        // GPU sums all ANE channels before taking the delta.
        var joules = 0.0
        var found = false
        for counter in sample.counters where counter.name.hasPrefix("ANE") {
            let raw = Double(counter.raw)
            switch counter.unit?.trimmingCharacters(in: .whitespaces).lowercased() {
            case "mj":       joules += raw / 1e3
            case "uj", "µj": joules += raw / 1e6
            case "pj":       joules += raw / 1e12
            default:         joules += raw / 1e9
            }
            found = true
        }
        guard found else { return nil }
        defer { previous = (sample.time, joules) }
        guard let previous, sample.time > previous.time else { return 0 }
        return (joules - previous.joules) / (sample.time - previous.time)
    }
}
