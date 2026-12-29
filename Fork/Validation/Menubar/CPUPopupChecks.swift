import AppKit
@testable import Kit
@testable import StatsCPU

func cpuHistory(_ popup: StatsCPU.Popup) {
    let cores = SystemKit.shared.device.info.cpu?.cores ?? []
    let now = Date()
    let values = [0.34, 0.29, 0.22, 0.2, 0.2, 0.08, 0.08, 0.08, 0.07, 0.04, 0.38, 0.36, 0.36, 0.35, 0.35]
    for index in 0..<180 {
        let t = Double(index)
        let system = 0.08 + 0.02 * cos(t) + 0.48 * exp(-pow((t - 91) / 3, 2))
        let user = 0.16 + 0.04 * sin(t / 5) + 0.03 * cos(2 * t) + 0.45 * exp(-pow((t - 19) / 3, 2))
        let total = index == 179 ? 0.23 : system + user
        let base = index == 179 ? 0.11 : system
        popup.loadCallback(CPU_Load(totalUsage: total, usagePerCore: cores.indices.map { values[$0 % values.count] },
                                    usageECores: 0.24, usagePCores: 0.16, usageSCores: 0.36, systemLoad: base,
                                    userLoad: total - base, idleLoad: 1 - total), at: now.addingTimeInterval(t - 179))
    }
    popup.averageCallback(CPU_AverageLoad(load1: 2.97, load5: 3.5, load15: 2.89))
    popup.temperatureCallback(67)
}

private func checkCoreSamples() throws {
    let cores = [core_s(id: 0, type: .performance), core_s(id: 1, type: .performance),
                 core_s(id: 2, type: .super), core_s(id: 3, type: .efficiency)]
    var load = CPU_Load()
    load.updateCores([0.1, nil, 0.9, 0], combiningThreads: false, cores: cores)
    let replay = try JSONDecoder().decode(CPU_Load.self, from: JSONEncoder().encode(load))
    guard replay.usagePerCore.count == 4, replay.coreUsage(1) == nil, replay.coreUsage(2) == 0.9,
          replay.coreUsage(3) == 0, replay.usagePCores == 0.1, replay.usageSCores == 0.9, replay.usageECores == 0
    else { fail("Missing ticks moved a core, changed a group mean or hid a real zero") }
    load.updateCores([0.1, 0.3, nil, 0], combiningThreads: false, cores: cores)
    guard load.coreUsage(1) == 0.3, load.usagePCores == 0.2, load.usageSCores == nil
    else { fail("Core recovery or empty group") }
    load.updateCores([nil, nil, 0.25, 0.75], combiningThreads: true, cores: [])
    guard load.usagePerCore.count == 2, load.coreUsage(0) == nil, load.coreUsage(1) == 0.5
    else { fail("Missing threads shifted the next pair") }
    load.updateCores([], combiningThreads: false, cores: cores)
    guard load.coreUsage(0) == nil, load.usageECores == nil else { fail("Stale core baseline") }
}

func checkCPUPopup() throws {
    try checkCoreSamples()
    let store = Store.shared
    for key in ["systemColor", "userColor", "chartColor", "pCoresColor"] { store.remove("CPU_" + key) }
    store.set(key: "CPU_processes", value: 8)
    defer {
        for key in ["processes", "coresExpanded", "lineChartHistory", "lineChartScale"] { store.remove("CPU_" + key) }
    }
    let popup = StatsCPU.Popup(.CPU)
    func views(_ view: NSView) -> [NSView] {
        view.subviews.filter { !$0.isHidden }.flatMap { [$0] + views($0) }
    }
    func text(_ string: String) -> NSTextField? {
        views(popup).compactMap { $0 as? NSTextField }.first { $0.stringValue == string }
    }
    func refresh() {
        flush()
        popup.appear()
        popup.layoutSubtreeIfNeeded()
    }
    func disclosure() -> NSButton {
        guard let button = views(popup).compactMap({ $0 as? NSButton }).first else { fail("Missing core disclosure") }
        return button
    }
    cpuHistory(popup)
    flush()
    popup.prepareForDisplay()
    refresh()
    let height = popup.frame.height
    let title = localizedString("Top processes")
    guard let heading = text(title), text("23%") != nil, text("3.50") != nil, text("12%") != nil,
          text("11%") != nil, text("77%") != nil, text(localizedString("Sampling…")) == nil else { fail("CPU initial state") }
    let y = heading.convert(heading.bounds, to: popup).midY
    func checkPosition() {
        guard popup.frame.height == height, let field = text(title), field.convert(field.bounds, to: popup).midY == y
        else { fail("CPU process header moved") }
    }
    try capturePanels([popup], dark: false, name: "cpu-sampling")
    let names = ["Build Service", "WindowServer", "Browser", "Music", "Terminal", "Mail", "Cloud Drive", "Background Indexing and Synchronization Helper"]
    let rows = zip(names, [132.6, 19.5, 14.7, 12.1, 8.8, 6.3, 6.3, 4.6]).enumerated().map {
        TopProcess(pid: -100 - $0.offset, name: $0.element.0, usage: $0.element.1)
    }
    popup.processCallback(rows)
    popup.frequencyCallback(CPU_Frequency(value: 2453, eCore: 1200, pCore: 1375, sCore: 4608))
    refresh()
    checkPosition()
    guard text("2.45 GHz")?.toolTip?.contains("2453 MHz") == true, text("132.6%") != nil,
          text(names.last!)?.superview?.toolTip?.contains("PID: -107") == true else { fail("CPU readings or PID") }
    try capturePanels([popup], dark: false, name: "cpu-light")
    try capturePanels([popup], dark: true, name: "cpu-dark")

    guard let chart = views(popup).compactMap({ $0 as? UsageChart }).first else { fail("Missing usage chart") }
    func press(_ key: UInt16) {
        chart.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                            windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                            isARepeat: false, keyCode: key)!)
    }
    press(115)
    guard text(localizedString("CPU history total")) != nil, text("29%") != nil else { fail("First CPU sample") }
    press(124)
    press(123)
    let location = chart.convert(NSPoint(x: 142, y: 42), to: nil)
    chart.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: location, modifierFlags: [], timestamp: 0,
                                            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
    try capturePanels([popup], dark: false, name: "cpu-hover")
    press(119)
    guard views(chart).compactMap({ $0 as? NSTextField }).contains(where: { $0.stringValue == "23%" })
    else { fail("Last CPU sample") }
    press(53)
    guard text(localizedString("CPU history total")) == nil else { fail("CPU selection remained") }
    let settings = popup.settings()!
    func choose(_ key: String) {
        for control in views(settings).compactMap({ $0 as? NSPopUpButton }) {
            guard let item = control.itemArray.first(where: { $0.representedObject as? String == key }) else { continue }
            control.select(item)
            guard control.sendAction(control.action, to: control.target) else { fail("CPU setting action") }
            return
        }
        fail("Missing CPU chart option " + key)
    }
    choose("60")
    choose("fixed")
    guard store.int(key: "CPU_lineChartHistory", defaultValue: -1) == 60,
          store.string(key: "CPU_lineChartScale", defaultValue: "") == "fixed" else { fail("CPU chart settings") }
    press(119)
    guard views(chart).contains(where: { ($0 as? NSTextField)?.stringValue == "11%" }) else { fail("CPU resize lost system") }
    press(53)
    choose("180")
    choose("none")
    disclosure().performClick(nil)
    guard popup.frame.height < height, text("1375 MHz") == nil else { fail("Core collapse") }
    let compact = popup.frame.height
    popup.releaseContent()
    popup.processCallback([])
    flush()
    popup.prepareForDisplay()
    refresh()
    guard popup.frame.height == compact, text("132.6%") != nil else { fail("CPU quick reopen") }
    let toggle = disclosure()
    guard let section = toggle.superview, toggle.frame.midY == section.bounds.midY else {
        fail("Collapsed core header is off center")
    }
    try capturePanels([popup], dark: false, name: "cpu-compact-light")
    try capturePanels([popup], dark: true, name: "cpu-compact")
    disclosure().performClick(nil)
    refresh()
    checkPosition()
    popup.temperatureCallback(nil)
    popup.frequencyCallback(nil)
    popup.processCallback(Array(rows.prefix(3)))
    refresh()
    checkPosition()
    guard text("2.45 GHz") == nil, text("1375 MHz") == nil, text("Music") == nil else { fail("Stale CPU readings") }
    var edge: CGFloat?
    for value in [11.1, 88.8, 9.9, 10, 1098.8] {
        popup.processCallback([TopProcess(pid: -1, name: names.last!, usage: value)])
        refresh()
        checkPosition()
        guard let field = text(String(format: "%.1f%%", value)), field.alignment == .right,
              field.intrinsicContentSize.width <= field.bounds.width,
              field.frame.maxX == (edge ?? field.frame.maxX) else { fail("CPU reading shifted") }
        edge = field.frame.maxX
    }
    popup.loadCallback(CPU_Load(totalUsage: 1, systemLoad: 0.01, userLoad: 0.99, idleLoad: 0))
    popup.averageCallback(CPU_AverageLoad(load1: 100.11, load5: 12.04, load15: 10))
    popup.temperatureCallback(103)
    refresh()
    checkPosition()
    try capturePanels([popup], dark: false, name: "cpu-high")
    for limit in [0, 3, 5, 10, 15, 8] {
        store.set(key: "CPU_processes", value: limit)
        popup.numberOfProcessesUpdated()
        refresh()
        guard popup.frame.height == height + CGFloat(limit - 8) * 24 - (limit == 0 ? 39 : 0),
              (text(title) == nil) == (limit == 0) else { fail("CPU row limit \(limit)") }
    }
    // A failed or genuinely empty sample must replace, not replay, the previous ranking.
    popup.processCallback(rows)
    refresh()
    let reader = StatsCPU.ProcessReader(.CPU)
    reader.setInterval(30)
    reader.unlock()
    func deliver(_ result: @escaping () throws -> [RankingService.Entry]) {
        var received = false
        reader.fetch = { _, _, _, _ in try result() }
        reader.callbackHandler = { popup.processCallback($0); received = true }
        if reader.active { reader.read() } else { reader.start() }
        let deadline = Date(timeIntervalSinceNow: 2)
        while !received && Date() < deadline { flush() }
        refresh()
        checkPosition()
        guard received else { fail("Missing CPU result") }
    }
    deliver { throw CocoaError(.xpcConnectionInterrupted) }
    guard text(names[0]) == nil, text(RankingService.header(.CPU)) != nil else { fail("Stale CPU rows on error") }
    deliver { [RankingService.Entry(pid: -2, name: "Recovered", usage: 17.1, read: 0, write: 0)] }
    guard text("Recovered") != nil else { fail("Missing CPU recovery") }
    // A second consumer joining the preview must reuse its sample even after 3 s.
    popup.releaseContent()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 3.1))
    reader.start()
    popup.prepareForDisplay()
    refresh()
    guard text("Recovered") != nil else { fail("Discarded active CPU preview sample") }
    deliver { [] }
    guard text("Recovered") == nil, text(RankingService.header(.CPU)) != nil else { fail("Stale CPU rows on empty result") }
    deliver { [RankingService.Entry(pid: -2, name: "Recovered", usage: 17.1, read: 0, write: 0)] }
    reader.stop()
    popup.releaseContent()

    let live = StatsCPU.Popup(.CPU)
    let window = PopupWindow(title: "CPU", module: .CPU, view: live) { _ in }
    cpuHistory(live)
    flush()
    live.prepareForDisplay()
    window.setFrameTopLeftPoint(NSPoint(x: 8, y: NSScreen.main?.visibleFrame.maxY ?? 800))
    let initial = window.frame
    live.processCallback(rows)
    live.frequencyCallback(CPU_Frequency(value: 2453, eCore: 1200, pCore: 1375, sCore: 4608))
    flush()
    guard initial == window.frame, views(live).contains(where: { ($0 as? NSTextField)?.stringValue == "132.6%" })
    else { fail("CPU first live rows moved the window") }
    if let content = window.contentView {
        content.layoutSubtreeIfNeeded()
        let image = bitmap2x(content.bounds.size)
        content.cacheDisplay(in: content.bounds, to: image)
        try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "cpu-window.png"))
    }
    if let bars = views(live).first(where: { ($0.accessibilityValue() as? String)?.hasPrefix("CPU ") == true }) {
        let point = bars.convert(NSPoint(x: 4, y: 12), to: nil)
        let hover = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
        bars.mouseMoved(with: hover)
        guard views(live).contains(where: { ($0 as? NSTextField)?.stringValue.hasPrefix("CPU ") == true })
        else { fail("Missing per-core hover") }
        bars.mouseExited(with: hover)
    } else { fail("Missing accessible CPU core readings") }
    live.releaseContent()
    print("CPU popup height \(height), compact \(compact). Checked sampling, history, disclosure, replay and fixed columns")
}
