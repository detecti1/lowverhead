import AppKit
import CoreWLAN
import Kit
@testable import StatsNet
@testable import StatsSensors

// Run in ReaderProbe's isolated home. No addresses or process names are emitted.
func checkHotspots() {
    func require(_ ok: Bool, _ reason: String) {
        if !ok { fputs("Hotspot comparison failed: \(reason)\n", stderr); exit(1) }
    }
    var timings = [String: [Double]]()
    func measure(_ label: String, _ block: () -> Void) {
        let start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
        autoreleasepool(invoking: block)
        timings[label, default: []].append(Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - start) / 1e6)
    }

    let network = StatsNet.UsageReader(.network)
    network.getDetails()
    network.read()
    guard let id = network.usage.interface?.BSDName else {
        fputs("No active network interface\n", stderr)
        exit(1)
    }
    var head: UnsafeMutablePointer<ifaddrs>?
    require(getifaddrs(&head) == 0, "getifaddrs")
    var current = head
    var matches = 0
    while let p = current {
        if String(cString: p.pointee.ifa_name) == id { matches += 1 }
        current = p.pointee.ifa_next
    }
    freeifaddrs(head)
    require(matches > 0, "no interface rows")
    let wifi = CWWiFiClient.shared()
    let available = wifi.interface(withName: id) != nil
    func query(_ count: Int) {
        var rate: Double?
        for _ in 0..<count { rate = wifi.interface(withName: id)?.transmitRate() }
        require(available == (rate != nil), "link type changed")
    }
    let sensors = StatsSensors.SensorsReader(.sensors)
    let keys = sensors.list.sensors.filter { !$0.isComputed && $0.group != .unknown && $0.group != .hid }.map(\.key)
    require(!keys.isEmpty, "no sensor keys")
    let power = SensorPowerReader()
    let channels = power.prime()
    let catalog = sensors.list.sensors
    sensors.read()
    let firstSample = sensors.list.sensors
    print("INPUT matches=\(matches) wifi=\(available) keys=\(keys.count) power=\(channels.count)")
    for round in 0..<31 {
        Thread.sleep(forTimeInterval: 0.2)
        if round.isMultiple(of: 2) { measure("wifi-per-address") { query(matches) } }
        measure("wifi-once") { query(1) }
        if !round.isMultiple(of: 2) { measure("wifi-per-address") { query(matches) } }
        measure("network") { network.read() }
        require(network.usage.interface?.BSDName == id, "interface changed")
        if round.isMultiple(of: 2) { measure("sensors") { sensors.read() } }
        measure("smc") {
            var valid = 0
            for key in keys where StatsSensors.SMC.shared.getValue(key)?.isFinite == true { valid += 1 }
            require(valid > 0, "empty SMC round")
        }
        measure("power") { require(!power.read().isEmpty, "no power counters") }
        if !round.isMultiple(of: 2) { measure("sensors") { sensors.read() } }
    }
    Store.shared.set(key: "Sensors_hid", value: true)
    sensors.HIDCallback()
    let hid = sensors.list.sensors.filter { $0.group == .hid }.count
    print("INPUT hid=\(hid)")
    if hid > 0 {
        for _ in 0..<31 {
            Thread.sleep(forTimeInterval: 0.2)
            measure("sensors-hid") { sensors.read() }
        }
    }
    network.terminate()
    sensors.terminate()
    // Reuse the warm-up sample. Keep AppKit work outside all timing windows.
    _ = NSApplication.shared
    Store.shared.set(key: "Sensors_popup_power", value: true)
    Store.shared.set(key: "Sensors_popup_electrical", value: true)
    let popup = StatsSensors.Popup()
    popup.setup(catalog)
    popup.usageCallback(firstSample)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
    popup.prepareForDisplay()
    defer { popup.releaseContent() }
    let controls = popup.arrangedSubviews.first?.subviews.compactMap { $0 as? SensorButton } ?? []
    let channelsOnScreen = firstSample.filter {
        $0.type != .fan && $0.group != .unknown && !$0.isComputed && $0.popupState
    }
    require(channelsOnScreen.contains { ($0.panelValue ?? 0) > 0 }, "no active physical sensor readings")
    for sensor in channelsOnScreen {
        let control = controls.first { $0.identifier?.rawValue == sensor.key }
        let text = sensor.panelValue.map { SensorText.reading($0, sensor.type, unit: .current) } ?? "—"
        require(control?.accessibilityValue() as? String == text, "first sensor sample missing or stale")
    }
    print("Live sensor popup verified \(channelsOnScreen.count) physical channels")
    for label in timings.keys.sorted() {
        guard let values = timings[label]?.sorted() else { continue }
        print("CPU_MS", label, values.count, values[values.count / 2], values[values.count * 9 / 10])
    }
}
