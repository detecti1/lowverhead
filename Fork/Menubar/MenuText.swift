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

    // The two averages can be reordered or paired with unrelated sensors.
    func draw(top: String, bottom: String?, x: CGFloat, height: CGFloat) -> CGFloat {
        guard self != .none else { return 0 }
        let width: CGFloat = self == .short ? 8 : 20
        var drawn = false
        for (index, key) in [top, bottom].enumerated() {
            let label: String
            switch key {
            case "Average CPU": label = self == .short ? "C" : "CPU"
            case "Average GPU": label = self == .short ? "G" : "GPU"
            default: continue
            }
            let text = NSAttributedString(string: label, attributes: [
                .font: MenuText.caption,
                .foregroundColor: NSColor.textColor.withAlphaComponent(0.85)
            ])
            MenuText.draw(text, x: x, width: width, height: height, top: index == 0, small: true)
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
    static func draw(_ text: NSAttributedString, x: CGFloat, width: CGFloat, height: CGFloat, top: Bool, small: Bool = false) {
        let center = height / 2 + (top ? 1 : -1) * min(5, (height - 8) / 2)
        let y = (center - font.capHeight / 2 + font.descender).rounded() + 2
        let offset = small ? 2 * opticalInset : opticalInset
        text.draw(with: NSRect(x: x, y: y + offset, width: width, height: ceil(font.ascender - font.descender) + 1))
    }

    static func offset(_ space: CGFloat, alignment: NSTextAlignment) -> CGFloat {
        switch alignment {
        case .right: return space
        case .center: return space / 2
        default: return 0
        }
    }

    struct SpeedRow {
        let value: NSAttributedString
        let unit: NSAttributedString?
        let width: CGFloat
        private let valueWidth: CGFloat
        private let unitWidth: CGFloat

        init(_ reading: (String, String), showUnit: Bool, color: NSColor) {
            value = NSAttributedString(string: reading.0, attributes: [.font: digits, .foregroundColor: color])
            if showUnit {
                let suffix = NSMutableAttributedString(string: reading.1, attributes: [.font: caption, .foregroundColor: color])
                // The slash descends below the digits. Fit it within the same 8 pt ink height.
                if let slash = reading.1.firstIndex(of: "/") {
                    suffix.addAttributes([.font: NSFont.systemFont(ofSize: 8.5), .baselineOffset: opticalInset],
                                         range: NSRange(slash...slash, in: reading.1))
                }
                unit = suffix
            } else {
                unit = nil
            }
            valueWidth = ceil(value.size().width)
            unitWidth = ceil(unit?.size().width ?? 0)
            width = valueWidth + (showUnit ? 3 + unitWidth : 0)
        }

        func draw(x: CGFloat, column: CGFloat, alignment: NSTextAlignment, height: CGFloat, top: Bool) {
            let start = x + MenuText.offset(column - width, alignment: alignment)
            MenuText.draw(value, x: start, width: valueWidth, height: height, top: top)
            if let unit {
                MenuText.draw(unit, x: start + width - unitWidth, width: unitWidth, height: height, top: top, small: true)
            }
        }
    }

    static func arrows(x: CGFloat, height: CGFloat, uploadFirst: Bool, upload: NSColor, download: NSColor) {
        for up in [true, false] {
            let symbol = NSAttributedString(string: up ? "↑" : "↓", attributes: [
                .font: font, .foregroundColor: up ? upload : download
            ])
            draw(symbol, x: x, width: 10, height: height, top: up == uploadFirst)
        }
    }
}
