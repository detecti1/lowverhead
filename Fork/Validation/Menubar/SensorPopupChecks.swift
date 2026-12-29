import AppKit
@testable import Kit
@testable import StatsSensors

private func sensorSample(_ offset: Int) -> [Sensor_p] {
    var items: [Sensor_p] = []
    let t = Double(offset)
    let pulse = 9 * exp(-pow((t + 74) / 6, 2)) + 4 * exp(-pow((t + 20) / 4, 2))
    let wave = sin(t / 3) + 1.8 * sin(t / 8) + 0.4 * sin(t * 2) + pulse
    func add(_ key: String, _ name: String, _ value: Double, _ type: SensorType = .temperature,
             _ group: SensorGroup = .system, average: Bool = false) {
        items.append(StatsSensors.Sensor(key: key, name: name, value: value, group: group, type: type,
                                         platforms: [], average: average))
    }
    let cpu = 39 + wave, gpu = 38.2 + wave * 0.4
    for (i, key) in ["00","04","08","0C","0G","0K"].enumerated() {
        add("Tp" + key, "CPU super core \(i + 1)", cpu + 0.5 * cos(Double(i)), .temperature, .CPU, average: true)
    }
    for (i, key) in ["0O","0R","0U","0X","0a","0d","0g","0j","0m","0p","0u","0y"].enumerated() {
        add("Tp" + key, "CPU performance core \(i + 1)", cpu + 0.5 * cos(Double(i)), .temperature, .CPU, average: true)
    }
    for i in 1...7 { add("GPU\(i)", "GPU \(i)", gpu, .temperature, .GPU, average: true) }
    add("Average CPU", "Average CPU", cpu, .temperature, .CPU)
    add("Hottest CPU", "Hottest CPU", cpu + 0.5, .temperature, .CPU)
    add("Average GPU", "Average GPU", gpu, .temperature, .GPU)
    add("Hottest GPU", "Hottest GPU", gpu, .temperature, .GPU)
    for (i, key) in ["F0Ac", "F1Ac", "Fastest fan"].enumerated() {
        items.append(Fan(id: i == 2 ? -1 : i, key: key, name: ["Left fan", "Right fan", key][i],
                         minSpeed: 1500, maxSpeed: 6000, value: 0, mode: .automatic, isComputed: i == 2))
    }
    add("TW0P", "Airport", 36.9)
    add("TH0x", "NAND", 32.9)
    add("TB1T", "Battery 1", 28)
    add("TB2T", "Battery 2", 28.3)
    add("TaLP", "Airflow left", 36)
    add("TaRF", "Airflow right", 36.3)
    add("PSTR", "System Total", 11.09 + wave, .power)
    add("CPU Power", "CPU Power", 1.01, .power)
    add("GPU Power", "GPU Power", 0.36, .power)
    add("RAM Power", "RAM Power", 0.54, .power)
    add("ANE Power", "ANE Power", 0, .power)
    add("PPBR", "Battery", 0.57, .power)
    add("PDTR", "DC In", 11.63, .power)
    add("Average System Total", "Average System Total", 11.28, .power)
    add("Total System Consumption", "Total System Consumption", 23.45, .energy)
    add("VD0R", "DC In", 20.126, .voltage)
    add("VP0R", "12V rail", 12.522, .voltage)
    add("ID0R", "DC In", 0.58, .current)
    add("IDBR", "Brightness", 0.24, .current)
    return items
}

func checkSensorPopup() throws {
    let store = Store.shared
    let preferences = ["temperature_units", "Sensors_popup_fanValue", "Sensors_popup_numbers", "Sensors_popup_power",
                       "Sensors_popup_electrical", "sensor_Tp0d_popup", "Sensors_unknown"]
    defer { preferences.forEach { store.remove($0) } }
    store.set(key: "temperature_units", value: "celsius")
    let popup = StatsSensors.Popup()
    let sample = sensorSample(0)
    // Fix chart spacing and the inspection timestamp across validation runs.
    let date = Date(timeIntervalSinceReferenceDate: 12 * 3600)
    popup.setup(sample)
    for offset in -119...0 { popup.usageCallback(sensorSample(offset), at: date.addingTimeInterval(Double(offset))) }
    flush()
    popup.prepareForDisplay()
    func panel() -> SensorPanel {
        guard let view = popup.arrangedSubviews.first as? SensorPanel else { fail("Missing sensor panel") }
        return view
    }
    func button(_ key: String) -> SensorButton {
        guard let button = panel().subviews.first(where: { $0.identifier?.rawValue == key }) as? SensorButton else {
            fail("Missing sensor button " + key)
        }
        return button
    }
    func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
    func labels(_ view: NSView) -> [String] { views(view).compactMap { ($0 as? NSTextField)?.stringValue } }
    func send(_ control: NSControl) {
        guard control.sendAction(control.action!, to: control.target) else { fail("Sensor control action") }
        popup.layoutSubtreeIfNeeded()
    }
    func mode(_ index: Int) {
        guard let control = panel().subviews.compactMap({ $0 as? NSSegmentedControl }).first else { fail("Missing map control") }
        control.selectedSegment = index
        send(control)
    }
    let compact = popup.frame.height
    let groups = panel().layout.groups
    guard groups.map({ $0.0 }) == [.performance, .superCore, .gpu], groups.map({ $0.1.count }) == [12, 6, 7],
          groups[0].1.map(\.number) == Array(1...12), button("Tp0g").probe == 7, button("ANE Power").accessibilityValue() as? String == "0.00 W"
    else { fail("Sensor order or initial readings") }
    try capturePanels([popup], dark: false, name: "sensors-light")
    try capturePanels([popup], dark: true, name: "sensors-dark")
    send(button("Tp0g"))
    guard popup.frame.height > compact else { fail("Sensor history did not open") }
    mode(1)
    guard button("Tp0g").selected, button("Tp0g").numbers else { fail("Sensor selection lost") }
    try capturePanels([popup], dark: true, name: "sensors-grid")
    send(button("close-history"))
    mode(0)
    guard popup.frame.height == compact else { fail("Sensor layout did not return to compact") }
    send(button("power"))
    send(button("electrical"))
    let expanded = popup.frame.height
    guard expanded > compact, button("VD0R").accessibilityValue() as? String == "20.126 V" else { fail("Electrical precision") }
    store.set(key: "temperature_units", value: "fahrenheit")
    var changed = sample
    for i in changed.indices {
        if changed[i].key == "Tp0g" { changed[i].value = 93.4 }
        if changed[i].key == "F0Ac" { changed[i].value = 3000 }
        if changed[i].key == "F1Ac" { changed[i].value = 1 }
        if changed[i].key == "RAM Power", var sensor = changed[i] as? StatsSensors.Sensor {
            sensor.setPowerReading(nil)
            changed[i] = sensor
        }
    }
    popup.usageCallback(changed, at: date.addingTimeInterval(1))
    flush()
    popup.appear()
    guard popup.frame.height == expanded, button("RAM Power").accessibilityValue() as? String == "—",
          button("Tp0g").value == "200.1" else { fail("Missing power or Fahrenheit") }
    try capturePanels([popup], dark: false, name: "sensors-expanded")
    mode(1)
    try capturePanels([popup], dark: false, name: "sensors-fahrenheit")
    mode(0)
    guard let settings = popup.settings(),
          let fanMenu = views(settings).compactMap({ $0 as? NSPopUpButton }).first(where: {
              $0.itemArray.contains { $0.representedObject as? String == "rpm" }
          }) else { fail("Missing fan settings") }
    fanMenu.selectItem(at: fanMenu.indexOfItem(withRepresentedObject: "rpm"))
    send(fanMenu)
    guard labels(panel()).contains("3000 RPM"), !labels(panel()).contains("1 RPM") else { fail("Fan format change") }
    popup.releaseContent()
    store.set(key: "sensor_Tp0d_popup", value: false)
    popup.prepareForDisplay()
    guard popup.frame.height == expanded, panel().layout.groups[0].1[5].number == 7, button("Tp0g").value == "200.1"
    else { fail("Sensor replay, hidden key or disclosure persistence") }
    try capturePanels([popup], dark: true, name: "sensors-rpm")

    popup.releaseContent()
    var next = changed
    guard let hidden = next.firstIndex(where: { $0.key == "Tp0d" }) else { fail("Missing hidden sensor") }
    next[hidden].value = 54.25
    popup.usageCallback(next, at: date.addingTimeInterval(2))
    flush()
    let points = popup.sensorContent.histories["Tp0d"]?.snapshot().compactMap { $0?.value }
    guard popup.arrangedSubviews.isEmpty, points?.count == 120, points?.last == 54.25 / 100
    else { fail("Hidden sensor history stopped while the popup was closed") }
    popup.prepareForDisplay()
    popup.setup(changed.filter { $0.key == "Fastest fan" })
    guard labels(panel()).contains("0 RPM"), popup.sensorContent.histories.isEmpty
    else { fail("Removed sensors retained their histories in a fan-only catalog") }
    popup.setup(changed.filter { $0.key == "F0Ac" })
    guard labels(panel()).contains("3000 RPM") else { fail("Single fan") }
    popup.setup([])
    guard popup.frame.height < compact else { fail("Empty sensor layout") }
    let efficiency = StatsSensors.Sensor(key: "Te01", name: "CPU efficiency core 1", value: 35.3,
                                         group: .CPU, type: .temperature, platforms: [], average: true)
    popup.setup(sample.filter { $0.type != .fan } + [efficiency])
    guard panel().layout.groups.map({ $0.0 }) == [.efficiency, .performance, .superCore, .gpu],
          panel().layout.fans.isEmpty else { fail("Sensor order on fanless machines") }
    popup.releaseContent()
    preferences.forEach { store.remove($0) }
    store.set(key: "temperature_units", value: "celsius")
    let attached = StatsSensors.Popup()
    let window = PopupWindow(title: localizedString("Sensors"), module: .sensors, view: attached) { _ in }
    attached.setup(sample)
    for offset in -119...0 { attached.usageCallback(sensorSample(offset), at: date.addingTimeInterval(Double(offset))) }
    flush()
    attached.prepareForDisplay()
    window.setFrameTopLeftPoint(NSPoint(x: 8, y: NSScreen.main?.visibleFrame.maxY ?? 800))
    guard let content = window.contentView, let body = attached.arrangedSubviews.first as? SensorPanel,
          let target = body.subviews.first(where: { $0.identifier?.rawValue == "Tp0g" }) as? SensorButton,
          let chart = body.subviews.compactMap({ $0 as? SensorChart }).first else { fail("Missing window content") }
    content.layoutSubtreeIfNeeded()
    let initial = window.frame
    func save(_ name: String) throws {
        let bitmap = bitmap2x(content.bounds.size)
        content.cacheDisplay(in: content.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: name + ".png"))
    }
    try save("sensors-window")
    let point = NSPoint(x: target.bounds.midX, y: target.bounds.midY)
    guard content.hitTest(target.convert(point, to: content.superview)) === target else { fail("Temperature hit test") }
    let hover = NSEvent.mouseEvent(with: .mouseMoved, location: chart.convert(NSPoint(x: 106, y: 45), to: nil),
                                   modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                   eventNumber: 0, clickCount: 0, pressure: 0)!
    chart.mouseMoved(with: hover)
    target.mouseEntered(with: hover)
    guard labels(body).contains(body.layout.names["Tp0g"]!) else { fail("Temperature hover") }
    try save("sensors-hover")
    chart.mouseExited(with: hover)
    target.mouseExited(with: hover)
    func control(_ key: String) -> NSControl {
        guard let control = body.subviews.first(where: { $0.identifier?.rawValue == key }) as? NSControl
        else { fail("Missing sensor control " + key) }
        return control
    }
    func activate(_ key: String) {
        let sender = control(key)
        guard sender.sendAction(sender.action!, to: sender.target) else { fail("Inactive control " + key) }
        content.layoutSubtreeIfNeeded()
    }
    func switchMode(_ index: Int) {
        let key = "distribution-mode"
        (control(key) as! NSSegmentedControl).selectedSegment = index
        activate(key)
        guard window.firstResponder !== control(key) else { fail("Temperature mode took keyboard focus") }
    }
    switchMode(1)
    switchMode(0)
    guard window.frame == initial else { fail("Temperature mode did not reset") }
    for key in ["TB1T", "power", "PPBR", "electrical", "IDBR"] {
        let group = key == "power" || key == "electrical"
        activate(key)
        if !group {
            guard (control(key) as? SensorButton)?.selected == true else { fail("Missing history for " + key) }
            activate(key == "PPBR" ? "close-history" : key)
            guard (control(key) as? SensorButton)?.selected == false else { fail("Selection persisted for " + key) }
        }
        guard window.firstResponder !== control(key) else { fail("Unfocused activation left highlight on " + key) }
    }
    activate("electrical")
    activate("power")
    guard window.frame == initial else { fail("Sensor controls did not reset") }
    try save("sensors-dismissed")
    func press(_ code: UInt16) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                          windowNumber: window.windowNumber, context: nil, characters: "",
                                          charactersIgnoringModifiers: "", isARepeat: false, keyCode: code),
              let responder = window.firstResponder as? SensorButton else { fail("Missing keyboard focus") }
        responder.keyDown(with: event)
    }
    guard window.makeFirstResponder(control("Tp0g")) else { fail("Cannot focus temperature") }
    press(36)
    content.layoutSubtreeIfNeeded()
    guard window.frame.maxY == initial.maxY, window.frame.width == initial.width,
          body.subviews.contains(where: { $0.identifier?.rawValue == "history" }) else { fail("History window anchor") }
    press(53)
    guard window.frame == initial else { fail("History dismissal") }
    press(124)
    guard (window.firstResponder as? SensorButton)?.probe == 8 else { fail("Keyboard navigation") }
    press(123)
    guard (window.firstResponder as? SensorButton)?.probe == 7 else { fail("Reverse keyboard navigation") }
    attached.releaseContent()

    print("Sensor panel \(compact) pt, expanded \(expanded) pt. Order, selection, replay, fan variants and missing power passed")
}
