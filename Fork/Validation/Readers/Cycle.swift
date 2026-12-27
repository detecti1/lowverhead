import Foundation
import Kit
@testable import StatsCPU
@testable import StatsRAM
@testable import StatsSensors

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
    let sensors = StatsSensors.SensorsReader()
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
