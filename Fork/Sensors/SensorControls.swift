import AppKit
import Kit

private enum HeatScale {
    // Fixed Celsius scale, independent of the currently visible range.
    static let gradient = NSGradient(colors: [
        0x80bded, 0x55a8e8, 0x43b8b0, 0xedb452, 0xef775e, 0xe94b48
    ].map { rgb in
        NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    })!
}

final class TemperatureLegend: NSView {
    override var isFlipped: Bool { true }
    private var scale = false
    private var start: NSTextField!
    private var end: NSTextField!
    private var high: NSTextField!

    override init(frame: NSRect) {
        super.init(frame: frame)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        start = label("", x: 0, y: 4, width: 175, font: font, color: .secondaryLabelColor)
        end = label("", x: 81, y: 4, width: 45, font: font, color: .secondaryLabelColor)
        high = label("", x: 178, y: 4, width: 92, font: font, align: .right, color: .secondaryLabelColor)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(name: String?, value: String?, unit: UnitTemperature, dense: Bool) {
        scale = !dense && name == nil
        end.isHidden = !scale
        if let name, let value {
            start.stringValue = name
            high.stringValue = value
        } else if dense {
            start.stringValue = localizedString("Sensor numbered values", unit.symbol)
            high.stringValue = ""
        } else {
            start.stringValue = unit == .fahrenheit ? "86°" : "30°"
            end.stringValue = unit == .fahrenheit ? "212°" : "100°"
            high.stringValue = localizedString("Sensor group high")
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard scale else { return }
        let ramp = NSBezierPath(roundedRect: NSRect(x: 24, y: 8, width: 53, height: 6), xRadius: 2, yRadius: 2)
        HeatScale.gradient.draw(in: ramp, angle: 0)
    }
}

final class FanTrack: NSView {
    var percent = 0 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 2.5, yRadius: 2.5).fill()
        guard percent > 0 else { return }
        var bar = bounds
        bar.size.width *= min(1, CGFloat(percent) / 100)
        NSColor.systemBlue.setFill()
        NSBezierPath(roundedRect: bar, xRadius: 2.5, yRadius: 2.5).fill()
    }
}

final class SensorButton: NSButton {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    var probe: Int?
    var numbers = false
    var dot: NSColor?
    var selected = false
    var heat: Double? { didSet { if heat != oldValue { needsDisplay = true } } }
    var value = "" { didSet { if value != oldValue { needsDisplay = true } } }
    var onHover: ((SensorButton?) -> Void)?
    private var hovered = false
    private var waitingForExit = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        title = ""
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited], owner: self))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func icon(_ symbol: String, frame: NSRect) {
        let image = NSImageView(frame: frame)
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        image.contentTintColor = .secondaryLabelColor
        image.imageScaling = .scaleProportionallyUpOrDown
        addSubview(image)
    }

    func reading(_ text: String) {
        let key = identifier?.rawValue ?? ""
        let name = accessibilityLabel() ?? key
        let hint = "\(name) · \(key) · \(text)"
        if toolTip != hint {
            toolTip = hint
            setAccessibilityValue(text)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    // A replacement under the stationary pointer can get a fresh enter event
    // immediately after dismissal. Wait for an actual return to the reading.
    func resetHoverAfterClick() {
        guard let window else { return }
        waitingForExit = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        guard !waitingForExit else { return }
        hovered = true
        onHover?(self)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        waitingForExit = false
        guard hovered else { return }
        hovered = false
        onHover?(nil)
        needsDisplay = true
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        onHover?(self)
        needsDisplay = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        onHover?(nil)
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 49: performClick(nil)
        case 53 where selected: superview?.cancelOperation(nil)
        case 123, 124:
            guard probe != nil, let buttons = superview?.subviews.compactMap({ $0 as? SensorButton }).filter({ $0.probe != nil }),
                  let index = buttons.firstIndex(of: self) else { super.keyDown(with: event); return }
            let next = index + (event.keyCode == 123 ? -1 : 1)
            if buttons.indices.contains(next) {
                window?.makeFirstResponder(buttons[next])
                buttons[next].scrollToVisible(buttons[next].bounds)
            }
        default: super.keyDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let focused = window?.firstResponder === self
        let active = hovered || isHighlighted || focused
        if probe != nil, !numbers {
            let block = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 5.5), xRadius: 3, yRadius: 3)
            if let heat {
                HeatScale.gradient.interpolatedColor(atLocation: max(0, min(1, (heat - 30) / 70))).setFill()
                block.fill()
            } else {
                NSGraphicsContext.saveGraphicsState()
                block.addClip()
                NSColor.secondaryLabelColor.withAlphaComponent(0.35).setStroke()
                let stripes = NSBezierPath()
                stripes.lineWidth = 2
                for x in stride(from: -bounds.height, through: bounds.width, by: 5) {
                    stripes.move(to: NSPoint(x: x, y: bounds.height))
                    stripes.line(to: NSPoint(x: x + bounds.height, y: 0))
                }
                stripes.stroke()
                NSGraphicsContext.restoreGraphicsState()
            }
            if selected || active {
                NSColor.labelColor.setStroke()
                block.lineWidth = selected ? 2 : 1
                block.stroke()
            }
            return
        }
        if selected || active || numbers {
            let color = selected ? NSColor.systemBlue.withAlphaComponent(0.2)
                : NSColor.labelColor.withAlphaComponent(active ? 0.09 : 0.045)
            color.setFill()
            let rect = numbers ? bounds.insetBy(dx: 1.5, dy: 1.5) : bounds
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
        }
        if let probe, numbers {
            (String(probe) as NSString).draw(at: NSPoint(x: 6, y: 7), withAttributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor
            ])
            let style = NSMutableParagraphStyle()
            style.alignment = .right
            (value as NSString).draw(in: NSRect(x: 19, y: 6, width: bounds.width - 26, height: 16), withAttributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: NSColor.labelColor, .paragraphStyle: style
            ])
        }
        if let dot {
            dot.setFill()
            NSBezierPath(roundedRect: NSRect(x: 2, y: 6, width: 8, height: 8), xRadius: 2, yRadius: 2).fill()
        }
    }
}
