import AppKit

enum TemperatureLabels: String, CaseIterable {
    case none, short, full

    static let preference = "Lowverhead.Sensors.temperatureLabels"

    var title: String {
        switch self {
        case .none: return localizedString("None")
        case .short: return "C / G"
        case .full: return "CPU / GPU"
        }
    }

    static var saved: Self {
        Self(rawValue: Store.shared.string(key: preference, defaultValue: Self.none.rawValue)) ?? .none
    }

    static func isPair(_ items: [Stack_t]) -> Bool {
        guard items.count == 2 else { return false }
        let a = items[0].key, b = items[1].key
        return (a == "Average CPU" && b == "Average GPU") || (a == "Average GPU" && b == "Average CPU")
    }

    // Reserve the peak around the whole pair. When values shrink, the label
    // stays beside its reading and the menu item keeps its previous width.
    func drawPair(_ top: (key: String, text: WidgetTextCache.Entry),
                  _ bottom: (key: String, text: WidgetTextCache.Entry),
                  alignment: NSTextAlignment, height: CGFloat, peak: inout CGFloat) -> CGFloat {
        let width = ceil(max(top.text.width, bottom.text.width))
        peak = max(peak, width)
        let x = MenuText.opticalInset + MenuText.offset(peak - width, alignment: alignment)
        let labels = draw(top: top.key, bottom: bottom.key, x: x, height: height)
        MenuText.draw(top.text.string, x: x + labels, width: width, height: height, top: true)
        MenuText.draw(bottom.text.string, x: x + labels, width: width, height: height, top: false)
        return labels + peak
    }

    private static let shortCPU = MenuText.Line("C", font: MenuText.caption)
    private static let shortGPU = MenuText.Line("G", font: MenuText.caption)
    private static let fullCPU = MenuText.Line("CPU", font: MenuText.caption)
    private static let fullGPU = MenuText.Line("GPU", font: MenuText.caption)

    // The two averages can be reordered or paired with unrelated sensors.
    func draw(top: String, bottom: String?, x: CGFloat, height: CGFloat) -> CGFloat {
        guard self != .none else { return 0 }
        let width: CGFloat = self == .short ? 8 : 20
        let color = NSColor.textColor.withAlphaComponent(0.85)
        var drawn = false
        for (index, key) in [top, bottom].enumerated() {
            let label: MenuText.Line
            switch key {
            case "Average CPU": label = self == .short ? Self.shortCPU : Self.fullCPU
            case "Average GPU": label = self == .short ? Self.shortGPU : Self.fullGPU
            default: continue
            }
            label.draw(x: x, height: height, top: index == 0, small: true, color: color)
            drawn = true
        }
        return drawn ? width + 1 : 0
    }
}

extension StackWidget {
    func temperatureLabelRow() -> PreferencesRow {
        let labels = NSPopUpButton()
        labels.addItems(withTitles: TemperatureLabels.allCases.map(\.title))
        labels.selectItem(withTitle: temperatureLabels.title)
        labels.identifier = NSUserInterfaceItemIdentifier(TemperatureLabels.preference)
        labels.target = self
        labels.action = #selector(changeTemperatureLabels)
        return PreferencesRow(localizedString("Sensor average labels"), component: labels)
    }

    @objc private func changeTemperatureLabels(_ sender: NSPopUpButton) {
        temperatureLabels = TemperatureLabels.allCases[sender.indexOfSelectedItem]
        Store.shared.set(key: TemperatureLabels.preference, value: temperatureLabels.rawValue)
        redraw()
    }
}

enum MenuText {
    static let font = NSFont.systemFont(ofSize: 10, weight: .regular)
    static let caption = NSFont.systemFont(ofSize: 9)
    static let digits = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)

    // Center both rows within the 18 pt graph tracks, including the
    // overshoot of round digits. Smaller capitals need another Retina pixel.
    static let opticalInset: CGFloat = 0.5
    private static func baseline(height: CGFloat, top: Bool, small: Bool) -> CGFloat {
        let center = height / 2 + (top ? 1 : -1) * min(5, (height - 8) / 2)
        let y = (center - font.capHeight / 2 + font.descender).rounded() + 2
        let offset = small ? 2 * opticalInset : opticalInset
        return y + offset
    }

    static func draw(_ text: NSAttributedString, x: CGFloat, width: CGFloat, height: CGFloat, top: Bool) {
        let y = baseline(height: height, top: top, small: false)
        text.draw(with: NSRect(x: x, y: y, width: width, height: ceil(font.ascender - font.descender) + 1))
    }

    static func offset(_ space: CGFloat, alignment: NSTextAlignment) -> CGFloat {
        switch alignment {
        case .right: return space
        case .center: return space / 2
        default: return 0
        }
    }

    // Status item snapshots reuse the same glyphs across scales and appearances.
    // Keep only the layout. Resolve the color in each destination context.
    struct Line {
        private let line: CTLine
        let width: CGFloat

        init(_ text: String, font: NSFont) {
            let string = NSMutableAttributedString(string: text, attributes: [
                .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
            ])
            // Keep the slash within the same 8 pt ink height as the digits.
            if let slash = text.firstIndex(of: "/") {
                string.addAttributes([.font: NSFont.systemFont(ofSize: 8.5), .baselineOffset: opticalInset],
                                     range: NSRange(slash...slash, in: text))
            }
            line = CTLineCreateWithAttributedString(string)
            width = ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
        }

        func draw(x: CGFloat, height: CGFloat, top: Bool, small: Bool = false, color: NSColor) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            let matrix = context.textMatrix
            context.saveGState()
            color.setFill()
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: x, y: baseline(height: height, top: top, small: small))
            CTLineDraw(line, context)
            context.restoreGState()
            context.textMatrix = matrix
        }
    }

    private static let up = Line("↑", font: font)
    private static let down = Line("↓", font: font)

    static func arrows(x: CGFloat, height: CGFloat, uploadFirst: Bool, upload: NSColor, download: NSColor) {
        up.draw(x: x, height: height, top: uploadFirst, color: upload)
        down.draw(x: x, height: height, top: !uploadFirst, color: download)
    }
}

final class SpeedRenderer {
    private struct Reading: Equatable {
        let input, output: Int64
        let base: DataSizeBase
        let unit: String
        let showUnit: Bool
    }

    private struct Row {
        let value: MenuText.Line
        let unit: MenuText.Line?
        let width: CGFloat

        init(bytes: Int64, reading: Reading) {
            let text = Units(bytes: bytes).getReadableTuple(base: reading.base, unit: reading.unit)
            value = MenuText.Line(text.0, font: MenuText.digits)
            unit = reading.showUnit ? MenuText.Line(text.1, font: MenuText.caption) : nil
            width = value.width + (unit.map { $0.width + 3 } ?? 0)
        }

        func draw(x: CGFloat, column: CGFloat, alignment: NSTextAlignment, height: CGFloat, top: Bool, color: NSColor) {
            let start = x + MenuText.offset(column - width, alignment: alignment)
            value.draw(x: start, height: height, top: top, color: color)
            if let unit {
                unit.draw(x: start + width - unit.width, height: height, top: top, small: true, color: color)
            }
        }
    }

    // Prepare on demand so paused or hidden widgets do no formatting work.
    // SpeedWidget allows concurrent draws. Never hold the lock while painting.
    private let lock = NSLock()
    private var last: (reading: Reading, input: Row, output: Row)?

    private func rows(for reading: Reading) -> (Row, Row) {
        lock.lock()
        defer { lock.unlock() }
        if let last, last.reading == reading { return (last.input, last.output) }
        let input = Row(bytes: reading.input, reading: reading)
        let output = Row(bytes: reading.output, reading: reading)
        last = (reading, input, output)
        return (input, output)
    }

    func draw(input: Int64, output: Int64, base: DataSizeBase, unit: String, showUnit: Bool,
              inputColor: NSColor, outputColor: NSColor, inputFirst: Bool,
              x: CGFloat, height: CGFloat, alignment: NSTextAlignment) -> CGFloat {
        let reading = Reading(input: input, output: output, base: base, unit: unit, showUnit: showUnit)
        let (download, upload) = rows(for: reading)
        let column = max(showUnit ? 48 : 30, download.width, upload.width)
        download.draw(x: x, column: column, alignment: alignment, height: height, top: inputFirst, color: inputColor)
        upload.draw(x: x, column: column, alignment: alignment, height: height, top: !inputFirst, color: outputColor)
        return column
    }
}
