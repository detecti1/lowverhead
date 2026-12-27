import AppKit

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
