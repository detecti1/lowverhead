import AppKit
@testable import Kit

_ = NSApplication.shared
NSApp.setActivationPolicy(.prohibited)

func fail(_ message: String) -> Never {
    fputs("FAIL: \(message)\n", stderr)
    exit(1)
}

@MainActor
func checkPerformanceControl() {
    let input = Pipe()
    precondition(dup2(input.fileHandleForReading.fileDescriptor, STDIN_FILENO) == STDIN_FILENO)
    let display = MenuDisplay.shared
    let view = NSView()
    func send(_ commands: String) {
        input.fileHandleForWriting.write(Data(commands.utf8))
    }
    func waitFor(_ condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 3)
        while !condition() {
            if Date() >= deadline { fail("performance control did not transition") }
            flush()
        }
    }
    func canWake() -> Bool {
        display.wake()
        return !display.asleep && display.pendingCount == 0
    }

    display.wake()
    send("pause\n")
    waitFor { display.asleep }
    precondition(display.deferDisplay(view))
    NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
    precondition(!canWake() && display.asleep && display.pendingCount == 1)
    send("check\nresume\n")
    waitFor(canWake)
    send("pause\n")
    waitFor { display.asleep }
    precondition(display.deferDisplay(view))
    input.fileHandleForWriting.closeFile()
    waitFor(canWake)
}

if CommandLine.arguments.dropFirst().first == "--performance-test" {
    MainActor.assumeIsolated { checkPerformanceControl() }
    exit(0)
}

// CombinedView can already be observing before the first widget accesses shared.
// Run this before creating any widgets, including when every display is asleep.
MainActor.assumeIsolated {
    let observer = NotificationCenter.default.addObserver(forName: MenuDisplay.changed, object: nil, queue: nil) { _ in
        fail("MenuDisplay broadcast its initial state before shared was ready")
    }
    _ = MenuDisplay.shared
    NotificationCenter.default.removeObserver(observer)
}

func flush() {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025))
}

func styleSwitch(in view: NSView) -> NSSwitch? {
    if let control = view as? NSSwitch, control.identifier?.rawValue.hasPrefix("Lowverhead.") == true {
        return control
    }
    for child in view.subviews {
        if let control = styleSwitch(in: child) { return control }
    }
    return nil
}

func widgets() -> [WidgetWrapper] {
    let modules: [(String, widget_t)] = [("CPU", .barChart), ("Sensors", .stack), ("RAM", .pieChart), ("Net", .speed)]
    return modules.map { directory, type in
        let config = NSDictionary(contentsOfFile: "\(CommandLine.arguments[1])/Modules/\(directory)/config.plist")!
        let widget = type.new(module: config["Name"] as! String, config: config["Widgets"] as! NSDictionary, defaultWidget: type)!
        return widget.item as! WidgetWrapper
    }
}

func update(_ items: [WidgetWrapper], low: Bool = false) {
    let cpu = items[0] as! BarChart
    cpu.setValue([
        [ColorValue(low ? 0.02 : 0.68, color: cpu.usesClusterColors ? color("CPU_pCoresColor", MetricPalette.performance) : nil)],
        [ColorValue(low ? 0 : 0.32, color: cpu.usesClusterColors ? color("CPU_sCoresColor", MetricPalette.superCore) : nil)]
    ])
    (items[1] as! StackWidget).setValues([Stack_t(key: "Average CPU", value: low ? "100°" : "44°"), Stack_t(key: "Average GPU", value: "39°")])
    (items[2] as! PieChart).setValue([
        ColorValue(0.35, color: color("RAM_appColor", MetricPalette.appMemory)),
        ColorValue(0.10, color: color("RAM_wiredColor", MetricPalette.wired)),
        ColorValue(0.13, color: color("RAM_compressedColor", MetricPalette.compressed))
    ])
    (items[3] as! SpeedWidget).setValue(input: low ? 1_234_567_890 : 193_000, output: low ? 0 : 36_000)
    flush()
}

func bitmap2x(_ size: CGSize) -> NSBitmapImageRep {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = size
    return bitmap
}

func capture(_ name: String, items: [WidgetWrapper], dark: Bool, gap: CGFloat = 12, fills: [SColor] = []) throws -> Data {
    let frame = NSRect(x: 0, y: 0, width: 264, height: 32)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    let view = window.contentView!
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor(srgbRed: dark ? 0.15 : 0.94, green: dark ? 0.16 : 0.94,
                                         blue: dark ? 0.18 : 0.95, alpha: 1).cgColor
    for widget in items { view.addSubview(widget) }

    func render() -> NSBitmapImageRep {
        let bitmap = bitmap2x(frame.size)
        let total = items.reduce(CGFloat(0)) { $0 + $1.frame.width } + gap * CGFloat(items.count - 1)
        var x = floor((frame.width - total) / 2)
        for widget in items {
            widget.setFrameOrigin(NSPoint(x: x, y: (frame.height - widget.frame.height) / 2))
            x += widget.frame.width + gap
        }
        view.cacheDisplay(in: frame, to: bitmap)
        return bitmap
    }
    _ = render()
    flush()
    let bitmap = render()
    guard items.allSatisfy({ frame.contains($0.frame) }) else { fail("\(name) exceeds the preview frame") }
    if !fills.isEmpty {
        var missing = Set(fills.compactMap { ($0.additional as? NSColor)?.hexString })
        for y in 0..<bitmap.pixelsHigh where !missing.isEmpty {
            for x in 0..<bitmap.pixelsWide {
                if let pixel = bitmap.colorAt(x: x, y: y) { missing.remove(pixel.hexString) }
            }
        }
        precondition(missing.isEmpty, "\(name) missing fills: \(missing)")
    }
    let data = bitmap.representation(using: .png, properties: [:])!
    try data.write(to: URL(fileURLWithPath: name + ".png"))
    print(name, items.map { $0.frame.width })
    for widget in items { widget.removeFromSuperview() }
    return data
}

@MainActor
func checkSleepTransition() {
    let display = MenuDisplay.shared
    let initial = display.asleep
    defer { display.setAsleep(initial) }
    func waitForCheck() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.8)) }

    var reads = 0
    display.confirmSleep { reads += 1; return reads > 1 }
    guard !display.asleep else { fail("stopped drawing before every display slept") }
    waitForCheck()
    guard display.asleep, reads == 2 else { fail("missed late display sleep") }

    display.wake()
    display.confirmSleep { reads += 1; return false }
    display.wake()
    waitForCheck()
    guard !display.asleep, reads == 3 else { fail("wake did not cancel the sleep check") }

    display.confirmSleep { reads += 1; return false }
    display.confirmSleep { reads += 1; return false }
    waitForCheck()
    guard !display.asleep, reads == 6 else { fail("mixed displays or duplicate sleep notifications") }
    display.confirmSleep { true }
    guard display.asleep else { fail("confirmed sleep was unnecessarily delayed") }
    print("Menu sleep transition: delayed sleep, wake cancellation, mixed displays and immediate sleep passed")
}

@MainActor
func checkDisplaySleep(expected: Data) throws {
    let display = MenuDisplay.shared
    let initial = display.asleep
    defer { display.setAsleep(initial) }
    display.setAsleep(false)
    let live = widgets()
    for item in live { item.menuDisplay = display }
    update(live)
    (live[2] as! PieChart).setValue([ColorValue(0.5, color: .systemYellow)])
    flush()
    let before = try capture("before-sleep", items: live, dark: true)
    guard before != expected, display.pendingCount == 0 else { fail("invalid awake baseline") }

    display.setAsleep(true)
    update(live, low: true)
    // Three wrappers and the styled pie subview each request a redraw.
    let pending = display.pendingCount
    guard pending == live.count else { fail("expected four deferred views, got \(pending)") }
    update(live)
    (live[3] as! SpeedWidget).setValue(input: 0, output: 0, available: false)
    update(live, low: true)
    guard display.pendingCount == pending else { fail("widget requests accumulated during sleep") }

    // Check wake invalidation before any forced drawing can mask a missed request.
    final class Sentinel: NSView {
        var requests = 0
        override var needsDisplay: Bool {
            get { super.needsDisplay }
            set {
                if newValue { requests += 1 }
                super.needsDisplay = newValue
            }
        }
    }
    let sentinel = Sentinel(frame: .zero)
    let beforeWake = sentinel.requests
    guard display.deferDisplay(sentinel) else { fail("invalid sleep sentinel") }
    display.setAsleep(false)
    guard sentinel.requests == beforeWake + 1 else { fail("wake did not invalidate the deferred view") }
    flush()
    guard display.pendingCount == 0 else { fail("pending requests after wake") }
    let after = try capture("after-wake", items: live, dark: true)
    guard after == expected else { fail("wake did not restore the latest values and widths") }
    print("Menu sleep: \(pending) deferred views, wake matches the awake 2x reference")
}

// Capture the same option rows that the settings window embeds.
func captureSettings(_ settings: [NSView]) throws {
    let frame = NSRect(x: 0, y: 0, width: 360, height: 224)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    let view = window.contentView!
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor(white: 0.15, alpha: 1).cgColor
    for (i, container) in settings.enumerated() {
        let section = (container as! NSStackView).arrangedSubviews[0]
        section.removeFromSuperview()
        view.addSubview(section)
        NSLayoutConstraint.activate([
            section.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            section.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            section.topAnchor.constraint(equalTo: view.topAnchor, constant: CGFloat(i * 54 + 6))
        ])
    }
    let bitmap = bitmap2x(frame.size)
    for _ in 0..<2 {
        view.layoutSubtreeIfNeeded()
        view.cacheDisplay(in: frame, to: bitmap)
        flush()
    }
    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "settings.png"))
}

func checkFirstRunDefaults() {
    let store = Store.shared
    let keys = ["Lowverhead.CPU.bar_chart.style", "Lowverhead.Sensors.sensors.style",
                "Lowverhead.RAM.pie_chart.style", "Lowverhead.Network.speed.style"]
    let combined = "RAM_combinedProcesses"
    let defaults = keys + [combined]
    func check(_ condition: Bool, _ message: String) {
        guard condition else {
            fputs("First-run defaults: \(message)\n", stderr)
            exit(1)
        }
    }
    store.set(key: "runAtLoginInitialized", value: false)
    store.applyFreshDefaults()
    check(defaults.allSatisfy { !store.exist(key: $0) }, "changed an existing profile")
    store.remove("runAtLoginInitialized")

    store.copyStatsPreferences(["Network_widget": "speed"])
    store.applyFreshDefaults()
    check(defaults.allSatisfy { !store.exist(key: $0) }, "changed an imported profile")
    store.remove("Network_widget")
    store.remove("setupProcess")

    for enabled in [false, true] {
        store.copyStatsPreferences([combined: enabled])
        store.applyFreshDefaults()
        check(store.bool(key: combined, defaultValue: !enabled) == enabled, "changed imported RAM grouping")
        store.remove(combined)
        store.remove("setupProcess")
    }

    // An import with no portable settings still goes through the fresh setup wizard.
    store.copyStatsPreferences(["setupProcess": true])
    store.applyFreshDefaults()
    check(store.bool(key: combined, defaultValue: false), "fresh RAM ranking did not combine processes")
    let fresh = widgets()
    let controls = fresh.compactMap { styleSwitch(in: $0.settings()) }
    check(controls.map { $0.identifier?.rawValue } == keys && controls.allSatisfy { $0.state == .on },
          "expected four enabled styles")
    withExtendedLifetime(fresh) { controls[0].performClick(nil) }
    store.set(key: combined, value: false)
    store.applyFreshDefaults()
    let reloaded = Store()
    check(!reloaded.bool(key: combined, defaultValue: true), "disabled RAM grouping did not persist")
    check(!reloaded.bool(key: keys[0], defaultValue: true), "disabled style did not persist")
    check(widgets().map { styleSwitch(in: $0.settings())?.state } == [.off, .on, .on, .on],
          "lost a saved per-widget choice")
    for key in defaults { store.remove(key) }
    print("Menu bar styles and RAM grouping passed existing, imported, fresh and saved choices")
}

func checkSpeedLayout() throws {
    let store = Store.shared
    defer {
        store.remove("Network_base")
        store.remove("Network_speedUnit")
    }
    let speed = SpeedWidget(title: "Network", config: nil)
    speed.setValue(input: 2_518_000, output: 15_000)
    flush()
    func snapshot(_ state: String) throws -> Data {
        try capture("speed-" + state, items: [speed], dark: true)
    }

    // Preferences can change without a new sample, including while traffic is idle.
    let original = try snapshot("auto")
    store.set(key: "Network_base", value: "bit")
    let bits = try snapshot("bits")
    store.set(key: "Network_speedUnit", value: SizeUnit.KB.key)
    let fixed = try snapshot("fixed")
    store.remove("Network_base")
    store.remove("Network_speedUnit")
    let restored = try snapshot("restored")
    guard original != bits, bits != fixed, original == restored else { fail("Stale speed format") }

    speed.setValue(input: 2_518_000, output: 0)
    let idleUpload = try snapshot("upload-idle")
    speed.setValue(input: 0, output: 0)
    let idle = try snapshot("idle")
    guard original != idleUpload, idleUpload != idle else { fail("Stale speed reading") }
}

func checkTemperatureLabels() throws {
    let store = Store.shared
    let keys = [TemperatureLabels.preference, "Sensors_sensors_monospacedFont", "Sensors_sensors_alignment",
                "stack_Average CPU_index", "stack_Average GPU_index"]
    defer { keys.forEach { store.remove($0) } }
    store.set(key: keys[1], value: true)
    store.set(key: keys[2], value: "right")
    let rows = [Stack_t(key: "Average CPU", value: "39°"), Stack_t(key: "Average GPU", value: "38°")]
    func selector(_ view: NSView) -> NSPopUpButton? {
        if view.identifier?.rawValue == TemperatureLabels.preference { return view as? NSPopUpButton }
        return view.subviews.lazy.compactMap(selector).first
    }
    let stack = StackWidget(title: "Sensors", config: nil)
    let settings = stack.settings()
    guard let button = selector(settings), button.indexOfSelectedItem == 0,
          selector(StackWidget(title: "Clock", config: nil).settings()) == nil else { fail("Sensor label preferences") }
    let speed = SpeedWidget(title: "Network", config: nil)
    speed.setValue(input: 38_000, output: 39_000)
    func snapshot(_ name: String, _ widget: StackWidget, _ readings: [Stack_t]) throws -> Data {
        widget.setValues(readings)
        flush()
        return try capture("sensors-labels-" + name, items: [widget, speed], dark: true)
    }
    _ = try snapshot("none", stack, rows)
    let plain = stack.frame.width
    let otherRows = [Stack_t(key: "TW0P", value: "39°"), Stack_t(key: "TH0x", value: "38°")]
    let unrelated = StackWidget(title: "Sensors", config: nil)
    _ = try snapshot("unrelated", unrelated, otherRows)
    let otherWidth = unrelated.frame.width
    for index in [1, 2] {
        button.selectItem(at: index)
        precondition(button.sendAction(button.action!, to: button.target))
        let result = try snapshot(String(index), stack, rows)
        let width = stack.frame.width
        precondition(width > plain)
        let restored = StackWidget(title: "Sensors", config: nil)
        let persisted = try snapshot("restored", restored, rows)
        precondition(result == persisted)
        // Peak widths persist for the life of the widget. Exercise growth on the second instance.
        _ = try snapshot("three-digits", restored, [Stack_t(key: "Average CPU", value: "100°"), rows[1]])
        let peak = restored.frame.width
        precondition(peak > width)
        _ = try snapshot("after-peak", restored, rows)
        precondition(restored.frame.width == peak)
        _ = try snapshot("other", stack, otherRows)
        precondition(stack.frame.width == otherWidth)
    }
    store.set(key: keys[3], value: 1)
    store.set(key: keys[4], value: 0)
    _ = try snapshot("reordered", stack, rows)
}

// Draw without AppKit's normal bounds clip. Any ink in the padding would
// disappear at the edge of a real status item.
func checkInkBounds(_ widget: WidgetWrapper) {
    let padding = 3
    let size = widget.bounds.size
    let bitmap = bitmap2x(CGSize(width: size.width + 2 * CGFloat(padding), height: size.height + 2 * CGFloat(padding)))
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let context = NSGraphicsContext.current!.cgContext
    context.clear(CGRect(origin: .zero, size: bitmap.size))
    context.translateBy(x: CGFloat(padding), y: CGFloat(padding))
    widget.draw(widget.bounds)
    let edge = 2 * padding
    var hasInk = false
    for y in 0..<bitmap.pixelsHigh {
        for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0 {
            guard x >= edge, x < bitmap.pixelsWide - edge, y >= edge, y < bitmap.pixelsHigh - edge else {
                fail("\(widget.title) would clip at pixel (\(x), \(y))")
            }
            hasInk = true
        }
    }
    precondition(hasInk)
}

func checkMenuSpacing() throws {
    let store = Store.shared
    let keys = ["RAM_pie_chart_label", "CPU_bar_chart_label", "Sensors_sensors_alignment",
                "Sensors_sensors_monospacedFont", TemperatureLabels.preference,
                "stack_Average CPU_index", "stack_Average GPU_index"]
    defer { keys.forEach { store.remove($0) } }
    for key in [keys[0], keys[1], keys[3]] { store.set(key: key, value: true) }
    store.set(key: keys[2], value: "center")
    store.set(key: keys[4], value: TemperatureLabels.short.rawValue)
    store.set(key: keys[5], value: 0)
    store.set(key: keys[6], value: 1)
    let cpu = BarChart(title: "CPU", config: nil)
    let ram = PieChart(title: "RAM", config: nil)
    let temperatures = StackWidget(title: "Sensors", config: nil)
    let network = SpeedWidget(title: "Network", config: nil)
    let strip: [WidgetWrapper] = [ram, cpu, temperatures, network]
    cpu.setValue([[ColorValue(0.09, color: MetricPalette.performance.additional as? NSColor)],
                  [ColorValue(0.06, color: MetricPalette.superCore.additional as? NSColor)]])
    ram.setValue([ColorValue(0.34, color: MetricPalette.appMemory.additional as? NSColor),
                  ColorValue(0.1, color: MetricPalette.wired.additional as? NSColor),
                  ColorValue(0.24, color: MetricPalette.compressed.additional as? NSColor)])
    func readings(_ top: String, _ bottom: String) {
        temperatures.setValues([Stack_t(key: "Average CPU", value: top), Stack_t(key: "Average GPU", value: bottom)])
        flush()
    }
    network.setValue(input: 10_000, output: 7_000)
    readings("54°", "53°")
    let original = try capture("menu-spacing", items: strip, dark: true, gap: 16)
    checkInkBounds(temperatures)
    checkInkBounds(network)
    let initial = strip.map { $0.frame.width }
    let settings = ram.settings()
    func labelSwitch(_ view: NSView) -> NSSwitch? {
        if let control = view as? NSSwitch, control.target === ram { return control }
        return view.subviews.lazy.compactMap(labelSwitch).first
    }
    guard let toggle = labelSwitch(settings), toggle.state == .on else { fail("Missing RAM label toggle") }
    toggle.performClick(nil)
    flush()
    guard ram.frame.width < initial[0] else { fail("Hidden RAM label still reserves space") }
    toggle.performClick(nil)
    flush()
    let toggled = try capture("menu-label-restored", items: strip, dark: true, gap: 16)
    guard toggled == original else { fail("RAM label differs from initial layout after a round trip") }
    _ = try capture("menu-reordered", items: [network, temperatures, ram, cpu], dark: false, gap: 16)
    precondition(strip.map { $0.frame.width } == initial)
    readings("100°", "89°")
    _ = try capture("menu-wide", items: strip, dark: true, gap: 16)
    checkInkBounds(temperatures)
    let peak = strip.map { $0.frame.width }
    readings("54°", "53°")
    _ = try capture("menu-recovered", items: strip, dark: true, gap: 16)
    checkInkBounds(temperatures)
    precondition(peak[2] > initial[2] && strip.map { $0.frame.width } == peak)
}

checkFirstRunDefaults()
let items = widgets()
update(items)
let original = try capture("default", items: items, dark: true)
let settings = items.map { $0.settings() }
let switches = settings.compactMap { styleSwitch(in: $0) }
precondition(switches.count == 4 && switches.allSatisfy { $0.state == .off })
for control in switches { control.performClick(nil) }
update(items)
let styled = try capture("dark", items: items, dark: true,
                         fills: [MetricPalette.performance, MetricPalette.superCore, MetricPalette.compressed])
precondition(original != styled)
_ = try capture("light", items: items, dark: false)
try captureSettings(widgets().map { $0.settings() })
let restored = widgets()
precondition(restored.allSatisfy { styleSwitch(in: $0.settings())?.state == .on })
update(restored)
let persisted = try capture("persisted", items: restored, dark: true)
precondition(styled == persisted)
try checkPalette()
try checkSpeedLayout()
try checkTemperatureLabels()
try checkMenuSpacing()
Store.shared.set(key: "Network_speedUnit", value: SizeUnit.KB.key)
update(restored, low: true)
let long = try capture("long", items: restored, dark: true)
MainActor.assumeIsolated { checkSleepTransition() }
do { try MainActor.assumeIsolated { try checkDisplaySleep(expected: long) } }
catch { fail("menu sleep preview: \(error)") }
precondition(restored[3].frame.width > items[3].frame.width)
Store.shared.remove("Network_speedUnit")
Store.shared.set(key: "Network_speed_icon", value: "arrows")
Store.shared.set(key: "Network_speed_displayValue", value: "io")
Store.shared.set(key: "Network_speed_iconAlignment", value: "right")
Store.shared.set(key: "Network_speed_units", value: false)
Store.shared.set(key: "RAM_pie_chart_monochrome", value: true)
let custom = widgets()
update(custom)
_ = try capture("custom", items: custom, dark: false)
precondition(custom[3].frame.width < items[3].frame.width)
Store.shared.remove("Network_speed_icon")
for control in switches { control.performClick(nil) }
update(items)
let reverted = try capture("reverted", items: items, dark: true)
precondition(original == reverted)
for other in [BarChart(title: "GPU", config: nil), PieChart(title: "Disk", config: nil),
              StackWidget(title: "Clock", config: nil), SpeedWidget(title: "Disk", config: nil)] as [WidgetWrapper] {
    precondition(styleSwitch(in: other.settings()) == nil)
}

// A service outage must look different from valid idle traffic, even on recovery.
let speed = SpeedWidget(title: "Network", config: nil)
let chart = NetworkChart(title: "Network", config: nil)
for widget in [speed, chart] as [WidgetWrapper] {
    let idle = try capture("idle", items: [widget], dark: true)
    speed.setValue(input: 0, output: 0, available: false)
    chart.setValue(upload: 0, download: 0, available: false)
    flush()
    let missing = try capture("missing", items: [widget], dark: true)
    speed.setValue(input: 0, output: 0)
    chart.setValue(upload: 0, download: 0)
    flush()
    let recovered = try capture("recovered", items: [widget], dark: true)
    precondition(idle != missing && idle == recovered)
}
checkMemoryReplay()
checkCPUAndSensorReplay()
