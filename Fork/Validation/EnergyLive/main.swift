import Foundation

func check(_ condition: Bool, _ description: String) {
    if !condition {
        fputs("FAIL \(description)\n", stderr)
        exit(1)
    }
}

func replay() {
    func sample(_ time: Double, _ n: Int64) -> EnergySample {
        EnergySample(time: time, counters: [
            .init(name: "CPU Energy", unit: "mJ", raw: 1000 * n),
            .init(name: "GPU Energy", unit: "nJ", raw: 2_000_000_000 * n),
            .init(name: "ANE0", unit: " µJ ", raw: 1_000_000 * n),
            .init(name: "ANE1", unit: "pJ", raw: 1_000_000_000_000 * n),
            .init(name: "ANE2", unit: nil, raw: 1_000_000_000 * n),
            .init(name: "ANE3", unit: "unknown", raw: 1_000_000_000 * n),
            .init(name: "ANE4", unit: " MJ ", raw: 1000 * n),
            .init(name: "ANE5", unit: "uJ", raw: 3_000_000 * n),
            .init(name: "DRAM0", unit: "mJ", raw: 4000 * n),
            .init(name: "PCI0 Energy", unit: "uJ", raw: 1_000_000 * n),
            .init(name: "PCI1 Energy", unit: "uJ", raw: 5_000_000 * n)
        ])
    }
    for (s, g) in [(1, 1), (1, 3), (3, 1)] {
        let sensors = SensorPowerReader(), gpu = ANEPowerReader()
        var sensorIndex = 0, gpuIndex = 0
        for i in 0...120 {
            let input = sample(Double(i) / 2, Int64(i * i))
            if i % s == 0 && !(s == 3 && (48..<60).contains(i)) {
                let watts = Double((i + sensorIndex) * 2)
                check(sensors.update(input) == (watts, 2*watts, 3*watts, 4*watts, 5*watts), "Sensors \(i)")
                sensorIndex = i
            }
            if i % g == 0 && !(g == 3 && (48..<60).contains(i)) {
                check(gpu.update(input) == Double((i + gpuIndex) * 16), "GPU \(i)")
                gpuIndex = i
            }
        }
        check(gpu.update(.init(time: 61, counters: [])) == nil, "missing ANE")
        check(gpu.update(sample(62, 14402)) == 8, "missing ANE advanced baseline")
        check(sensors.update(sample(62, 14400)) == (0, 0, 0, 0, 0), "unchanged")
        check(sensors.update(sample(63, 1)).cpu == -14399, "signed upstream delta")
        check(gpu.update(sample(63, 1)) == -14401 * 8, "GPU before utilization clamp")
        check(sensors.update(sample(64, 3)).cpu == 2 && gpu.update(sample(64, 3)) == 16, "recovery")
        check(sensors.update(sample(64, 4)).cpu == 0 && gpu.update(sample(64, 4)) == 0, "zero elapsed")
    }
    print("Passed independent power histories, pause, units, missing and reset counters")
}

func charts() {
    let a = OriginalChart(capacity: 120), b = LineChartData(capacity: 120)
    var date = Date(timeIntervalSince1970: 0)
    let steps = [1.0, 1.0, 1.0, 1.99, 2.0, 3.1, 1.0, -1.0, 0.0, 1.2, 1.0, 8.0]
    for i in 0..<1200 {
        if i == 320 || i == 600 {
            a.resize(i == 320 ? 16 : 120)
            b.resize(i == 320 ? 16 : 120)
        }
        date.addTimeInterval(i == 990 ? 1200 : steps[i % steps.count])
        let point = DoubleValue(i == 87 ? .infinity : Double(i), at: date)
        a.append(point)
        b.append(point)
        let same = a.snapshot().elementsEqual(b.snapshot()) { $0?.ts == $1?.ts && $0?.value == $1?.value }
        check(same, "chart mismatch at \(i)")
    }
    let series = (0..<30000).map { DoubleValue(Double($0), at: Date(timeIntervalSince1970: Double($0))) }
    func cpu(_ append: (DoubleValue) -> Void) -> Double {
        let start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
        series.forEach(append)
        return Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - start) / 1e6
    }
    var old = [Double](), new = [Double]()
    for i in 0..<7 {
        if i.isMultiple(of: 2) { old.append(cpu(a.append)) }
        new.append(cpu(b.append))
        if !i.isMultiple(of: 2) { old.append(cpu(a.append)) }
    }
    print("Passed 1200 chart snapshots, 30k 1s appends median CPU ms old=\(old.sorted()[3]) new=\(new.sorted()[3])")
}

final class Events {
    private let lock = NSLock()
    private var points = [Double]()
    func record(_ time: Double) {
        lock.lock()
        points.append(time)
        lock.unlock()
    }
    var times: [Double] {
        lock.lock()
        defer { lock.unlock() }
        return points
    }
}

func uptime() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
func wait(until time: Double) { Thread.sleep(forTimeInterval: max(time - uptime(), 0)) }

func timers() {
    let a = Events(), b = Events()
    let base = ceil(uptime() / 2) * 2
    wait(until: base + 0.15)
    let fast = Repeater(seconds: 1, alignPeriod: true) { a.record(uptime()) }
    fast.start(immediate: true)
    wait(until: base + 0.5)
    let slow = Repeater(seconds: 2, alignPeriod: true) { b.record(uptime()) }
    slow.start(immediate: true)
    wait(until: base + 2.4)
    fast.pause()
    slow.reset(seconds: 1, restart: true)
    wait(until: base + 3.4)
    check(a.times.count == 3 && b.times.count == 4, "start, pause or reset count \(a.times) \(b.times)")
    for (event, expected) in zip(a.times + b.times, [0.15, 1, 2, 0.5, 2, 2.4, 3]) {
        check(abs(event - base - expected) < 0.35, "boundary \(event - base) expected \(expected)")
    }
    fast.reset(seconds: 1)
    slow.pause()
    wait(until: base + 4.4)
    check(a.times.count == 3 && b.times.count == 4, "paused reset fired")
    fast.start()
    wait(until: base + 5.4)
    fast.pause()
    check(a.times.contains { abs($0 - base - 5) < 0.35 }, "resume lost aligned phase")
    print("Passed staggered immediate starts, aligned 1/2 s, pause, active/paused reset and resume")
}

func live() {
    guard let model = EnergyModel.shared else {
        fputs("IOReport Energy Model subscription unavailable\n", stderr)
        exit(1)
    }
    let a = Events(), b = Events()
    func reader(_ events: Events) -> Repeater {
        Repeater(seconds: 1, alignPeriod: true) {
            if let sample = model.sample(), sample.counters.contains(where: { $0.name.hasPrefix("ANE") }) {
                events.record(sample.time)
            }
        }
    }
    let base = ceil(uptime())
    wait(until: base + 0.1)
    let first = reader(a)
    first.start(immediate: true)
    wait(until: base + 0.45)
    let second = reader(b)
    second.start(immediate: true)
    wait(until: base + 12.6)
    [first, second].forEach { $0.pause() }
    let x = a.times, y = b.times
    check(x.count == 13 && y.count == 13, "live counts \(x.count), \(y.count)")
    check(x[0] != y[0] && Set(x).count == 13 && Set(y).count == 13, "cross-tick reuse")
    let shared = Set(x).intersection(y).count
    print("Energy Model concurrent timer samples shared=\(shared)/12")
    check(shared > 0, "no overlapping timer samples")
}

replay()
charts()
timers()
fflush(stdout)
live()
