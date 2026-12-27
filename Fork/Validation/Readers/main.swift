import Foundation
import Kit
@testable import StatsCPU
@testable import StatsGPU
@testable import StatsRAM
@testable import StatsDisk
@testable import StatsNet
@testable import StatsBattery
@testable import StatsSensors
@testable import StatsClock

// Protect the installed app's preferences, account and LevelDB.
guard getuid() != 0, Bundle.main.bundleIdentifier?.hasPrefix("local.lowverhead.reader.") == true,
      let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.resolvingSymlinksInPath().path ==
        URL(fileURLWithPath: home + "/Library/Application Support").resolvingSymlinksInPath().path else {
    fputs("Expected an isolated probe home\n", stderr)
    exit(1)
}
Store.shared.set(key: "Network_publicIP", value: false)
Store.shared.set(key: "Clock_ntpSync", value: false)

struct Stamp {
    let time = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
    let cpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
    let children: Double

    init() {
        var usage = rusage()
        precondition(getrusage(RUSAGE_CHILDREN, &usage) == 0)
        func ms(_ t: timeval) -> Double { Double(t.tv_sec) * 1000 + Double(t.tv_usec) / 1000 }
        children = ms(usage.ru_utime) + ms(usage.ru_stime)
    }
}

// Only synchronous readers. Skip setup, warm the cache, count missing callbacks.
func measure<T>(_ label: String, _ reader: Reader<T>) {
    var wall = [Double](), cpu = [Double](), child = [Double]()
    var count = 0
    reader.callbackHandler = { if $0 != nil { count += 1 } }
    reader.read()
    for _ in 0..<5 {
        Thread.sleep(forTimeInterval: 0.2)
        let begin = Stamp()
        autoreleasepool { reader.read() }
        let end = Stamp()
        wall.append(Double(end.time - begin.time) / 1e6)
        cpu.append(Double(end.cpu - begin.cpu) / 1e6)
        child.append(end.children - begin.children)
    }
    print(label, "callbacks=\(count)/6", String(format: "median_ms self=%.3f children=%.3f wall=%.3f",
          cpu.sorted()[2], child.sorted()[2], wall.sorted()[2]))
    reader.terminate()
    fflush(stdout)
}

#if LOWVERHEAD_HOTSPOTS
if CommandLine.arguments.dropFirst().first == "hotspots" {
    checkHotspots()
    exit(0)
}
#endif

#if LOWVERHEAD_RANKINGS
if CommandLine.arguments.dropFirst().first == "intervals" {
    checkIntervals()
    exit(0)
}
if CommandLine.arguments.dropFirst().first == "rankings" {
    checkRankings()
    exit(0)
}
#endif

if CommandLine.arguments.dropFirst().first == "resident" {
    alignment(staggered: true, resident: true)
    exit(0)
}

if let mode = CommandLine.arguments.dropFirst().first, ["alignment", "staggered"].contains(mode) {
    alignment(staggered: mode == "staggered")
    exit(0)
}

if CommandLine.arguments.dropFirst().first == "cycle" {
    cycle()
    exit(0)
}

measure("cpu.load", StatsCPU.LoadReader(.CPU))
measure("cpu.temp", StatsCPU.TemperatureReader(.CPU))
measure("cpu.loadavg", StatsCPU.AverageLoadReader(.CPU))
measure("ram.usage", StatsRAM.UsageReader(.RAM))
measure("disk.capacity", StatsDisk.CapacityReader(.disk))
measure("disk.activity", StatsDisk.ActivityReader(.disk))
measure("battery.usage", StatsBattery.UsageReader(.battery))
measure("clock.local", StatsClock.ClockReader(.clock))
measure("gpu.info", StatsGPU.InfoReader(.GPU))
measure("sensors", StatsSensors.SensorsReader(.sensors))
measure("net.interface", StatsNet.UsageReader(.network))
#if !LOWVERHEAD_RANKINGS
measure("battery.process", StatsBattery.ProcessReader(.battery))
measure("cpu.process", StatsCPU.ProcessReader(.CPU))
measure("disk.process", StatsDisk.ProcessReader(.disk))
measure("ram.process", StatsRAM.ProcessReader(.RAM))
Store.shared.set(key: "RAM_combinedProcesses", value: true)
measure("ram.combined", StatsRAM.ProcessReader(.RAM))
measure("net.process", StatsNet.ProcessReader(.network))
#else
print("Use rankings for the asynchronous process readers and --collector-verify for live data")
#endif
