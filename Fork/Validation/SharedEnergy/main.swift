import Foundation

// A consumer only advances its own baseline on a requested sample.
struct Consumer {
    let gpu: Bool
    var previous: (time: Double, joules: [String: Double])?

    mutating func read(_ sample: Sample) -> (elapsed: Double, watts: [String: Double]) {
        var joules = [String: Double]()
        for counter in sample.counters {
            let raw = Double(counter.raw)
            if gpu {
                guard counter.name.hasPrefix("ANE") else { continue }
                // GPU.readANEPower adds all ANE channels, unlike Sensors.
                let unit = counter.unit.trimmingCharacters(in: .whitespaces).lowercased()
                let scales = ["mj": 1e3, "uj": 1e6, "µj": 1e6, "nj": 1e9, "pj": 1e12]
                guard let scale = scales[unit] else { fail("Unknown ANE unit: \(unit)") }
                joules["ANE", default: 0] += raw / scale
            } else {
                let scales = ["mJ": 1e3, "uJ": 1e6, "nJ": 1e9]
                guard let key = output(counter.name), let scale = scales[counter.unit] else {
                    fail("Invalid sensor: \(counter)")
                }
                joules[key] = raw / scale
            }
        }
        defer { previous = (sample.time, joules) }
        guard let previous else { return (0, joules.mapValues { _ in 0 }) }
        let elapsed = sample.time - previous.time
        var watts = [String: Double]()
        for (key, value) in joules {
            guard let old = previous.joules[key], elapsed > 0 else { fail("Missing baseline") }
            watts[key] = (value - old) / elapsed
        }
        return (elapsed, watts)
    }
}

func aneIndices(_ sample: Sample) -> [Int] {
    sample.counters.indices.filter { sample.counters[$0].name.hasPrefix("ANE") }
}

// Compute the reference offline from the requested pairs, independently of Consumer state.
func replay(_ samples: [Sample], sensors: [Int], gpu: [Int]) {
    let ane = aneIndices(samples[0])
    func aneEnergy(_ sample: Sample) -> Double { ane.reduce(0) { $0 + sample.energy[$1] } }
    var sensorsReader = Consumer(gpu: false), gpuReader = Consumer(gpu: true)
    for i in samples.indices {
        let sample = samples[i]
        if let index = sensors.firstIndex(of: i) {
            let previous = samples[sensors[max(index - 1, 0)]]
            let powers = index > 0 ? sample.watts(since: previous) : sample.energy.map { _ in 0.0 }
            var expected = [String: Double]()
            for (counter, power) in zip(sample.counters, powers) {
                expected[output(counter.name)!] = power
            }
            let actual = sensorsReader.read(sample)
            guard actual.elapsed == sample.time - previous.time, actual.watts == expected else {
                fail("Sensors history mismatch at \(i)")
            }
        }
        if let index = gpu.firstIndex(of: i) {
            let previous = samples[gpu[max(index - 1, 0)]]
            let elapsed = sample.time - previous.time
            let expected = index > 0 ? (aneEnergy(sample) - aneEnergy(previous)) / elapsed : 0
            let actual = gpuReader.read(sample)
            guard actual.elapsed == elapsed, actual.watts == ["ANE": expected] else {
                fail("GPU history mismatch at \(i)")
            }
        }
    }
    print("Exact replay Sensors=\(sensors.count) GPU=\(gpu.count) incl. first zeros")
}

func compare(_ separate: [Sample], _ shared: [Sample], indices: [Int], label: String) {
    let labels = indices.map { shared[0].labels[$0] }
    guard !labels.isEmpty, separate.allSatisfy({ $0.labels == labels }) else { fail("Channel mismatch: \(label)") }
    var errors = labels.map { _ in [Double]() }
    let offsets = zip(separate, shared).map { abs($0.time - $1.time) * 1e3 }
    print("\(label) sampling skew ms p50/p90=\(percentiles(offsets))")
    for i in 1..<separate.count {
        let a = separate[i].watts(since: separate[i-1])
        let b = shared[i].watts(since: shared[i-1])
        for j in errors.indices { errors[j].append(abs(a[j] - b[indices[j]])) }
    }
    let a = separate.last!.watts(since: separate[0])
    let b = shared.last!.watts(since: shared[0])
    for j in errors.indices {
        print(labels[j], String(format: "mean W separate/shared=%.6f/%.6f", a[j], b[indices[j]]),
              "abs delta W p50/p90=\(percentiles(errors[j]))",
              a[j] == 0 || b[indices[j]] == 0 ? "UNCHANGED COUNTER" : "")
    }
}

let sensors = Energy(filtered: false), gpu = Energy(filtered: false), common = Energy(filtered: false)
guard sensors.count == gpu.count, sensors.count == common.count else { fail("Subscription size mismatch") }
print("Energy Model channels=\(common.count)")
var a = [sensors.sample()], b = [gpu.sample(aneOnly: true)], shared = [common.sample()]
var separateTime = Timing(), sharedTime = Timing()
func separateRead() {
    let pair = separateTime.measure { (sensors.sample(), gpu.sample(aneOnly: true)) }
    a.append(pair.0)
    b.append(pair.1)
}
func commonRead() {
    shared.append(sharedTime.measure { common.sample() })
}

for round in 0..<120 {
    Thread.sleep(forTimeInterval: 0.2)
    autoreleasepool {
        if round.isMultiple(of: 2) {
            separateRead()
            commonRead()
        } else {
            commonRead()
            separateRead()
        }
    }
}
separateTime.printSummary("separate")
sharedTime.printSummary("shared")
let all = Array(shared.indices)
compare(a, shared, indices: Array(shared[0].counters.indices), label: "Sensors")
compare(b, shared, indices: aneIndices(shared[0]), label: "GPU")
let delayed = all.filter { $0 > 0 && $0.isMultiple(of: 3) && !(48..<60).contains($0) }
replay(shared, sensors: all, gpu: all)
replay(shared, sensors: all, gpu: delayed)
replay(shared, sensors: delayed, gpu: all)
guard shared.last!.energy != shared[0].energy, a.last!.energy != a[0].energy else {
    fail("No advancing energy counters")
}
