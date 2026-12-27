import AppKit
@testable import Kit
@testable import StatsCPU
@testable import StatsRAM
@testable import StatsNet
@testable import StatsBattery
@testable import StatsSensors

func fail(_ reason: String) -> Never {
    fputs("Popup probe failed: \(reason)\n", stderr)
    exit(1)
}

guard getuid() != 0, CommandLine.arguments.count == 4,
      let start = Double(CommandLine.arguments[2]), let duration = Int(CommandLine.arguments[3]), duration >= 1,
      let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.resolvingSymlinksInPath().path ==
        URL(fileURLWithPath: home + "/Library/Application Support").resolvingSymlinksInPath().path else {
    fail("Expected isolated application support directory")
}
guard let id = Bundle.main.bundleIdentifier, id.hasPrefix("local.lowverhead.panels."),
      (UserDefaults.standard.persistentDomain(forName: id) ?? [:]).isEmpty else {
    fail("Expected a fresh preference domain")
}
let module = CommandLine.arguments[1]
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
#if LOWVERHEAD_RANKINGS
do {
    try RankingService.ping()
    if module == "single" { try singleClient(); exit(0) }
} catch { fail("Collector request failed: \(error)") }
#endif
if module == "check" { exit(0) }
Store.shared.set(key: "Network_publicIP", value: false)
Store.shared.set(key: "RAM_combinedProcesses", value: true)

final class Events {
    private let lock = NSLock()
    private var total = 0
    private var usable = 0
    func record(_ count: Int) {
        lock.lock()
        total += 1
        if count > 0 { usable += 1 }
        lock.unlock()
    }
    func take() -> (Int, Int) {
        lock.lock()
        defer { lock.unlock() }
        defer { total = 0; usable = 0 }
        return (total, usable)
    }
}
let events = Events()
func connect<Row>(_ reader: Reader<[Row]>, to callback: @escaping ([Row]) -> Void) {
    reader.callbackHandler = { rows in
        guard let rows else { return }
        events.record(rows.count)
        callback(rows)
    }
}

// Isolate ranking callbacks from the rest of each module. Sensors has a continuous
// stream instead of a ranking. Its history must keep advancing when content is released.
func makePair() -> (PopupWrapper, Reader_p) {
    switch module {
    case "CPU":
        let panel = StatsCPU.Popup(.CPU), reader = StatsCPU.ProcessReader(.CPU)
        connect(reader) { panel.processCallback($0) }
        return (panel, reader)
    case "RAM":
        let panel = StatsRAM.Popup(.RAM), reader = StatsRAM.ProcessReader(.RAM)
        connect(reader, to: panel.processCallback)
        return (panel, reader)
    case "Battery":
        let panel = StatsBattery.Popup(.battery), reader = StatsBattery.ProcessReader(.battery)
        connect(reader, to: panel.processCallback)
        return (panel, reader)
    case "Network":
        let panel = StatsNet.Popup(.network), reader = StatsNet.ProcessReader(.network)
        connect(reader, to: panel.processCallback)
        return (panel, reader)
    case "Sensors":
        let panel = StatsSensors.Popup(), reader = StatsSensors.SensorsReader(.sensors)
        panel.setup(reader.list.sensors)
        reader.callbackHandler = { value in
            guard let sensors = value?.sensors else { return }
            events.record(sensors.count)
            panel.usageCallback(sensors)
        }
        return (panel, reader)
    default: fail("Unknown module")
    }
}

let (panel, reader) = makePair()
let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: 600),
                     styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
window.ignoresMouseEvents = true
window.alphaValue = 0
window.hidesOnDeactivate = false
window.hasShadow = false
window.contentView = panel
reader.setInterval(1)
func wait(_ time: Double) {
    RunLoop.main.run(until: Date(timeIntervalSince1970: time))
}

func measure(_ name: String, at time: Double) {
    wait(time)
    guard abs(Date().timeIntervalSince1970 - time) < 0.4 else { fail("Missed start") }
    _ = events.take()
    let before = Counters()
    wait(time + Double(duration))
    let after = Counters()
    let (callbacks, usable) = events.take()
    let a = before.usage, b = after.usage
    let visible = name == "open"
    guard window.isVisible == visible, panel.contentLoaded == visible else { fail("Visibility changed") }
    guard (visible || module == "Sensors") ? usable > 0 : callbacks == 0 else { fail("Unexpected callbacks \(callbacks), usable \(usable)") }
    var scale = mach_timebase_info_data_t()
    mach_timebase_info(&scale)
    let ns = Double(scale.numer) / Double(scale.denom)
    let elapsed = Double(after.instant - before.instant) * ns / 1e9
    guard abs(elapsed - Double(duration)) < 0.4 else { fail("Sampling gap") }
    let cpu = b.ri_user_time - a.ri_user_time + (b.ri_system_time - a.ri_system_time)
    let child = b.ri_child_user_time - a.ri_child_user_time + (b.ri_child_system_time - a.ri_child_system_time)
    let irq = b.ri_interrupt_wkups - a.ri_interrupt_wkups + (b.ri_child_interrupt_wkups - a.ri_child_interrupt_wkups)
    let idle = b.ri_pkg_idle_wkups - a.ri_pkg_idle_wkups + (b.ri_child_pkg_idle_wkups - a.ri_child_pkg_idle_wkups)
    print("RESULT", module, name, elapsed, callbacks, usable, Double(cpu)*ns/1e9, Double(child)*ns/1e9,
          b.ri_instructions-a.ri_instructions, b.ri_cycles-a.ri_cycles, b.ri_energy_nj-a.ri_energy_nj, irq, idle,
          a.ri_phys_footprint, b.ri_phys_footprint, separator: ",")
    fflush(stdout)
}

panel.prepareForDisplay()
window.orderBack(nil)
reader.unlock()
reader.start()
measure("open", at: start)
if module != "Sensors" { reader.lock(); reader.pause() }
window.orderOut(nil)
panel.disappear()
panel.releaseContent()
// Drain a possible in-flight top invocation and the service reader's empty reset.
measure("closed", at: start + Double(duration) + 3)
reader.stop()
reader.terminate()
