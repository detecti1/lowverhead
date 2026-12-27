import Foundation
import Kit
@testable import StatsCPU
@testable import StatsRAM
@testable import StatsSensors
@testable import StatsGPU

private final class Count {
    private let lock = NSLock()
    private var count = 0

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    func take() -> Int {
        lock.lock()
        let result = count
        count = 0
        lock.unlock()
        return result
    }
}

// Mirror Module.startReaders and updateReaderVisibility without creating windows.
func cycle() {
    Store.shared.set(key: "RAM_combinedProcesses", value: true)
    let load = StatsCPU.LoadReader(.CPU, history: true)
    let memory = StatsRAM.UsageReader(.RAM, history: true)
    let sensors = StatsSensors.SensorsReader(.sensors)
    let processes = StatsRAM.ProcessReader(.RAM)
    let counts = (load: Count(), memory: Count(), sensors: Count(), processes: Count())
    load.callbackHandler = { _ in counts.load.increment() }
    memory.callbackHandler = { _ in counts.memory.increment() }
    sensors.callbackHandler = { _ in counts.sensors.increment() }
    processes.callbackHandler = { _ in counts.processes.increment() }
    let readers: [(Reader_p, Int)] = [(load, 3), (memory, 3), (sensors, 1), (processes, 3)]
    func window(_ name: String, _ seconds: Double, _ change: () -> Void) {
        let before = Counters()
        change()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
        let after = Counters()
        let samples = [counts.load.take(), counts.memory.take(), counts.sensors.take(), counts.processes.take()]
        after.report("\(name) samples(cpu,ram,sensors,top)=\(samples)", since: before)
    }
    window("startup", 3.5) {
        for (reader, interval) in readers {
            reader.setInterval(interval)
            reader.lock()
            reader.start()
        }
    }
    window("closed", 12) {}
    window("visible", 11.7) {
        processes.unlock()
        processes.start()
    }
    window("closed-again", 12) {
        processes.lock()
        processes.pause()
    }
    for (reader, _) in readers {
        reader.stop()
        reader.terminate()
    }
}

// Use the existing Clock alignment option. Deliberately stagger startup to
// measure the case where independent readers are initially out of phase.
func alignment(staggered: Bool, resident: Bool = false) {
    let load = StatsCPU.LoadReader(.CPU, history: true)
    let memory = StatsRAM.UsageReader(.RAM, history: true)
    let sensors = StatsSensors.SensorsReader(.sensors)
    let gpu = StatsGPU.InfoReader(.GPU, history: true)
    let counts = [Count(), Count(), Count(), Count()]
    load.callbackHandler = { _ in counts[0].increment() }
    memory.callbackHandler = { _ in counts[1].increment() }
    sensors.callbackHandler = { _ in counts[2].increment() }
    gpu.callbackHandler = { _ in counts[3].increment() }
    let readers: [Reader_p] = [load, memory, sensors, gpu]
    var valid = true
    let order = resident ? [false] : (staggered ? [false, true, true, false] : [true, false, false, true])
    for aligned in order {
        load.alignToSecondBoundary = aligned
        memory.alignToSecondBoundary = aligned
        sensors.alignToSecondBoundary = aligned
        gpu.alignToSecondBoundary = aligned
        let base = Date(timeIntervalSince1970: ceil(Date().timeIntervalSince1970))
        for (index, reader) in readers.enumerated() {
            reader.setInterval(1)
            RunLoop.main.run(until: base.addingTimeInterval(0.05 + (staggered ? Double(index) * 0.20 : 0)))
            reader.start()
        }
        RunLoop.main.run(until: base.addingTimeInterval(2.94))
        counts.forEach { _ = $0.take() }
        let before = Counters()
        RunLoop.main.run(until: base.addingTimeInterval(14.94))
        let after = Counters()
        let samples = counts.map { $0.take() }
        let mode = resident ? "resident" : "staggered=\(staggered) clockAlignment=\(aligned)"
        after.report("\(mode) samples=\(samples)", since: before)
        valid = valid && samples.allSatisfy { $0 == 12 }
        readers.forEach { $0.stop() }
    }
    readers.forEach { $0.terminate() }
    if !valid {
        fputs("Unequal sample counts. Discard this timing comparison.\n", stderr)
        exit(1)
    }
}
