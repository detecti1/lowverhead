//
//  PopupRows.swift
//  CPU and Net
//
//  Created by Serhiy Mytrovtsiy on 24/05/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

// MARK: - Fixed-width popup rows

let panelWidth = Constants.Popup.width
let headingFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

extension NSView {
    func label(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat = 18,
               font: NSFont = .systemFont(ofSize: 12), align: NSTextAlignment = .natural,
               color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = font
        field.textColor = color
        field.alignment = align
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        field.frame = NSRect(x: x, y: y, width: width, height: height)
        field.fitCaption()
        addSubview(field)
        return field
    }
}

extension NSTextField {
    func fitCaption() {
        guard let font else { return }
        var size = font.pointSize
        while intrinsicContentSize.width + 3 > bounds.width && size > 9 {
            size -= 0.5
            self.font = NSFontManager.shared.convert(font, toSize: size)
        }
        if intrinsicContentSize.width + 3 > bounds.width { toolTip = stringValue }
    }

    func setReading(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular) {
        guard stringValue != text else { return }
        stringValue = text
        var points = size
        font = .monospacedDigitSystemFont(ofSize: points, weight: weight)
        while intrinsicContentSize.width + 3 > bounds.width && points > 9 {
            points -= 1
            font = .monospacedDigitSystemFont(ofSize: points, weight: weight)
        }
        toolTip = intrinsicContentSize.width + 3 > bounds.width ? text : nil
    }
}

class Section: NSView {
    override var isFlipped: Bool { true }
    private lazy var height = heightAnchor.constraint(equalToConstant: frame.height)

    init(_ size: CGFloat, separator: Bool = false) {
        super.init(frame: NSRect(x: 0, y: 0, width: panelWidth, height: size))
        height.isActive = true
        if separator {
            let line = NSBox(frame: NSRect(x: 3, y: 0, width: panelWidth - 6, height: 1))
            line.boxType = .separator
            addSubview(line)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setHeight(_ size: CGFloat) -> Bool {
        guard height.constant != size else { return false }
        height.constant = size
        isHidden = size == 0
        return true
    }
}

// MARK: - Process ranking

final class ProcessRanking: Section {
    struct Column {
        let title: String
        let color: NSColor
        let hint: String?

        init(_ title: String, color: NSColor, hint: String? = nil) {
            self.title = title
            self.color = color
            self.hint = hint
        }
    }

    private static let column: CGFloat = 74
    private static let top: CGFloat = 32
    private static let rowHeight: CGFloat = 24
    private let columns: [Column]
    private(set) var headers: [NSTextField] = []
    private var message: NSTextField!
    private var rows: [Row] = []
    private var placeholderCount = 0 {
        didSet {
            guard oldValue != placeholderCount else { return }
            setAccessibilityLabel(placeholderCount > 0 ? localizedString("Sampling…") : nil)
            needsDisplay = true
        }
    }

    init(columns: [Column]) {
        self.columns = columns
        super.init(0, separator: true)
        isHidden = true
        let split = panelWidth - 7 - CGFloat(columns.count) * Self.column
        let titleWidth = columns.count == 1 ? panelWidth - 127 : split - 5
        _ = label(localizedString("Top processes"), x: 5, y: 9, width: titleWidth, font: headingFont)
        for (i, column) in columns.enumerated() {
            let single = columns.count == 1
            let width = single ? 115 : Self.column
            let edge = split + CGFloat(i + 1) * Self.column
            let header = label(column.title, x: edge - width, y: 9, width: width,
                               font: single ? .monospacedDigitSystemFont(ofSize: 11, weight: .regular) : headingFont,
                               align: .right, color: column.color)
            if let hint = column.hint { header.toolTip = hint }
            headers.append(header)
        }
        message = label("", x: 4, y: Self.top + 4, width: panelWidth - 8, align: .center, color: .secondaryLabelColor)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update<P: Process_p>(_ list: [P], limit: Int, message result: String?, values: (P) -> [String]) -> Bool {
        let count = min(list.count, max(0, limit))
        while rows.count > count { rows.removeLast().removeFromSuperview() }
        guard limit > 0 else { return setHeight(0) }
        let bodyHeight = CGFloat(limit) * Self.rowHeight
        if count == 0, let text = result {
            message.stringValue = text
            message.frame.origin.y = Self.top + (bodyHeight - message.frame.height) / 2
            message.isHidden = false
        } else {
            message.isHidden = true
        }
        placeholderCount = count == 0 && message.isHidden ? limit : 0
        for i in 0..<count {
            if i == rows.count {
                let row = Row(index: i, columns: columns)
                rows.append(row)
                addSubview(row)
            }
            rows[i].update(list[i], values: values(list[i]))
        }
        return setHeight(Self.top + bodyHeight + 7)
    }

    // Draw one quiet placeholder per slot without exposing fake processes to VoiceOver.
    override func draw(_ dirtyRect: NSRect) {
        guard placeholderCount > 0 else { return }
        let widths: [CGFloat] = [62, 80, 44, 72, 52, 64, 47, 84]
        for i in 0..<placeholderCount {
            let y = Self.top + CGFloat(i) * Self.rowHeight
            NSColor.labelColor.withAlphaComponent(0.09).setFill()
            NSBezierPath(roundedRect: NSRect(x: 6, y: y + 4, width: 16, height: 16), xRadius: 4, yRadius: 4).fill()
            let bar = NSRect(x: 29, y: y + 9, width: widths[i % widths.count], height: 7)
            NSBezierPath(roundedRect: bar, xRadius: 3.5, yRadius: 3.5).fill()
            NSColor.tertiaryLabelColor.setFill()
            for index in columns.indices {
                let edge = panelWidth - 7 - CGFloat(index) * Self.column
                NSRect(x: edge - 12, y: y + 12, width: 10, height: 1).fill()
            }
        }
    }

    private final class Row: NSView {
        private let icon = NSImageView()
        private var name: NSTextField!
        private var readings: [NSTextField] = []
        private var pid: Int?
        private let shaded: Bool

        init(index: Int, columns: [Column]) {
            shaded = index.isMultiple(of: 2)
            super.init(frame: NSRect(x: 0, y: top + CGFloat(index) * rowHeight, width: panelWidth, height: rowHeight))
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.frame = NSRect(x: 6, y: 4, width: 16, height: 16)
            addSubview(icon)
            let split = panelWidth - 7 - CGFloat(columns.count) * column
            name = label("", x: 27, y: 3, width: split - 27)
            for (i, item) in columns.enumerated() {
                let reading = label("", x: split + CGFloat(i) * column, y: 3, width: column, align: .right)
                reading.setAccessibilityLabel(item.title)
                readings.append(reading)
            }
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited], owner: self))
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        private var hovered = false
        override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
        override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

        override func draw(_ dirtyRect: NSRect) {
            guard hovered || shaded else { return }
            NSColor.labelColor.withAlphaComponent(hovered ? 0.09 : 0.04).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 0), xRadius: 5, yRadius: 5).fill()
        }

        func update(_ process: Process_p, values: [String]) {
            if pid != process.pid || name.stringValue != process.name {
                icon.image = process.icon
                name.stringValue = process.name
                pid = process.pid
                toolTip = "\(process.name) (PID: \(process.pid))"
            }
            for (field, value) in zip(readings, values) {
                field.setReading(value, size: readings.count == 1 ? 12 : 11, weight: readings.count == 1 ? .medium : .regular)
            }
        }
    }
}
