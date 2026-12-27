import AppKit

/// Only the menu bar instantiates this subclass. Popup charts keep PieChartView.
final class MenuPieView: PieChartView {
    var styleOption: MenubarStyle?
    private var latest: [ColorValue] = []

    override func setSegments(_ segments: [ColorValue]) {
        if styleOption != nil { latest = segments }
        if styleOption?.enabled == true {
            if (superview as? WidgetWrapper)?.menuDisplay?.deferDisplay(self) == true { return }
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
        for segment in latest where segment.value.isFinite && segment.value > 0 {
            end = max(-270, end - CGFloat(segment.value) * 360)
            arcs.append((end, segment.color ?? .labelColor))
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
}
