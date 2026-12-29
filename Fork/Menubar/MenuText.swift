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

    // The two averages can be reordered or paired with unrelated sensors.
    func draw(top: String, bottom: String?, x: CGFloat, height: CGFloat) -> CGFloat {
        guard self != .none else { return 0 }
        let width: CGFloat = self == .short ? 8 : 21
        var drawn = false
        for (index, key) in [top, bottom].enumerated() {
            let label: String
            switch key {
            case "Average CPU": label = self == .short ? "C" : "CPU"
            case "Average GPU": label = self == .short ? "G" : "GPU"
            default: continue
            }
            let text = NSAttributedString(string: label, attributes: [
                .font: NSFont.systemFont(ofSize: 9),
                .foregroundColor: NSColor.textColor.withAlphaComponent(0.85)
            ])
            MenuText.draw(text, x: x, width: width, height: height, top: index == 0)
            drawn = true
        }
        return drawn ? width + 1 : 0
    }
}

enum MenuText {
    static let font = NSFont.systemFont(ofSize: 10, weight: .regular)
    static let digits = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)

    // Align the cap heights of the two rows without clipping the descenders in units.
    static func draw(_ text: NSAttributedString, x: CGFloat, width: CGFloat, height: CGFloat, top: Bool) {
        let center = height / 2 + (top ? 1 : -1) * min(5.5, (height - 8) / 2)
        let y = (center - font.capHeight / 2 + font.descender).rounded() + 2
        text.draw(with: NSRect(x: x, y: y, width: width, height: ceil(font.ascender - font.descender) + 1))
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
