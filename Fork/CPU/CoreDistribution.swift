import AppKit
import Kit

final class CoreDistribution: Section {
    private let disclosure = NSButton()
    private let chevron = NSImageView()
    private var columns: [NSTextField] = []
    private var summary: NSTextField!
    private var detail: NSTextField!
    private var groups: [Group] = []
    private var expanded = Store.shared.bool(key: "CPU_coresExpanded", defaultValue: true)
    var onResize: (() -> Void)?

    init() {
        super.init(39, separator: true)
        let title = localizedString("CPU core distribution")
        let caption = label(title, x: 5, y: 9, width: 80, font: headingFont)
        chevron.frame = NSRect(x: caption.frame.minX + caption.intrinsicContentSize.width + 3, y: 11, width: 12, height: 13)
        chevron.contentTintColor = .secondaryLabelColor
        addSubview(chevron)
        let detailFont = NSFont.systemFont(ofSize: 11)
        columns = [
            label(localizedString("CPU usage column"), x: 152, y: 9, width: 55, font: detailFont, align: .right, color: .secondaryLabelColor),
            label(localizedString("Frequency"), x: 207, y: 9, width: 68, font: detailFont, align: .right, color: .secondaryLabelColor)
        ]
        detail = label("", x: 74, y: 9, width: 89, align: .center, color: .secondaryLabelColor)
        let left = chevron.frame.maxX + 4
        summary = label("", x: left, y: 9, width: 275 - left, align: .right)
        disclosure.frame = NSRect(x: 2, y: 3, width: panelWidth - 4, height: 28)
        disclosure.isBordered = false
        disclosure.title = ""
        disclosure.setAccessibilityLabel(title)
        disclosure.target = self
        disclosure.action = #selector(toggle)
        addSubview(disclosure)

        let cpu = SystemKit.shared.device.info.cpu
        let cores = cpu?.cores ?? []
        let types: [coreType] = [.efficiency, .performance, .super, .unknown]
        for type in types {
            var ids = cores.filter { $0.type == type && $0.id >= 0 }.map { Int($0.id) }.sorted()
            if type == .unknown && cores.isEmpty {
                ids = Array(0..<Int(cpu?.logicalCores ?? 0))
            }
            guard !ids.isEmpty else { continue }
            let row = Group(type: type, ids: ids, y: 32 + CGFloat(groups.count) * 29)
            row.bars.onHover = { [weak self] text in
                self?.detail.setReading(text, size: 10, weight: .medium)
            }
            groups.append(row)
            addSubview(row)
        }
        applyLayout()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func toggle() {
        expanded.toggle()
        Store.shared.set(key: "CPU_coresExpanded", value: expanded)
        applyLayout()
        onResize?()
    }

    private func applyLayout() {
        chevron.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
        disclosure.setAccessibilityExpanded(expanded)
        columns[0].isHidden = !expanded
        columns[1].isHidden = !expanded || !isARM
        detail.isHidden = !expanded
        detail.stringValue = ""
        summary.isHidden = expanded
        for row in groups { row.isHidden = !expanded }
        // Only the expanded rows need the extra space below the last group.
        let height = expanded ? 39 + CGFloat(groups.count) * 29 : 2 * disclosure.frame.midY
        _ = setHeight(groups.isEmpty ? 0 : height)
    }

    func setColors(efficiency: NSColor, performance: NSColor, superCore: NSColor) {
        for row in groups {
            switch row.type {
            case .efficiency: row.bars.color = efficiency
            case .performance: row.bars.color = performance
            case .super: row.bars.color = superCore
            case .unknown: row.bars.color = .systemBlue
            }
        }
    }

    func update(_ load: CPU_Load) {
        for row in groups { row.update(load) }
        summary.setReading(groups.map { $0.title + " " + $0.usage.stringValue }.joined(separator: "    "), size: 11, weight: .medium)
        disclosure.setAccessibilityValue(expanded ? "" : summary.stringValue)
    }

    func update(frequency: CPU_Frequency?) {
        for row in groups { row.update(frequency) }
    }
}

private final class Group: NSView {
    let type: coreType
    let title: String
    let bars: CoreBars
    private(set) var usage: NSTextField!
    private var count: NSTextField!
    private var frequency: NSTextField?

    init(type: coreType, ids: [Int], y: CGFloat) {
        self.type = type
        switch type {
        case .efficiency: title = localizedString("CPU efficiency group")
        case .performance: title = localizedString("CPU performance group")
        case .super: title = localizedString("CPU super group")
        case .unknown: title = localizedString("CPU all group")
        }
        bars = CoreBars(ids: ids)
        super.init(frame: NSRect(x: 0, y: y, width: panelWidth, height: 29))
        let caption = label(title, x: 5, y: 5, width: 45, font: .systemFont(ofSize: 11.5, weight: .semibold))
        let x = min(48, caption.frame.minX + caption.intrinsicContentSize.width + 2)
        count = label("×\(ids.count)", x: x, y: 5, width: 73 - x, font: .monospacedDigitSystemFont(ofSize: 10, weight: .medium),
                      color: .secondaryLabelColor)
        usage = label("—", x: 163, y: 5, width: 44, font: numberFont, align: .right)
        usage.setAccessibilityLabel(title + " " + localizedString("Usage"))
        if isARM {
            frequency = label("—", x: 208, y: 5, width: 67, font: numberFont, align: .right)
            frequency?.setAccessibilityLabel(title + " " + localizedString("Frequency"))
        }
        addSubview(bars)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ load: CPU_Load) {
        let fraction: Double?
        switch type {
        case .efficiency: fraction = load.usageECores
        case .performance: fraction = load.usagePCores
        case .super: fraction = load.usageSCores
        case .unknown:
            fraction = load.totalUsage
            if !isARM && !load.usagePerCore.isEmpty && bars.ids.count != load.usagePerCore.count {
                bars.ids = Array(load.usagePerCore.indices)
                count.stringValue = "×\(bars.ids.count)"
            }
        }
        usage.stringValue = percentage(fraction)
        bars.update(load.usagePerCore)
    }

    func update(_ reading: CPU_Frequency?) {
        guard let frequency else { return }
        let value: Double?
        switch type {
        case .efficiency: value = reading?.eCore
        case .performance: value = reading?.pCore
        case .super: value = reading?.sCore
        case .unknown: value = reading?.value
        }
        guard let value, value.isFinite, value > 0 else {
            frequency.stringValue = "—"
            return
        }
        let text = "\(Int(value)) MHz"
        guard frequency.stringValue != text else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        let formatted = NSMutableAttributedString(string: text, attributes: [.font: numberFont, .paragraphStyle: style])
        formatted.addAttributes([.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor],
                                range: NSRange(location: formatted.length - 3, length: 3))
        frequency.attributedStringValue = formatted
    }
}

private final class CoreBars: NSView {
    var ids: [Int]
    var color = NSColor.systemBlue { didSet { needsDisplay = true } }
    private var values: [Double] = []
    private var step: CGFloat { min(9, bounds.width / CGFloat(ids.count)) }
    var onHover: ((String) -> Void)?
    private var hovered: Int? {
        didSet {
            guard oldValue != hovered else { return }
            updateDetail()
            needsDisplay = true
        }
    }

    private func updateDetail() {
        if let hovered, ids.indices.contains(hovered) {
            onHover?(reading(ids[hovered]))
        } else {
            onHover?("")
        }
    }

    init(ids: [Int]) {
        self.ids = ids
        super.init(frame: NSRect(x: 71, y: 0, width: 90, height: 29))
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func reading(_ id: Int) -> String {
        "CPU \(id) · " + percentage(values.indices.contains(id) ? values[id] : nil)
    }

    func update(_ values: [Double]) {
        self.values = values
        if hovered != nil { updateDetail() }
        setAccessibilityValue(ids.map(reading).joined(separator: ", "))
        needsDisplay = true
    }

    override func resetCursorRects() {
        addCursorRect(NSRect(x: 0, y: 0, width: step * CGFloat(ids.count), height: bounds.height), cursor: .crosshair)
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        let i = Int(floor(convert(event.locationInWindow, from: nil).x / step))
        hovered = ids.indices.contains(i) ? i : nil
    }
    override func mouseExited(with event: NSEvent) { hovered = nil }

    override func draw(_ dirtyRect: NSRect) {
        for (i, id) in ids.enumerated() {
            let bar = NSRect(x: CGFloat(i) * step + 1, y: 5.5, width: max(1, step - min(2, step / 4)), height: 18)
            NSColor.labelColor.withAlphaComponent(0.065).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 2, yRadius: 2).fill()
            guard values.indices.contains(id), values[id].isFinite, values[id] > 0 else { continue }
            let fill = NSRect(x: bar.minX, y: bar.minY, width: bar.width, height: max(1, bar.height * min(1, values[id])))
            color.setFill()
            NSBezierPath(roundedRect: fill, xRadius: 1.5, yRadius: 1.5).fill()
        }
        if let hovered, ids.indices.contains(hovered) {
            let highlight = NSRect(x: CGFloat(hovered) * step, y: 4.5, width: step, height: 20)
            color.setStroke()
            NSBezierPath(roundedRect: highlight, xRadius: 2.5, yRadius: 2.5).stroke()
        }
    }
}
