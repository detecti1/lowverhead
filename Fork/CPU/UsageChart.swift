import AppKit
import Kit

final class UsageChart: Section {
    static let blue = tint(light: 0x3286e7, dark: 0x65b1ff)
    static let coral = tint(light: 0xe87567, dark: 0xff9586)

    private static func tint(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
    }

    private struct Sample {
        let date: Date
        let total, system: Double
    }

    private let totalHistory: LineChartData
    private let systemHistory: LineChartData
    private var samples: [Sample?] = []
    private var maximum = 1.0
    private var scale: Scale = .none
    private var fixedScale = 1.0
    private var userColor = blue
    private var systemColor = coral
    private var outline = blue
    private var selection: Int?
    private var dragging = false
    private var start: NSTextField!
    private var end: NSTextField!
    private var captions: [NSTextField] = []
    private var readings: [NSTextField] = []
    private let plot = NSRect(x: 1, y: 18, width: panelWidth - 2, height: 57)
    private let clock: DateFormatter = {
        let format = DateFormatter()
        format.dateFormat = "HH:mm:ss"
        return format
    }()
    private let duration: DateComponentsFormatter = {
        let format = DateComponentsFormatter()
        format.allowedUnits = [.hour, .minute, .second]
        format.unitsStyle = .abbreviated
        format.maximumUnitCount = 2
        return format
    }()

    init(total: LineChartData, system: LineChartData) {
        totalHistory = total
        systemHistory = system
        super.init(76)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        start = label("", x: 5, y: 2, width: 108, font: font, color: .secondaryLabelColor)
        end = label("", x: 171, y: 2, width: 104, font: font, align: .right, color: .secondaryLabelColor)
        for (i, key) in ["CPU history total", "User", "System"].enumerated() {
            let x = CGFloat([55, 126, 203][i])
            let edge = CGFloat([112, 184, 275][i])
            let caption = localizedString(key)
            captions.append(label(caption, x: x, y: 2, width: edge - x - 25, font: font, color: .secondaryLabelColor))
            let field = label("", x: edge - 32, y: 2, width: 32,
                              font: .monospacedDigitSystemFont(ofSize: 10, weight: .semibold), align: .right)
            field.setAccessibilityLabel(caption)
            readings.append(field)
        }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited], owner: self))
        setAccessibilityRole(.group)
        setAccessibilityLabel(localizedString("Usage history"))
        historyUpdated()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setColors(user: NSColor, system: NSColor, outline: NSColor) {
        userColor = user
        systemColor = system
        self.outline = outline
        needsDisplay = true
    }

    func setScale(_ scale: Scale, fixedScale: Double) {
        self.scale = scale
        self.fixedScale = fixedScale
        needsDisplay = true
    }

    func historyUpdated() {
        guard !dragging else { return }
        let total = totalHistory.snapshot(), system = systemHistory.snapshot()
        if total.count != samples.count { selection = nil }
        samples = zip(total, system).map { top, base in
            guard let top, let base, top.ts == base.ts else { return nil }
            return Sample(date: top.ts, total: top.value, system: base.value)
        }
        maximum = samples.reduce(0) { max($0, $1?.total ?? 0) }
        updateLabels()
    }

    private func updateLabels() {
        let sample = selection.flatMap { samples[$0] }
        for field in captions + readings { field.isHidden = sample == nil }
        end.isHidden = sample != nil
        if let sample {
            start.stringValue = clock.string(from: sample.date)
            let values = UsageSplit(total: sample.total, system: sample.system)
            for (field, value) in zip(readings, [values.total, values.user, values.system]) {
                field.stringValue = value
            }
        } else {
            let first = samples.firstIndex { $0 != nil }
            let last = samples.lastIndex { $0 != nil }
            let now = localizedString("CPU history now")
            end.stringValue = last == nil ? "" : now
            start.stringValue = ""
            if let first, let last, first < last, let a = samples[first], let b = samples[last] {
                let span = b.date.timeIntervalSince(a.date)
                // A full one-second ring spans 179 seconds. Round only the range
                // label near a whole minute, never the timestamps used for inspection.
                let minute = (span / 60).rounded() * 60
                let range = minute > 0 && abs(minute - span) < 1.5 ? minute : span.rounded()
                if range > 0, let text = duration.string(from: range) {
                    start.stringValue = localizedString("CPU history ago", text)
                }
            }
        }
        needsDisplay = true
    }

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x
        let index = Int(((x - plot.minX) / plot.width * CGFloat(samples.count - 1)).rounded())
        select(min(max(index, 0), samples.count - 1))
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
        historyUpdated()
    }

    override func mouseExited(with event: NSEvent) { select(nil) }
    override func resignFirstResponder() -> Bool {
        select(nil)
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        let current = selection ?? samples.count - 1
        switch event.keyCode {
        case 123: select(samples.indices.last { $0 < current && samples[$0] != nil } ?? current)
        case 124: select(samples.indices.first { $0 > current && samples[$0] != nil } ?? current)
        case 115: select(samples.firstIndex { $0 != nil })
        case 119: select(samples.lastIndex { $0 != nil })
        case 53 where selection != nil: select(nil)
        default: super.keyDown(with: event)
        }
    }

    private func select(_ index: Int?) {
        guard selection != index else { return }
        selection = index
        updateLabels()
    }

    private func point(_ i: Int, _ value: Double) -> NSPoint {
        let height = scaleValue(scale: scale, value: value, maxValue: maximum, zeroValue: 0.01,
                                maxHeight: plot.height, limit: fixedScale)
        return NSPoint(x: plot.minX + CGFloat(i) * plot.width / CGFloat(samples.count - 1),
                       y: plot.maxY - min(plot.height, max(0, height)))
    }

    override func draw(_ dirtyRect: NSRect) {
        let grid = NSBezierPath()
        for fraction in [1.0 / 3, 2.0 / 3] {
            let x = (plot.minX + plot.width * fraction).rounded()
            grid.move(to: NSPoint(x: x, y: plot.minY))
            grid.line(to: NSPoint(x: x, y: plot.maxY))
        }
        grid.move(to: NSPoint(x: plot.minX, y: plot.midY))
        grid.line(to: NSPoint(x: plot.maxX, y: plot.midY))
        grid.lineWidth = 0.6
        grid.setLineDash([2, 3], count: 2, phase: 0)
        NSColor.labelColor.withAlphaComponent(0.12).setStroke()
        grid.stroke()

        var top: [NSPoint] = [], base: [NSPoint] = []
        func drawSegment() {
            guard let first = top.first, let last = top.last else { return }
            if top.count == 1 {
                // A lone reading still has a visible extent without bridging a sampling gap.
                top.append(NSPoint(x: last.x + 1, y: last.y))
                base.append(NSPoint(x: last.x + 1, y: base[0].y))
            }
            let bottom = [NSPoint(x: first.x, y: plot.maxY), NSPoint(x: top.last!.x, y: plot.maxY)]
            drawLayer(base, over: bottom, color: systemColor, stroke: systemColor, width: 0.7)
            drawLayer(top, over: base, color: userColor, stroke: outline, width: 1.15)
            top.removeAll(keepingCapacity: true)
            base.removeAll(keepingCapacity: true)
        }
        for (i, sample) in samples.enumerated() {
            guard let sample else { drawSegment(); continue }
            top.append(point(i, sample.total))
            base.append(point(i, sample.system))
        }
        drawSegment()

        guard let i = selection, let sample = samples[i] else { return }
        let cursor = NSBezierPath()
        let total = point(i, sample.total)
        cursor.move(to: NSPoint(x: total.x, y: plot.minY))
        cursor.line(to: NSPoint(x: total.x, y: plot.maxY))
        cursor.lineWidth = 0.75
        NSColor.secondaryLabelColor.setStroke()
        cursor.stroke()
        for (p, color) in [(total, outline), (point(i, sample.system), systemColor)] {
            let dot = NSBezierPath(ovalIn: NSRect(x: p.x - 2.6, y: p.y - 2.6, width: 5.2, height: 5.2))
            color.setFill()
            dot.fill()
            NSColor.windowBackgroundColor.setStroke()
            dot.lineWidth = 1
            dot.stroke()
        }
        for (x, color) in [(118.0, userColor), (195.0, systemColor)] {
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: 7, width: 6, height: 6), xRadius: 2, yRadius: 2).fill()
        }
    }

    private func drawLayer(_ edge: [NSPoint], over lower: [NSPoint], color: NSColor, stroke: NSColor, width: CGFloat) {
        let path = NSBezierPath()
        path.move(to: edge[0])
        for p in edge.dropFirst() { path.line(to: p) }
        path.lineJoinStyle = .round
        path.lineWidth = width
        let area = NSBezierPath()
        area.append(path)
        for p in lower.reversed() { area.line(to: p) }
        area.close()
        NSGraphicsContext.saveGraphicsState()
        area.addClip()
        NSGradient(starting: color.withAlphaComponent(0.67), ending: color.withAlphaComponent(0.34))?
            .draw(from: NSPoint(x: 0, y: plot.minY), to: NSPoint(x: 0, y: plot.maxY), options: [])
        NSGraphicsContext.restoreGraphicsState()
        stroke.setStroke()
        path.stroke()
    }
}
