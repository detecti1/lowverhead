// Energy Model sampling and consumer rules adapted from Stats Sensors and GPU.
// Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.

import Foundation
import IOKit
@_implementationOnly import LowverheadIOReport

struct EnergySample {
    struct Counter {
        let name: String
        let unit: String?
        let raw: Int64
    }

    static func metric(_ name: String) -> String? {
        if name.hasSuffix("CPU Energy") { return "CPU Power" }
        if name.hasSuffix("GPU Energy") { return "GPU Power" }
        if name.hasPrefix("ANE") { return "ANE Power" }
        if name.hasPrefix("DRAM") { return "RAM Power" }
        return nil
    }

    let time: TimeInterval
    let counters: [Counter]
    var uptime: TimeInterval?
}

// One full subscription, sampled on demand. Only a request that arrived while
// another read was in progress may use its result. No cache across timer ticks.
final class EnergyModel {
    static let shared = EnergyModel()
    private let channels: CFMutableDictionary
    private let subscription: IOReportSubscriptionRef
    private let lock = NSLock()
    private var completed: (end: DispatchTime, sample: EnergySample)?

    private let clpc: Bool

    private init?() {
        let system = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        if system == 27, let channels = Self.clpcChannels(),
           let handle = Self.subscribe(channels) {
            self.channels = channels
            self.subscription = handle
            self.clpc = true
            return
        }
        // On newer systems only GPU Energy has been verified in the legacy group.
        guard let group = IOReportCopyChannelsInGroup("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue(),
              let channels = (group as NSDictionary).mutableCopy() as? NSMutableDictionary,
              let all = channels["IOReportChannels"] as? [NSDictionary] else { return nil }
        let selection = all.filter { item in
            guard let name = IOReportChannelGetChannelName(item as CFDictionary)?.takeUnretainedValue() as? String else { return false }
            return name.hasSuffix("GPU Energy") || (system < 27 && EnergySample.metric(name) != nil)
        }
        guard !selection.isEmpty else { return nil }
        channels["IOReportChannels"] = selection
        self.channels = channels as CFMutableDictionary
        guard let handle = Self.subscribe(channels as CFMutableDictionary) else { return nil }
        self.subscription = handle
        self.clpc = false
    }

    private static func subscribe(_ channels: CFMutableDictionary) -> IOReportSubscriptionRef? {
        var subscribed: Unmanaged<CFMutableDictionary>?
        defer { subscribed?.release() }
        return IOReportCreateSubscription(nil, channels, &subscribed, 0, nil)
    }

    // macmon v0.13.0 (73d58f5), src/clpc.rs and src/sources.rs. MIT, © 2024 vladkens.
    // IDs are specific to macOS 27 and the driver's bundle ID, not marketing names.
    // Order: aggregate CPU, GPU, ANE and DRAM. See macmon-LICENSE.txt.
    private static let keys: [String: [UInt32]] = [
        "com.apple.driver.AppleT6000CLPCv3": [0x4747_9059, 0x4519_bf1e, 0x9aaa_17f8, 0xd6ca_0cfb],
        "com.apple.driver.AppleT6002CLPC": [0xb501_816b, 0x9e2c_3e8b, 0x14d5_a574, 0x7670_4b08],
        "com.apple.driver.AppleT6020CLPC": [0xe301_cd75, 0x8f34_cc7a, 0x7415_fb0f, 0x2624_4bb6],
        "com.apple.driver.AppleT6022CLPC": [0x76f5_fd21, 0x9062_4499, 0x3c09_7307, 0xe8f2_ddf9],
        "com.apple.driver.AppleT6030CLPC": [0xbe03_a01a, 0x472d_6c9c, 0xb899_0c38, 0x2380_9c0f],
        "com.apple.driver.AppleT6031CLPC": [0xd81e_0084, 0x1085_f98b, 0x313a_3be1, 0x65ff_699d],
        "com.apple.driver.AppleT6032CLPC": [0xf4a2_1308, 0x85e8_0513, 0x63dc_8e25, 0x63dc_aae5],
        "com.apple.driver.AppleT6041CLPC": [0x263c_f1f0, 0x22e4_cf59, 0x7849_fb5c, 0xfe93_2624],
        "com.apple.driver.AppleT6050CLPC": [0xd3ab_60bb, 0x27cd_4ce5, 0x8c0f_1c59, 0xf3c8_1737],
        "com.apple.driver.AppleT6050dCLPC": [0x18b3_010e, 0xedec_a11a, 0x188b_d883, 0xa331_96f9],
        "com.apple.driver.AppleT8103CLPCv3": [0x2cdd_31f2, 0x21be_cf42, 0x0667_fb81, 0xc0c2_0839],
        "com.apple.driver.AppleT8112CLPC": [0xb543_5137, 0x638d_9d52, 0xea08_9c36, 0x8b6e_0faa],
        "com.apple.driver.AppleT8122CLPC": [0x54b5_1c99, 0xce2d_d9dc, 0x960a_fe2f, 0x0b96_41d3],
        "com.apple.driver.AppleT8132CLPC": [0x4a85_4d94, 0x3b3e_3b79, 0x1ff4_a9ec, 0x9a44_d225],
        "com.apple.driver.AppleT8140CLPC": [0x9bf5_4436, 0xef70_589c, 0x569d_941b, 0x035f_5005],
        "com.apple.driver.AppleT8142CLPC": [0x4370_8744, 0x6a01_0933, 0xbc5e_fdf0, 0xe136_33aa],
        "com.apple.driver.AppleT8152CLPC": [0x485d_4bfc, 0x1178_4654, 0x9380_c6bb, 0xe17c_13bf],
    ]

    private static func clpcChannels() -> CFMutableDictionary? {
        let driver = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleCLPC"))
        guard driver != 0 else { return nil }
        defer { IOObjectRelease(driver) }
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(driver, &id) == KERN_SUCCESS,
              let bundle = IORegistryEntryCreateCFProperty(driver, "CFBundleIdentifier" as CFString, nil, 0)?.takeRetainedValue() as? String,
              let keys = keys[bundle] else { return nil }
        let reports: [(UInt64, String)] = [(16, "CPU Energy"), (25, "GPU Energy"), (24, "ANE"), (26, "DRAM")]
        let items = NSMutableArray()
        for ((index, name), key) in zip(reports, keys) {
            let channel = (index << 32) | UInt64(key)
            let type: UInt64 = (1 << 32) | (2 << 16) | 1 // one simple integer, power category
            let unit: UInt64 = (3 << 56) | (118 << 32) // nJ
            items.add(NSMutableDictionary(dictionary: [
                "DriverID": id, "DriverName": "AppleCLPC",
                "IOReportGroupName": "CLPC", "IOReportSubGroupName": "Energy Counters",
                "IOReportChannelInfo": ["IOReportChannelUnit": unit],
                "LegendChannel": [channel, type, name] as [Any]
            ] as [String: Any]))
        }
        return NSMutableDictionary(dictionary: ["IOReportChannels": items]) as CFMutableDictionary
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
            guard let group = IOReportChannelGetGroup(item)?.takeUnretainedValue() as? String, group == (clpc ? "CLPC" : "Energy Model"),
                  let name = IOReportChannelGetChannelName(item)?.takeUnretainedValue() as? String,
                  EnergySample.metric(name) != nil else { continue }
            let unit = IOReportChannelGetUnitLabel(item)?.takeUnretainedValue() as? String
            counters.append(.init(name: name, unit: unit, raw: IOReportSimpleGetIntegerValue(item, 0)))
        }
        let sample = EnergySample(time: time, counters: counters, uptime: ProcessInfo.processInfo.systemUptime)
        completed = (.now(), sample)
        return sample
    }
}

// Consumers keep independent baselines. Divide the integer delta, never large absolute totals.
public final class SensorPowerReader {
    private let lock = NSLock()
    private var previous: EnergySample?
    private var stalled = Set<String>()
    private var lastSystemSample: TimeInterval?
    private var joules: Double = 0
    private var measuredSeconds: TimeInterval = 0

    public init() {}

    // A missing SMC reading breaks the interval but preserves previously measured energy.
    public func systemEnergy(watts: Double?, at time: TimeInterval) -> (wattHours: Double, averageWatts: Double)? {
        lock.lock()
        defer { lock.unlock() }
        guard let watts, watts.isFinite, watts >= 0 else {
            lastSystemSample = nil
            return nil
        }
        defer { lastSystemSample = time }
        guard let previous = lastSystemSample, time > previous else { return nil }
        let elapsed = time - previous
        joules += watts * elapsed
        measuredSeconds += elapsed
        return (joules / 3600, joules / measuredSeconds)
    }

    public func prime() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        previous = EnergyModel.shared?.sample()
        stalled.removeAll()
        return Set(previous?.counters.compactMap { EnergySample.metric($0.name) } ?? [])
    }

    public func read() -> [String: Double] {
        lock.lock()
        defer { lock.unlock() }
        guard let sample = EnergyModel.shared?.sample() else {
            previous = nil
            return [:]
        }
        return update(sample)
    }

    func update(_ sample: EnergySample) -> [String: Double] {
        defer { previous = sample }
        guard let last = previous, sample.time > last.time,
              sample.counters.count == last.counters.count else { return [:] }
        let elapsed = sample.time - last.time
        if let now = sample.uptime, let before = last.uptime, abs(now - before - elapsed) > 0.5 {
            stalled.removeAll()
            return [:] // sleep interval
        }
        var watts = [String: Double]()
        var invalid = Set<String>()
        for (old, new) in zip(last.counters, sample.counters) {
            guard old.name == new.name, old.unit == new.unit else { return [:] }
            guard let key = EnergySample.metric(new.name) else { continue }
            guard let unit = new.unit, old.raw >= 0, new.raw >= old.raw else {
                invalid.insert(key)
                continue
            }
            let scale: Double
            switch unit.trimmingCharacters(in: .whitespaces).lowercased() {
            case "mj": scale = 1e3
            case "uj", "µj": scale = 1e6
            case "nj": scale = 1e9
            case "pj": scale = 1e12
            default: invalid.insert(key); continue
            }
            watts[key, default: 0] += Double(new.raw - old.raw) / scale / elapsed
        }
        for key in invalid { watts[key] = nil }
        // A running machine consumes CPU and DRAM energy. Ignore a frozen reading
        // and its first catch-up delta. An idle GPU or ANE can legitimately read zero.
        for key in ["CPU Power", "RAM Power"] {
            if watts[key] == 0 {
                stalled.insert(key)
                watts[key] = nil
            } else if stalled.remove(key) != nil {
                watts[key] = nil
            }
        }
        return watts
    }
}
