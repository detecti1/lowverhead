// Fixed-input, forced 2x draws. No timers, status items or monitoring modules.
import AppKit
import Kit

_ = NSApplication.shared
NSApp.setActivationPolicy(.prohibited)
let source = CommandLine.arguments[1]
let styles = FileManager.default.fileExists(atPath: source + "/Fork/Menubar/MenubarStyle.swift")
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 32),
                      styleMask: .borderless, backing: .buffered, defer: false)
window.appearance = NSAppearance(named: .darkAqua)

func fail(_ message: String) -> Never {
    fputs("Drawing probe failed: \(message)\n", stderr)
    exit(1)
}

func bitmap(_ size: CGSize) -> NSBitmapImageRep {
    guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2),
        pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { fail("bitmap") }
    image.size = size
    guard let pixels = image.bitmapData else { fail("pixel storage") }
    memset(pixels, 0, image.bytesPerPlane)
    return image
}

let modules: [(String, widget_t)] = [
    ("Net", .speed), ("Sensors", .stack), ("CPU", .barChart), ("RAM", .pieChart), ("Battery", .battery)
]
var items = [(String, WidgetWrapper)]()
for mode in styles ? ["default", "styled", "no-unit", "labeled"] : ["default"] {
    let styled = mode != "default"
    let labeled = mode == "labeled"
    for (directory, type) in modules {
        if labeled && type != .stack { continue }
        if mode == "no-unit" && type != .speed { continue }
        guard let config = NSDictionary(contentsOfFile: "\(source)/Modules/\(directory)/config.plist"),
              let name = config["Name"] as? String, let widgets = config["Widgets"] as? NSDictionary
        else { fail(directory) }
        // Battery has no style toggle and serves as a repeated control.
        if styles && type != .battery {
            Store.shared.set(key: "Lowverhead.\(name).\(type.rawValue).style", value: styled)
            if type == .stack {
                Store.shared.set(key: "Lowverhead.Sensors.temperatureLabels", value: labeled ? "short" : "none")
            } else if type == .speed {
                Store.shared.set(key: "Network_speed_units", value: mode != "no-unit")
            }
        }
        guard let view = type.new(module: name, config: widgets, defaultWidget: type)?.item as? WidgetWrapper
        else { fail(name) }
        window.contentView?.addSubview(view)
        switch view {
        case let v as SpeedWidget: v.setValue(input: 193_000, output: 36_000)
        case let v as StackWidget:
            v.setValues([Stack_t(key: labeled ? "Average CPU" : "CPU", value: "44°"),
                         Stack_t(key: labeled ? "Average GPU" : "GPU", value: "39°")])
        case let v as BarChart: v.setValue([[ColorValue(0.68, color: .systemPink)], [ColorValue(0.32, color: .systemBlue)]])
        case let v as PieChart: v.setValue([ColorValue(0.35, color: .systemBlue), ColorValue(0.10, color: .systemPink),
                                           ColorValue(0.13, color: .systemYellow)])
        case let v as BatteryWidget: v.setValue(percentage: 0.72, ACStatus: false)
        default: fail(name)
        }
        items.append(("\(mode),\(name)", view))
    }
}

// First draws can schedule width changes on the main queue.
for _ in 0..<3 {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025))
    for (_, view) in items { view.cacheDisplay(in: view.bounds, to: bitmap(view.bounds.size)) }
}
let images = items.map { bitmap($0.1.bounds.size) }
// Reverse order each round. Percentiles describe 11 batch means after 3 warm-ups.
let draws = 64
var times = [[(cpu: Double, wall: Double)]](repeating: [], count: items.count)
for round in -3..<11 {
    for index in round.isMultiple(of: 2) ? Array(items.indices) : items.indices.reversed() {
        let view = items[index].1
        let image = images[index]
        let wall = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        autoreleasepool {
            for _ in 0..<draws { view.cacheDisplay(in: view.bounds, to: image) }
        }
        let cpuNS = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpu
        let wallNS = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - wall
        if round >= 0 {
            times[index].append((Double(cpuNS) / Double(draws * 1000), Double(wallNS) / Double(draws * 1000)))
        }
    }
}
for (i, image) in images.enumerated() {
    guard let bytes = image.bitmapData, UnsafeBufferPointer(start: bytes, count: image.bytesPerPlane).contains(where: { $0 != 0 })
    else { fail("empty image for \(items[i].0)") }
}
print("style,module,width_pt,draws_per_round,rounds,cpu_us_p10,cpu_us_p50,cpu_us_p90,wall_us_p50,wall_us_p90")
for (i, item) in items.enumerated() {
    let cpu = times[i].map(\.cpu).sorted()
    let wall = times[i].map(\.wall).sorted()
    let values = [cpu[1], cpu[5], cpu[9], wall[5], wall[9]].map { String(format: "%.3f", $0) }
    print("\(item.0),\(images[i].size.width),\(draws),\(cpu.count),\(values.joined(separator: ","))")
}
