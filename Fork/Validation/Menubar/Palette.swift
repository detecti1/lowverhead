import AppKit
import Kit
@testable import StatsCPU
@testable import StatsRAM
@testable import StatsNet
@testable import StatsSensors

func color(_ key: String, _ fallback: SColor) -> NSColor {
    SColor.fromString(Store.shared.string(key: key, defaultValue: fallback.key)).additional as! NSColor
}

func capturePanels(_ popups: [PopupWrapper], dark: Bool, name: String, swatches: [NSColor] = []) throws {
    let width = Constants.Popup.width
    let frame = NSRect(x: 0, y: 0, width: (width + 12) * CGFloat(popups.count), height: popups.count == 1 ? popups[0].frame.height + 6 : 423)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let view = window.contentView!
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor(white: dark ? 0.15 : 0.95, alpha: 1).cgColor
    for (i, popup) in popups.enumerated() {
        view.addSubview(popup)
        popup.prepareForDisplay()
        popup.resizeToFitContent()
        popup.setFrameOrigin(NSPoint(x: 6 + CGFloat(i) * (width + 12), y: frame.height - popup.frame.height - (popups.count == 1 ? 6 : 0)))
    }
    let bitmap = bitmap2x(frame.size)
    for _ in 0..<2 {
        flush()
        view.layoutSubtreeIfNeeded()
        view.cacheDisplay(in: frame, to: bitmap)
    }
    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: name + ".png"))
    if !swatches.isEmpty {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            var missing = Set(swatches.map { $0.hexString })
            for y in 0..<bitmap.pixelsHigh where !missing.isEmpty {
                for x in 0..<bitmap.pixelsWide {
                    if let pixel = bitmap.colorAt(x: x, y: y) { missing.remove(pixel.hexString) }
                }
            }
            if !missing.isEmpty { fail("\(name) missing colors: \(missing)") }
        }
    }
    for popup in popups { popup.removeFromSuperview() }
}

private func samplePressure(_ i: Int) -> Int {
    36 + Int(6 * sin(Double(i) / 9) + 3 * sin(Double(i) / 3)) + max(0, 40 - abs(i - 115) * 2)
}

private func panels() -> [PopupWrapper] {
    let cpu = StatsCPU.Popup(.CPU)
    let ram = StatsRAM.Popup(.RAM)
    let net = StatsNet.Popup(.network)
    let gb = 1_073_741_824.0
    cpuHistory(cpu)
    cpu.frequencyCallback(CPU_Frequency(value: 2453, eCore: 1200, pCore: 1375, sCore: 4608))
    for i in 0..<180 {
        let wave = sin(Double(i - 179) / 5)
        let total = 32 * gb
        ram.loadCallback(RAM_Usage(total: total, used: total * 0.59, free: total * 0.41,
            active: total * 0.35, inactive: gb, wired: total * 0.10, compressed: total * 0.13,
            app: total * 0.36, cache: gb, swap: Swap(total: 0, used: 0, free: 0),
            pressure: Pressure(level: 1, value: .normal, percentage: samplePressure(i)), swapins: 0, swapouts: 0), uptime: Double(i))
        net.usageCallback(Network_Usage(bandwidth: Bandwidth(upload: Int64(36_000 * (1 + wave * 0.5)), download: Int64(193_000 * (1 - wave * 0.2))),
                                      total: Bandwidth(upload: 30_000_000, download: 150_000_000),
                                      laddr: Network_addr(v4: "192.0.2.24"),
                                      interface: Network_interface(status: true, displayName: "Wi-Fi", BSDName: "en0"),
                                      connectionType: .wifi))
    }
    flush()
    return [cpu, ram, net]
}

func checkPalette() throws {
    for module in ["CPU", "RAM", "Network"] { Store.shared.set(key: module + "_processes", value: 0) }
    try checkCPULoadDefaults()
    Store.shared.set(key: "RAM_historyExpanded", value: true)
    try capturePanels(panels(), dark: true, name: "panels-dark")
    try capturePanels(panels(), dark: false, name: "panels-light")
    Store.shared.remove("RAM_historyExpanded")
    try checkClusters()
    try checkOverrides()
    checkProcessRows()
    try checkMemoryPopup()
    try checkNetworkPopup()
    try checkCPUPopup()
    try checkSensorPopup()
}

private func checkCPULoadDefaults() throws {
    let defaults = ["lowverhead.cpu.system", "lowverhead.cpu.user", "lightGray", "lowverhead.teal",
                    "lowverhead.pink", "lowverhead.blue", "system"]
    func selections() -> [String] {
        let popup = StatsCPU.Popup(.CPU)
        return pickers(popup.settings()!, allColors: true).compactMap { $0.selectedItem?.representedObject as? String }
    }
    precondition(selections() == defaults)
    let legacy = ["CPU_systemColor": "lowverhead.pink", "CPU_userColor": "lowverhead.blue",
                  "CPU_chartColor": "lowverhead.blue"]
    for (key, value) in legacy { Store.shared.set(key: key, value: value) }
    MetricPalette.retireCPULoadPresets()
    precondition(legacy.keys.allSatisfy { !Store.shared.exist(key: $0) })
    precondition(selections() == defaults)

    // Explicit choices can equal the original Stats defaults. Check the actual
    // swatches, then restore the popup defaults through the picker and reopen.
    let keys = ["CPU_systemColor", "CPU_userColor"]
    for (key, color) in zip(keys, [SColor.secondRed, .secondBlue]) {
        Store.shared.set(key: key, value: color.key)
    }
    let popup = StatsCPU.Popup(.CPU)
    cpuHistory(popup)
    flush()
    popup.prepareForDisplay()
    let settings = popup.settings()!
    let controls = pickers(settings, allColors: true)
    precondition(selections().prefix(2) == ["secondRed", "secondBlue"])
    try capturePanels([popup], dark: false, name: "cpu-explicit", swatches: [.systemRed, .systemBlue])
    for picker in controls.prefix(2) {
        picker.selectItem(at: 0)
        precondition(picker.sendAction(picker.action, to: picker.target))
    }
    precondition(keys.allSatisfy { !Store.shared.exist(key: $0) } && selections() == defaults)
    try capturePanels([popup], dark: false, name: "cpu-default",
                      swatches: [MetricPalette.cpuSystem, MetricPalette.cpuUser].map { $0.additional as! NSColor })
}

private func pickers(_ view: NSView, allColors: Bool = false) -> [NSPopUpButton] {
    if let picker = view as? NSPopUpButton, picker.itemArray.contains(where: {
        guard let key = $0.representedObject as? String else { return false }
        return allColors ? key == "secondRed" : key.hasPrefix("lowverhead.")
    }) { return [picker] }
    return view.subviews.flatMap { pickers($0, allColors: allColors) }
}

private func checkOverrides() throws {
    let cpuKey = "CPU_pCoresColor", ramKey = "RAM_wiredColor", netKey = "Network_uploadColor"
    let custom = SColor.custom(NSColor(deviceRed: 0.52, green: 0.88, blue: 0.32, alpha: 1))
    let overrides = ["CPU_systemColor": SColor.secondPurple, "CPU_userColor": SColor.custom(.cyan),
                     "CPU_chartColor": SColor.secondOrange, cpuKey: custom, ramKey: SColor.secondOrange, netKey: SColor.secondGreen,
                     "Network_speed_uploadColor": SColor.monochrome, "Network_network_chart_downloadColor": SColor.indigo]
    for (key, value) in overrides {
        precondition(!Store.shared.exist(key: key))
        Store.shared.set(key: key, value: value.key)
    }
    defer { for key in overrides.keys { Store.shared.remove(key) } }
    MetricPalette.retireCPULoadPresets()
    let popups = panels()
    let views = popups.map { $0.settings()! } + [SpeedWidget(title: "Network", config: nil).settings(),
                                              NetworkChart(title: "Network", config: nil).settings()]
    let cpuColors = pickers(views[0], allColors: true).compactMap { $0.selectedItem?.representedObject as? String }
    precondition(cpuColors == ["secondPurple", "custom", "lightGray", "lowverhead.teal", "custom", "lowverhead.blue", "secondOrange"])
    let expected = [
        ["secondPurple", "custom", "lowverhead.teal", "custom", "lowverhead.blue"],
        ["lowverhead.blue", "secondOrange", "lowverhead.yellow", "lowverhead.blue"],
        ["lowverhead.blue", "secondGreen"],
        ["lowverhead.blue", "monochrome"],
        ["indigo", "lowverhead.pink"]
    ]
    for (view, keys) in zip(views, expected) {
        precondition(pickers(view).compactMap { $0.selectedItem?.representedObject as? String } == keys)
    }
    precondition(pickers(SpeedWidget(title: "Disk", config: nil).settings()).isEmpty)
    try capturePanels(popups, dark: true, name: "panels-custom")
    let items = widgets()
    update(items)
    _ = try capture("palette-custom", items: items, dark: true, fills: [custom])
    for (key, value) in overrides {
        precondition(Store.shared.string(key: key, defaultValue: "") == value.key)
    }
    // Restore one color via the actual popup control and keep the other overrides.
    let picker = pickers(views[0])[3]
    picker.selectItem(at: 0)
    precondition(picker.sendAction(picker.action, to: picker.target))
    precondition(Store.shared.string(key: cpuKey, defaultValue: "") == MetricPalette.performance.key)
    precondition(Store.shared.string(key: ramKey, defaultValue: "") == SColor.secondOrange.key)
    update(items)
    _ = try capture("palette-restored", items: items, dark: true, fills: [MetricPalette.performance])
}

private func checkClusters() throws {
    let items = widgets()
    let chart = items[0] as! BarChart
    precondition(chart.usesClusterColors)
    update(items)
    for (name, colors) in [
        ("efficiency-performance", [MetricPalette.efficiency, MetricPalette.performance]),
        ("three-clusters", [MetricPalette.efficiency, MetricPalette.performance, MetricPalette.superCore])
    ] {
        chart.setValue(colors.map { [ColorValue(0.64, color: $0.additional as? NSColor)] })
        flush()
        _ = try capture(name, items: items, dark: true, fills: colors)
    }
    chart.colorState = .secondOrange
    precondition(!chart.usesClusterColors)
    update(items)
    _ = try capture("fixed-color", items: items, dark: true)
}

private struct PreviewProcess: Process_p {
    let pid: Int
    let name: String
    let icon: NSImage
}

private func checkProcessRows() {
    func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }
    func tracking(_ type: NSEvent.EventType) -> NSEvent? {
        NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                               context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)
    }
    guard let enter = tracking(.mouseEntered), let exit = tracking(.mouseExited),
          let click = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                                         windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
    else { fail("Missing process row mouse events") }
    let first = PreviewProcess(pid: -101, name: "First", icon: NSImage(size: NSSize(width: 16, height: 16)))
    let next = PreviewProcess(pid: -202, name: "Next", icon: NSImage(size: NSSize(width: 16, height: 16)))
    for detailed in [false, true] {
        let list = ProcessesView(values: [("Usage", nil)], n: 2, showPID: detailed, showChart: detailed)
        let rows = list.arrangedSubviews.dropFirst().compactMap { $0 as? ProcessView }
        guard rows.count == 2 else { fail("Missing process rows") }
        for (index, row) in rows.enumerated() {
            list.set(index, index == 0 ? first : next, ["1 MB"])
            let views = descendants(row)
            guard !views.contains(where: { $0 is NSButton }), let icon = views.compactMap({ $0 as? NSImageView }).first,
                  icon.image != nil, !row.trackingAreas.isEmpty else { fail("Expected a read-only row with a tracked icon") }
            row.updateLayer()
            let normal = row.layer?.backgroundColor
            row.mouseEntered(with: enter)
            row.updateLayer()
            let hover = row.layer?.backgroundColor
            row.mouseDown(with: click)
            row.updateLayer()
            guard normal != hover, row.layer?.backgroundColor == hover, !icon.isHidden else { fail("Click changed the hovered row") }
            row.mouseExited(with: exit)
            row.updateLayer()
            guard row.layer?.backgroundColor == normal else { fail("Process row stayed selected") }
        }
        for (index, row) in rows.enumerated() {
            let replacement = index == 0 ? next : first
            list.set(index, replacement, ["2 MB"])
            guard row.toolTip?.contains(String(replacement.pid)) == true else { fail("Clicked rank did not follow its new PID") }
        }
    }
    print("Read-only rankings passed hover, click, icons and PID changes in popup and preview rows")
}

private func checkMemoryPopup() throws {
    let base = SwapSample(input: 1, output: 2, time: 40)
    let next = SwapSample(input: 5, output: 8, time: 42)
    precondition(base.rates(since: nil, pageSize: 16384) == nil)
    precondition(next.rates(since: next, pageSize: 16384) == nil)
    precondition(SwapSample(input: 0, output: 9, time: 43).rates(since: next, pageSize: 4096) == nil)
    let rates = next.rates(since: base, pageSize: 16384)
    precondition(rates?.input == 32768 && rates?.output == 49152)
    precondition(SwapSample(input: 5, output: 8, time: 45).rates(since: next, pageSize: 4096)?.output == 0)

    Store.shared.set(key: "RAM_processes", value: 4)
    defer {
        Store.shared.set(key: "RAM_processes", value: 0)
        Store.shared.remove("RAM_historyExpanded")
        Store.shared.remove("RAM_historyMetric")
    }
    let ram = StatsRAM.Popup(.RAM)
    let gb = 1_073_741_824.0
    for i in 0..<180 {
        let pressure = samplePressure(i)
        ram.loadCallback(RAM_Usage(total: 32 * gb, used: 22 * gb, free: 10 * gb,
            active: 16 * gb, inactive: gb, wired: 4.1 * gb, compressed: 2.7 * gb,
            app: 15.2 * gb, cache: gb, swap: Swap(total: 4 * gb, used: 2.4 * gb, free: 1.6 * gb),
            pressure: Pressure(level: 1, value: .normal, percentage: pressure), swapins: 0, swapouts: 0), uptime: Double(i))
    }
    func populateRows() {
        let rows = ram.arrangedSubviews[1].subviews.compactMap { $0 as? ProcessesView }.first!
        let apps = [("Safari", "Safari", "3.8 GB"), ("Xcode", "dt.Xcode", "2.1 GB"),
                    ("Mail", "mail", "842 MB"), ("Preview", "Preview", "368 MB")]
        for (index, (name, id, amount)) in apps.enumerated() {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple." + id) else { continue }
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            rows.set(index, PreviewProcess(pid: -index - 1, name: name, icon: icon), [amount])
        }
    }
    flush()
    ram.prepareForDisplay()
    populateRows()
    let height = ram.frame.height
    func header() -> NSView { ram.arrangedSubviews[2] }
    let button = header().subviews.compactMap { $0 as? NSButton }.first!
    func segments() -> NSSegmentedControl {
        guard let control = header().subviews.compactMap({ $0 as? NSSegmentedControl }).first else {
            fail("Missing RAM history segments")
        }
        return control
    }
    let picker = segments()
    guard picker.isHidden, picker.segmentCount == 3, picker.selectedSegment == 1 else {
        fail("RAM history should start collapsed with pressure selected")
    }
    try capturePanels([ram], dark: true, name: "memory-dark")
    guard let collapsedTitle = button.cell?.titleRect(forBounds: button.bounds) else {
        fail("Missing RAM history title")
    }
    button.performClick(nil)
    precondition(!picker.isHidden && ram.frame.height == height + 90)
    try capturePanels([ram], dark: false, name: "memory-light")
    guard button.cell?.titleRect(forBounds: button.bounds) == collapsedTitle else {
        fail("RAM history title moved when expanding")
    }
    // The old menu stored pressure as 0, usage as 1 and swap as 2.
    for (index, saved) in [(0, 1), (1, 0), (2, 2)] {
        let control = segments()
        control.selectedSegment = index
        guard control.sendAction(control.action, to: control.target),
              Store.shared.int(key: "RAM_historyMetric", defaultValue: -1) == saved,
              ram.frame.height == height + 90 else { fail("Failed to select RAM history segment \(index)") }
        if index == 2 {
            guard ram.arrangedSubviews.last is NetworkChartView else { fail("Missing swap activity chart") }
        } else {
            let key = index == 0 ? "chartHistory" : "pressureHistory"
            guard let line = ram.arrangedSubviews.last as? LineChartView,
                  let history = Mirror(reflecting: line).descendant("history") as? LineChartData,
                  let expected = Mirror(reflecting: ram).descendant(key) as? LineChartData,
                  history === expected else { fail("Wrong RAM history for segment \(index)") }
        }
        ram.releaseContent()
        ram.prepareForDisplay()
        guard !segments().isHidden, segments().selectedSegment == index else { fail("Lost the saved RAM history selection") }
    }
    print("RAM history segments passed single-action switching, chart selection and saved menu IDs")
    ram.releaseContent()
    let pages = Int64(1_000_000_000 / vm_page_size)
    ram.loadCallback(RAM_Usage(total: 256 * gb, used: 244 * gb, free: 12 * gb,
        active: 190 * gb, inactive: gb, wired: 22 * gb, compressed: 24 * gb,
        app: 198 * gb, cache: gb, swap: Swap(total: 128 * gb, used: 123.4 * gb, free: 4.6 * gb),
        pressure: Pressure(level: 4, value: .critical, percentage: 100), swapins: pages * 3, swapouts: pages * 2),
        uptime: 180)
    flush()
    ram.prepareForDisplay()
    populateRows()
    try capturePanels([ram], dark: true, name: "memory-critical")
    Store.shared.set(key: "RAM_processes", value: 0)
    ram.numberOfProcessesUpdated()
    flush()
    precondition(ram.arrangedSubviews.last is NetworkChartView && ram.frame.height < height)
    header().subviews.compactMap { $0 as? NSButton }.first!.performClick(nil)
    precondition(ram.arrangedSubviews.count == 3)
    ram.releaseContent()
}

// Exercise the real Reader.init replay, which a direct call to Popup would bypass.
func checkCPUAndSensorReplay() {
    Store.shared.set(key: "CPU_state", value: true)
    Store.shared.set(key: "CPU_notifications_totalLoad_state", value: true)
    Store.shared.set(key: "CPU_notifications_totalLoad_value", value: 75)
    let load = CPU_Load(totalUsage: 0.8)
    DB.shared.insert(key: "CPU@LoadReader", value: load, force: true)
    let cpu = StatsCPU.CPU()
    let fields = Mirror(reflecting: cpu)
    guard let reader = fields.descendant("loadReader") as? StatsCPU.LoadReader,
          reader.value?.totalUsage == load.totalUsage,
          let chart = fields.descendant("popupView", "chartHistory") as? LineChartData,
          let preview = fields.descendant("previewView", "chartHistory") as? LineChartData,
          let alerts = fields.descendant("notificationsView") as? NotificationsWrapper else { fail("CPU replay fixture") }
    func verifyCPU(_ count: Int) {
        flush()
        let streak = Mirror(reflecting: alerts).superclassMirror?.descendant("streak") as? [String: Int]
        guard streak?["Stats_CPU_totalUsage"] == count,
              [chart, preview].allSatisfy({ $0.snapshot().compactMap { $0 }.count == count }) else {
            fail("CPU history or notifications counted the wrong number of live samples (expected \(count))")
        }
    }
    verifyCPU(0)
    reader.callback(load)
    verifyCPU(1)

    Store.shared.set(key: "Sensors_state", value: true)
    let list = Sensors_List()
    let power = StatsSensors.Sensor(key: "PSTR", name: "System Total", value: 12, group: .sensor, type: .power, platforms: [])
    list.sensors = [power]
    DB.shared.insert(key: "Sensors@SensorsReader", value: list, force: true)
    let sensors = StatsSensors.Sensors()
    let state = Mirror(reflecting: sensors)
    guard let source = state.descendant("sensorsReader") as? StatsSensors.SensorsReader,
          source.value?.sensors.first?.value == 12 else { fail("Sensor replay fixture") }
    func verifySensors(_ count: Int) {
        flush()
        guard let popup = state.descendant("popupView") as? StatsSensors.Popup,
              let readings = state.descendant("previewView", "readings") as? [String: SensorReading],
              (popup.sensorContent.histories["PSTR"]?.snapshot().compactMap { $0 }.count ?? 0) == count,
              (readings["PSTR"]?.history.snapshot().compactMap { $0 }.count ?? 0) == count else {
            fail("Sensor history counted the wrong number of live samples (expected \(count))")
        }
    }
    verifySensors(0)
    source.callback(list)
    verifySensors(1)
    withExtendedLifetime((cpu, sensors)) {}
    print("CPU and sensor replay excluded from live charts and CPU notification streaks")
}

func checkMemoryReplay() {
    guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
          FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.resolvingSymlinksInPath() ==
            URL(fileURLWithPath: home + "/Library/Application Support").resolvingSymlinksInPath(),
          Bundle.main.bundleIdentifier?.hasPrefix("local.lowverhead.preview.") == true,
          Bundle.main.object(forInfoDictionaryKey: "TeamId") is String else { fail("Expected an isolated preview bundle") }
    Store.shared.set(key: "RAM_state", value: true)
    Store.shared.set(key: "RAM_widget", value: widget_t.lineChart.rawValue)
    Store.shared.set(key: "RAM_processes", value: 0)
    Store.shared.set(key: "RAM_notifications_total_state", value: true)
    Store.shared.set(key: "RAM_notifications_total_value", value: 65)
    let gb = 1_073_741_824.0
    func sample(_ pages: Int64) -> RAM_Usage {
        RAM_Usage(total: 32 * gb, used: 22 * gb, free: 10 * gb,
                  active: 16 * gb, inactive: gb, wired: 4 * gb, compressed: 3 * gb,
                  app: 15 * gb, cache: gb, swap: Swap(total: 4 * gb, used: 2 * gb, free: 2 * gb),
                  pressure: Pressure(level: 1, value: .normal, percentage: 45), swapins: pages, swapouts: pages * 2)
    }
    DB.shared.insert(key: "RAM@UsageReader", value: sample(1), force: true)
    let module = StatsRAM.RAM()
    let fields = Mirror(reflecting: module)
    guard let reader = fields.descendant("usageReader") as? StatsRAM.UsageReader,
          let preview = fields.descendant("previewView") as? StatsRAM.Preview,
          let notifications = fields.descendant("notificationsView") as? NotificationsWrapper,
          let popup = fields.descendant("popupView") as? StatsRAM.Popup else { fail("Missing RAM module") }
    let previewCharts = ["loadHistory", "pressureHistory", "swapHistory"].compactMap {
        Mirror(reflecting: preview).descendant($0) as? LineChartData
    }
    func overThreshold() -> Int? {
        let counts = Mirror(reflecting: notifications).superclassMirror?.descendant("streak") as? [String: Int]
        return counts?["Stats_RAM_totalUsage"]
    }
    let state = Mirror(reflecting: popup)
    guard let widget = module.menuBar.widgets.first(where: { $0.isActive })?.item as? LineChart,
          let line = Mirror(reflecting: widget).descendant("chart", "history") as? LineChartData,
          let cache = state.descendant("loadCache") as? PopupCache<RAM_Usage>,
          let usage = state.descendant("chartHistory") as? LineChartData,
          let pressure = state.descendant("pressureHistory") as? LineChartData,
          let input = state.descendant("activityHistory", "input") as? LineChartData,
          let output = state.descendant("activityHistory", "output") as? LineChartData else { fail("Missing RAM history") }
    func points(_ data: LineChartData) -> [Double] { data.snapshot().compactMap { $0?.value } }
    flush()
    let restored = Mirror(reflecting: preview).descendant("latestLoad") as? RAM_Usage
    guard cache.value?.swapins == 1, restored?.swapins == 1, points(line).isEmpty,
          points(usage).isEmpty, points(pressure).isEmpty else {
        fail("The saved RAM snapshot should only populate the summary")
    }
    guard previewCharts.count == 3, previewCharts.allSatisfy({ points($0).isEmpty }), overThreshold() == 0 else {
        fail("Restored RAM entered preview history or notifications: \(previewCharts.map { points($0).count }), streak \(String(describing: overThreshold()))")
    }
    reader.callback(sample(4001))
    flush()
    guard points(usage).count == 1, points(pressure).count == 1, points(input).isEmpty, points(output).isEmpty else {
        fail("The first live RAM sample must establish a fresh swap baseline")
    }
    guard previewCharts.allSatisfy({ points($0).count == 1 }), points(line).count == 1, overThreshold() == 1 else {
        fail("Only the first live RAM sample should count towards a notification")
    }
    // End the streak without asking the OS to deliver a real notification.
    var below = sample(4001)
    below.used = 16 * gb
    below.free = 16 * gb
    popup.prepareForDisplay()
    reader.callback(below)
    flush()
    guard overThreshold() == 0 else { fail("RAM threshold streak did not reset") }
    guard points(input) == [0], points(output) == [0] else { fail("Lost a valid zero swap rate") }
    popup.releaseContent()
    reader.callback(sample(4002))
    flush()
    popup.prepareForDisplay()
    guard points(usage).count == 3, points(pressure).count == 3,
          points(input).count == 2, let rate = points(input).last, rate > 0, points(output).last == 2 * rate else {
        fail("RAM history did not survive popup release and reopen")
    }
    popup.releaseContent()
    withExtendedLifetime(module) {} // The reader callback captures its module weakly.
    print("RAM replay, preview history, notification streak, zero swap and hidden history passed")
}
