import Foundation

func check(_ condition: Bool, _ description: String) {
    if !condition {
        fputs("FAIL \(description)\n", stderr)
        exit(1)
    }
}

func replay() {
    func sample(_ time: Double, _ n: Int64, unit: String? = "mJ") -> EnergySample {
        EnergySample(time: time, counters: [
            .init(name: "CPU Energy", unit: unit, raw: 1000 * n),
            .init(name: "GPU Energy", unit: "nJ", raw: 2_000_000_000 * n),
            .init(name: "ANE0", unit: " µJ ", raw: 1_000_000 * n),
            .init(name: "ANE1", unit: "pJ", raw: 2_000_000_000_000 * n),
            .init(name: "DRAM0", unit: "uJ", raw: 4_000_000 * n),
            .init(name: "PCI0 Energy", unit: "uJ", raw: 1_000_000 * n)
        ], uptime: time)
    }
    for (s, g) in [(1, 1), (1, 3), (3, 1)] {
        let sensors = SensorPowerReader(), gpu = SensorPowerReader()
        var sensorIndex = 0, gpuIndex = 0
        for i in 0...120 {
            let input = sample(Double(i) / 2, Int64(i * i))
            if i % s == 0 && !(s == 3 && (48..<60).contains(i)) {
                let w = Double((i + sensorIndex) * 2)
                let expected = ["CPU Power": w, "GPU Power": 2*w, "ANE Power": 3*w, "RAM Power": 4*w]
                check(sensors.update(input) == (i == 0 ? [:] : expected), "Sensors \(i)")
                sensorIndex = i
            }
            if i % g == 0 && !(g == 3 && (48..<60).contains(i)) {
                check(gpu.update(input)["ANE Power"] == (i == 0 ? nil : Double((i + gpuIndex) * 6)), "GPU \(i)")
                gpuIndex = i
            }
        }
        check(gpu.update(.init(time: 61, counters: [])).isEmpty, "missing ANE")
        check(gpu.update(sample(62, 14402)).isEmpty, "restore baseline")
        let idle = sensors.update(sample(61, 14400))
        check(idle == ["ANE Power": 0, "GPU Power": 0], "stalled CPU and RAM")
        check(sensors.update(sample(62, 14410))["CPU Power"] == nil, "catch up")
        check(sensors.update(sample(63, 1)).isEmpty, "reset")
        check(sensors.update(sample(64, 3))["CPU Power"] == 2, "recovery")
        check(sensors.update(sample(64, 4)).isEmpty, "zero elapsed")
        var slept = sample(90, 8)
        slept.uptime = 65
        check(sensors.update(slept).isEmpty, "sleep")
        for unit in [nil, "unsupported"] {
            _ = sensors.update(sample(91, 9, unit: unit))
            let invalid = sensors.update(sample(92, 10, unit: unit))
            check(invalid["CPU Power"] == nil && invalid["RAM Power"] == 4, "invalid unit")
        }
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
    // Keep the original upper median when only a prefix can trigger a gap.
    // Include even counts, exact thresholds and a change to a slower interval.
    for intervals in [[2.0, 2, 3, 3, 4], [2, 2, 2, 3, 3, 3.001], [3, 3, 3, 4.5, 5, 5, 10]] {
        let old = OriginalChart(capacity: 16), new = LineChartData(capacity: 16)
        var time = Date(timeIntervalSince1970: 0)
        for step in [0] + intervals {
            time.addTimeInterval(step)
            let point = DoubleValue(step, at: time)
            old.append(point)
            new.append(point)
            check(old.snapshot().elementsEqual(new.snapshot()) { $0?.ts == $1?.ts && $0?.value == $1?.value },
                  "slow chart mismatch at \(step)")
        }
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
            if let sample = model.sample(), !sample.counters.isEmpty {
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
    // A short subscription may finish before the second timer enters the reader.
    let sensor = SensorPowerReader()
    let available = sensor.prime()
    Thread.sleep(forTimeInterval: 1)
    let values = sensor.read()
    check(!values.isEmpty && values.values.allSatisfy { $0.isFinite && $0 >= 0 }, "live power")
    print("Available", available.sorted(), "Watts", values)
}

replay()
charts()
timers()
fflush(stdout)
live()
