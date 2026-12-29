import AppKit
import Kit

// Overview, inline history and power sparkline share the same live rings.
// Match timestamps instead of assuming both averages have the same gaps.
final class SensorChart: NSView {
    static let cpu = tint(light: 0x187cea, dark: 0x60afff)
    static let gpu = tint(light: 0x009f8a, dark: 0x3fd2b7)
    static let power = tint(light: 0x9060d9, dark: 0xbd97ff)

    private static func tint(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
    }

    struct Trace {
        let key: String
        let title: String
        let color: NSColor
        let history: LineChartData
    }

    private struct Point {
        let time: Date
        let value: Double
    }

    override var isFlipped: Bool { true }
    private let traces: [Trace]
    private let type: SensorType
    private let spark: Bool
    private var points: [[Point?]] = []
    private var dates: [Date] = []
    private var minimum = 0.0
    private var maximum = 0.0
    private var selection: Int?
    private var dragging = false
    private var current = false
    private var unit = UnitTemperature.current
    private let plot: NSRect
    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
    private static let duration: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter
    }()

    init(frame: NSRect, traces: [Trace], type: SensorType, spark: Bool = false) {
        self.traces = traces
        self.type = type
        self.spark = spark
        let top: CGFloat = spark ? 2 : 19
        plot = NSRect(x: 1, y: top, width: frame.width - 2, height: frame.height - top - 2)
        super.init(frame: frame)
        if !spark {
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited], owner: self))
            setAccessibilityElement(true)
            setAccessibilityRole(.group)
            setAccessibilityLabel(traces.map(\.title).joined(separator: ", "))
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func refresh(_ snapshot: SensorSnapshot) {
        current = traces.contains { snapshot.readings[$0.key]?.panelValue != nil }
        unit = snapshot.unit
        if spark { isHidden = !current }
        reload()
    }

    private func reload() {
        guard !dragging else { return }
        points = traces.map { trace in
            trace.history.snapshot().map { sample in
                sample.map { Point(time: $0.ts, value: $0.value * 100) }
            }
        }
        let samples = points.flatMap { $0.compactMap { $0 } }
        dates = Array(Set(samples.map(\.time))).sorted()
        minimum = samples.map(\.value).min() ?? 0
        maximum = samples.map(\.value).max() ?? 0
        // Keep small fluctuations at idle from filling the full plot height.
        if type == .temperature, maximum - minimum < 2 {
            let midpoint = (minimum + maximum) / 2
            minimum = midpoint - 1
            maximum = midpoint + 1
        }
        if let selection, !dates.indices.contains(selection) { self.selection = nil }
        needsDisplay = true
    }

    private func x(_ time: Date) -> CGFloat {
        guard let first = dates.first, let last = dates.last, first < last else { return plot.maxX }
        return plot.minX + plot.width * time.timeIntervalSince(first) / last.timeIntervalSince(first)
    }

    private func position(_ sample: Point) -> NSPoint {
        let fraction = maximum > minimum ? (sample.value - minimum) / (maximum - minimum) : 0.5
        return NSPoint(x: x(sample.time), y: plot.maxY - fraction * plot.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        if !spark {
            let grid = NSBezierPath()
            for part in 1...3 {
                let x = (plot.minX + plot.width * CGFloat(part) / 4).rounded()
                grid.move(to: NSPoint(x: x, y: plot.minY))
                grid.line(to: NSPoint(x: x, y: plot.maxY))
            }
            grid.move(to: NSPoint(x: plot.minX, y: plot.midY))
            grid.line(to: NSPoint(x: plot.maxX, y: plot.midY))
            grid.lineWidth = 0.6
            grid.setLineDash([2, 3], count: 2, phase: 0)
            NSColor.labelColor.withAlphaComponent(0.12).setStroke()
            grid.stroke()
        }
        for (trace, line) in zip(traces, points) {
            for segment in line.split(whereSeparator: { $0 == nil }) {
                let positions = segment.compactMap { $0.map(position) }
                guard let first = positions.first else { continue }
                if positions.count == 1 {
                    trace.color.setFill()
                    NSBezierPath(ovalIn: NSRect(x: first.x - 2, y: first.y - 2, width: 4, height: 4)).fill()
                    continue
                }
                let path = NSBezierPath()
                path.move(to: first)
                for point in positions.dropFirst() { path.line(to: point) }
                let area = NSBezierPath()
                area.append(path)
                area.line(to: NSPoint(x: path.currentPoint.x, y: plot.maxY))
                area.line(to: NSPoint(x: first.x, y: plot.maxY))
                area.close()
                trace.color.withAlphaComponent(spark ? 0.16 : 0.1).setFill()
                area.fill()
                trace.color.setStroke()
                path.lineJoinStyle = .round
                path.lineWidth = spark ? 1 : 1.35
                path.stroke()
            }
        }
        guard !spark else { return }
        if let selection {
            inspect(dates[selection])
        } else if let first = dates.first, let last = dates.last {
            let span = last.timeIntervalSince(first)
            let rounded = (span / 60).rounded() * 60
            let duration = rounded > 0 && abs(span - rounded) < 1.5 ? rounded : span.rounded()
            if !current {
                caption(Self.clock.string(from: first), 5, 83)
            } else if duration > 0, let label = Self.duration.string(from: duration) {
                caption(localizedString("CPU history ago", label), 5, 83)
            }
            if type == .temperature {
                let range = [floor(SensorText.degrees(minimum, unit: unit)), ceil(SensorText.degrees(maximum, unit: unit))]
                    .map { String(format: "%.0f°", $0) }
                caption(range.joined(separator: " – "), 90, bounds.width - 180, align: .center)
            }
            caption(current ? localizedString("CPU history now") : Self.clock.string(from: last), bounds.width - 84, 79, align: .right)
        } else {
            caption(localizedString("Sensor no history"), 4, bounds.width - 8, align: .center)
        }
    }

    private func caption(_ text: String, _ x: CGFloat, _ width: CGFloat, align: NSTextAlignment = .left,
                         color: NSColor = .secondaryLabelColor) {
        let style = NSMutableParagraphStyle()
        style.alignment = align
        style.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in: NSRect(x: x, y: 2, width: width, height: 15), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: color, .paragraphStyle: style
        ])
    }

    private func inspect(_ date: Date) {
        caption(Self.clock.string(from: date), 5, 60)
        NSColor.secondaryLabelColor.setStroke()
        let cursor = NSBezierPath()
        cursor.move(to: NSPoint(x: x(date), y: plot.minY))
        cursor.line(to: NSPoint(x: x(date), y: plot.maxY))
        cursor.lineWidth = 0.75
        cursor.stroke()
        let width = (bounds.width - 72) / CGFloat(traces.count)
        for (index, trace) in traces.enumerated() {
            let sample = points[index].first { $0?.time == date } ?? nil
            let reading = sample.map { SensorText.reading($0.value, type, unit: unit) } ?? "—"
            let prefix = traces.count == 1 ? "" : trace.title + " "
            caption(prefix + reading, 66 + width * CGFloat(index), width, align: .right, color: .labelColor)
            if let sample {
                let p = position(sample)
                let dot = NSBezierPath(ovalIn: NSRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5))
                trace.color.setFill()
                dot.fill()
                NSColor.windowBackgroundColor.setStroke()
                dot.stroke()
            }
        }
    }

    override var acceptsFirstResponder: Bool { !spark }
    override func hitTest(_ point: NSPoint) -> NSView? { spark ? nil : super.hitTest(point) }
    override func resetCursorRects() { if !spark { addCursorRect(bounds, cursor: .crosshair) } }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        let px = convert(event.locationInWindow, from: nil).x
        select(dates.indices.min { abs(x(dates[$0]) - px) < abs(x(dates[$1]) - px) })
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        dragging = true
        mouseMoved(with: event)
    }
    override func mouseDragged(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseUp(with event: NSEvent) {
        dragging = false
        if !bounds.contains(convert(event.locationInWindow, from: nil)) { selection = nil }
        reload()
    }
    override func mouseExited(with event: NSEvent) { select(nil) }
    override func resignFirstResponder() -> Bool {
        select(nil)
        return super.resignFirstResponder()
    }
    override func keyDown(with event: NSEvent) {
        guard !dates.isEmpty else { super.keyDown(with: event); return }
        let end = dates.count - 1
        switch event.keyCode {
        case 123: select(max(0, (selection ?? end) - 1))
        case 124: select(min(end, (selection ?? end) + 1))
        case 115: select(0)
        case 119: select(end)
        case 53 where selection != nil: select(nil)
        default: super.keyDown(with: event)
        }
    }

    private func select(_ index: Int?) {
        guard selection != index else { return }
        selection = index
        needsDisplay = true
    }
}
