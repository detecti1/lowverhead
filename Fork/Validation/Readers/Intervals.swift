import AppKit
@testable import Kit
@testable import StatsCPU
@testable import StatsGPU
@testable import StatsRAM
@testable import StatsDisk
@testable import StatsNet
@testable import StatsBattery
@testable import StatsSensors
@testable import StatsClock

// Inspect the selected menu items without opening windows or starting any readers.
private func selections(_ view: NSView) -> [String] {
    if let menu = view as? NSPopUpButton,
       menu.itemArray.compactMap({ $0.representedObject as? String }) == ReaderUpdateIntervals.map({ $0.key }) {
        return [menu.selectedItem?.representedObject as? String ?? "missing"]
    }
    return view.subviews.flatMap(selections)
}

func checkIntervals() {
    _ = NSApplication.shared
    var errors = [String]()
    func check(_ label: String, _ actual: [String], _ expected: [Int]) {
        if actual != expected.map(String.init) {
            errors.append("\(label) selected \(actual), expected \(expected)")
        }
    }
    func panel(_ module: ModuleType, _ view: NSStackView & Settings_v, _ expected: [Int]) {
        view.load(widgets: [])
        check(module.stringValue + " settings", selections(view), expected)
    }
    func reader<T>(_ module: ModuleType, _ reader: Reader<T>, _ seconds: Int) {
        reader.initStoreValues(title: module.stringValue)
        if reader.interval != Double(seconds) {
            errors.append("\(module.stringValue).\(reader.name) interval \(reader.interval ?? -1), expected \(seconds)")
        }
        reader.terminate()
    }

    let load = StatsCPU.AverageLoadReader(.CPU)
    let before = Stamp()
    var reference = [Double](repeating: 0, count: 3)
    var sample: [Double] = []
    load.callbackHandler = { if let v = $0 { sample = [v.load1, v.load5, v.load15] } }
    for _ in 0..<3 {
        load.read()
        if getloadavg(&reference, 3) == 3 && sample == reference.map({ ($0 * 100).rounded(.toNearestOrEven) / 100 }) {
            break
        }
        sample = []
    }
    if sample.isEmpty || Stamp().children != before.children { errors.append("native load average") }
    load.terminate()

    var sensor = StatsSensors.Sensor(key: "history", name: "History", group: .CPU, type: .temperature, platforms: [])
    for unit in ["celsius", "fahrenheit"] {
        Store.shared.set(key: "temperature_units", value: unit)
        for i in -1000...12000 {
            sensor.value = Double(i) / 100
            if sensor.localValue != Double(sensor.formattedMiniValue.digits) {
                errors.append("temperature history at \(sensor.value) \(unit)")
                break
            }
        }
    }
    Store.shared.set(key: "temperature_units", value: "system")

    let stack = StackWidget(title: "Sensors", config: nil)
    func stackChange(_ values: [Stack_t], _ expected: Bool) {
        if stack.applyValues(values) != expected { errors.append("stack redraw expected \(expected)") }
    }
    let rows = [Stack_t(key: "A", value: "1"), Stack_t(key: "B", value: "2")]
    stackChange(rows, true)
    stackChange(rows.reversed(), false)
    stackChange([rows[0], Stack_t(key: "B", value: "3")], true)
    stackChange([rows[0]], true)
    stackChange([], true)
    stackChange([], false)

    let popup = StatsSensors.Popup()
    var power = StatsSensors.Sensor(key: "CPU Power", name: "CPU Power", group: .CPU, type: .power,
                                    platforms: [], isComputed: true, powerUnavailable: true)
    if [power.formattedMiniValue, power.formattedValue, power.formattedPopupValue].contains(where: { $0 != "—" }) {
        errors.append("missing power formatted as a number")
    }
    popup.usageCallback([power])
    power.value = 2.5
    power.powerUnavailable = false
    popup.usageCallback([power])
    power.powerUnavailable = true
    popup.usageCallback([power])
    Store.shared.set(key: "temperature_units", value: "fahrenheit")
    for i in 1...125 {
        sensor.value = Double(i) + 0.25
        popup.usageCallback([sensor])
    }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
    let histories = Mirror(reflecting: popup).descendant("chartHistory") as? [String: LineChartData]
    if histories?[power.key]?.snapshot().compactMap({ $0?.value }) != [0.025] {
        errors.append("missing power recorded as zero or stale value")
    }
    let points = histories?[sensor.key]?.snapshot().compactMap { $0?.value }
    if points?.count != 120 || points?.last != sensor.value/100 {
        errors.append("closed popup stopped recording history")
    }
    Store.shared.set(key: "temperature_units", value: "system")
    for imported in [false, true] {
        if imported {
            Store.shared.copyStatsPreferences([
                "CPU_updateInterval": 3, "CPU_updateTopInterval": 5,
                "RAM_updateInterval": 2, "RAM_updateTopInterval": 3,
                "GPU_updateInterval": 5, "GPU_updateTopInterval": 2,
                "Battery_updateInterval": 2, "Sensors_updateInterval": 3, "Disk_updateInterval": 15,
                "Disk_updateSMARTInterval": 60, "Network_updateICMPInterval": 30
            ])
        }
        panel(.CPU, StatsCPU.Settings(.CPU), imported ? [3, 5] : [1, 1])
        panel(.RAM, StatsRAM.Settings(.RAM), imported ? [2, 3] : [1, 1])
        panel(.GPU, StatsGPU.Settings(.GPU), imported ? [5, 2] : [1, 1])
        panel(.sensors, StatsSensors.Settings(.sensors), [imported ? 3 : 1])
        panel(.disk, StatsDisk.Settings(.disk), imported ? [15, 60] : [10, 30])
        panel(.network, StatsNet.Settings(.network), [imported ? 30 : 1])

        reader(.CPU, StatsCPU.LoadReader(.CPU), imported ? 3 : 1)
        reader(.CPU, StatsCPU.ProcessReader(.CPU), imported ? 5 : 1)
        reader(.CPU, StatsCPU.AverageLoadReader(.CPU), 15)
        reader(.RAM, StatsRAM.UsageReader(.RAM), imported ? 2 : 1)
        reader(.RAM, StatsRAM.ProcessReader(.RAM), imported ? 3 : 1)
        reader(.GPU, StatsGPU.InfoReader(.GPU), imported ? 5 : 1)
        reader(.GPU, StatsGPU.ProcessReader(.GPU), imported ? 2 : 1)
        reader(.sensors, StatsSensors.SensorsReader(.sensors), imported ? 3 : 1)
        reader(.disk, StatsDisk.CapacityReader(.disk), imported ? 15 : 10)
        reader(.disk, StatsDisk.ActivityReader(.disk), 1)
        reader(.disk, StatsDisk.ProcessReader(.disk), 1)
        reader(.disk, StatsDisk.SMARTReader(.disk), imported ? 60 : 30)
        reader(.network, StatsNet.UsageReader(.network), 1)
        reader(.network, StatsNet.ProcessReader(.network), 1)
        reader(.network, StatsNet.ConnectivityReader(.network), imported ? 30 : 1)
        reader(.clock, StatsClock.ClockReader(.clock), 1)
        reader(.battery, StatsBattery.UsageReader(.battery), imported ? 2 : 5)
        reader(.battery, StatsBattery.ProcessReader(.battery), imported ? 2 : 1)
    }
    if !errors.isEmpty {
        fputs(errors.joined(separator: "\n") + "\n", stderr)
        exit(1)
    }
    print("Passed fresh and imported intervals for 6 settings panels and 18 readers")
}
