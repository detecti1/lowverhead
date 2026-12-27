import AppKit

extension MenuDrawing {
    /// Retain the upstream width budget for per-core charts on many-core machines.
    static func bars(_ columns: [[ColorValue]], in frame: NSRect, color: SColor) -> CGFloat {
        let count = CGFloat(columns.count)
        let gap: CGFloat = count <= 3 ? 5 : 1
        let width = count <= 3 ? 9 : (frame.width - (count - 1) * gap) / count
        let inset: CGFloat = width >= 7 ? 2 : 1
        let grouped = (2...3).contains(columns.count) && color == .systemAccent
        for (index, column) in columns.enumerated() {
            let x = frame.minX + CGFloat(index) * (width + gap)
            let rect = NSRect(x: x, y: frame.minY, width: width, height: frame.height)
            let track = width >= 4 ? rect.insetBy(dx: inset, dy: inset) : rect
            if width >= 4 {
                let radius = min(2.5, (width - 1) / 2)
                outline(NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius))
            }
            var y = track.minY
            for part in column where part.value.isFinite && part.value > 0 {
                let height = min(track.maxY - y, max(1, track.height * CGFloat(part.value)))
                guard height > 0 else { break }
                let fill: NSColor
                if let explicit = part.color {
                    fill = explicit
                } else if grouped {
                    fill = index == 0 ? pink : index == 1 ? blue : yellow
                } else if color == .utilization {
                    fill = part.value.usageColor(zones: (0.6, 0.8))
                } else if color == .monochrome {
                    fill = .labelColor
                } else {
                    fill = color.additional as? NSColor ?? .controlAccentColor
                }
                fill.setFill()
                let segment = NSRect(x: track.minX, y: y, width: track.width, height: height)
                let radius: CGFloat = column.count == 1 ? 1 : 0
                NSBezierPath(roundedRect: segment, xRadius: radius, yRadius: radius).fill()
                y += height
            }
        }
        return count * width + (count - 1) * gap
    }
}
