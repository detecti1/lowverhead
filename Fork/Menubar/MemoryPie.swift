import AppKit

/// Only the menu bar instantiates this subclass. Popup charts keep PieChartView.
final class MenuPieView: PieChartView {
    var styleOption: MenubarStyle?
    private var latest: [ColorValue] = []

    override func setSegments(_ segments: [ColorValue]) {
        if styleOption != nil { latest = segments }
        if styleOption?.enabled == true {
            needsDisplay = true
        } else {
            super.setSegments(segments)
        }
    }

    func styleChanged() {
        setSegments(latest)
        needsDisplay = true
    }

    override func draw(_ rect: NSRect) {
        guard styleOption?.enabled == true else {
            super.draw(rect)
            return
        }
        MenuDrawing.outline(NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5)))
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let outer = min(bounds.width, bounds.height) / 2 - 2
        let thickness = outer - 1
        guard thickness > 0 else { return }

        // Draw cumulative arcs back to front to avoid seams between adjacent sectors.
        var end: CGFloat = 90
        var arcs: [(CGFloat, NSColor)] = []
        for (index, segment) in latest.enumerated() where segment.value.isFinite && segment.value > 0 {
            end = max(-270, end - CGFloat(segment.value) * 360)
            arcs.append((end, color(index, segment.color)))
            if end == -270 { break }
        }
        for (angle, tint) in arcs.reversed() {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: outer - thickness / 2, startAngle: 90, endAngle: angle, clockwise: true)
            arc.lineWidth = thickness
            tint.setStroke()
            arc.stroke()
        }
    }

    // RAM supplies app, wired and compressed in that order. Preserve custom and monochrome colors.
    private func color(_ index: Int, _ supplied: NSColor?) -> NSColor {
        switch index {
        case 0 where supplied == NSColor.systemBlue: return MenuDrawing.blue
        case 1 where supplied == NSColor.systemOrange: return MenuDrawing.pink
        case 2 where supplied == NSColor.systemPink: return MenuDrawing.yellow
        default: return supplied ?? .labelColor
        }
    }
}
