import AppKit
import Kit

/// Construct controls only on open or after a layout change. Samples update the
/// existing fields, so a reading crossing a digit boundary cannot move any row.
final class SensorPanel: Section {
    let layout: SensorLayout
    private let histories: [String: LineChartData]
    private var snapshot: SensorSnapshot
    private let fanFormat: FanValue
    private var updates: [(SensorSnapshot) -> Void] = []
    private var charts: [SensorChart] = []
    private var selected: String?
    private var dense = Store.shared.bool(key: "Sensors_popup_numbers", defaultValue: false)
    private var showPower = Store.shared.bool(key: "Sensors_popup_power", defaultValue: false)
    private var showElectrical = Store.shared.bool(key: "Sensors_popup_electrical", defaultValue: false)
    private var y: CGFloat = 0
    private weak var legend: TemperatureLegend?
    private weak var hovered: SensorButton?
    var onResize: (() -> Void)?

    init(sensors: [Sensor_p], readings: [Sensor_p], histories: [String: LineChartData], format: FanValue) {
        layout = SensorLayout(sensors)
        snapshot = SensorSnapshot(readings)
        self.histories = histories
        fanFormat = format
        super.init(1)
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var unit: UnitTemperature { snapshot.unit }

    func update(_ values: [Sensor_p]) {
        snapshot = SensorSnapshot(values)
        refresh()
    }

    private func refresh() {
        for update in updates { update(snapshot) }
        for chart in charts { chart.refresh(snapshot) }
        updateLegend()
    }

    private func build(focus: String? = nil) {
        // Removing the old controls also removes the first responder. Restore
        // keyboard navigation without turning a click into persistent focus.
        let event = NSApp.currentEvent?.type
        let mouse = event == .leftMouseDown || event == .leftMouseUp
        let restoreFocus = !mouse && (window?.firstResponder as? NSControl)?.superview === self
        hovered = nil
        updates.removeAll(keepingCapacity: true)
        charts.removeAll(keepingCapacity: true)
        subviews.forEach { $0.removeFromSuperview() }
        y = 0
        if !layout.metrics.isEmpty { overview() }
        if !layout.fans.isEmpty || layout.fastest != nil { fans() }
        if !layout.groups.isEmpty { chips() }
        if !layout.temperatures.isEmpty {
            section()
            heading(localizedString("Sensor other temperatures"))
            pairs(layout.temperatures)
            y += 6
        }
        if layout.systemPower != nil || !layout.power.isEmpty || !layout.extra.isEmpty { power() }
        if !layout.electrical.isEmpty {
            section()
            disclosure("electrical", title: localizedString("Sensor electrical"), expanded: showElectrical,
                       count: layout.electrical.count)
            if showElectrical { pairs(layout.electrical) }
            y += 5
        }
        if y == 0 {
            _ = label(localizedString("Sensor empty"), x: 5, y: 15, width: panelWidth - 10,
                      align: .center, color: .secondaryLabelColor)
            y = 46
        }
        refresh()
        if setHeight(y) { onResize?() }
        if let focus, let window, let control = subviews.first(where: { $0.identifier?.rawValue == focus }) {
            // Keep Esc and arrow navigation available while a history is open.
            if restoreFocus || (mouse && (control as? SensorButton)?.selected == true) {
                window.makeFirstResponder(control)
            } else if mouse, let button = control as? SensorButton {
                button.resetHoverAfterClick()
            }
        }
    }

    private func section() {
        if y != 0 {
            let line = NSBox(frame: NSRect(x: 3, y: y, width: panelWidth - 6, height: 1))
            line.boxType = .separator
            addSubview(line)
        }
        y += 5
    }

    private func heading(_ title: String) {
        _ = label(title, x: 5, y: y + 5, width: panelWidth - 10, font: headingFont)
        y += 26
    }

    private func button(_ key: String, _ frame: NSRect) -> SensorButton {
        let control = SensorButton(frame: frame)
        control.identifier = NSUserInterfaceItemIdentifier(key)
        control.target = self
        control.action = #selector(toggleReading)
        control.selected = selected == key
        control.setAccessibilityLabel(layout.names[key] ?? key)
        addSubview(control)
        return control
    }

    @objc private func toggleReading(_ sender: SensorButton) {
        guard let key = sender.identifier?.rawValue else { return }
        selected = selected == key ? nil : key
        build(focus: key)
        if let selected, let detail = subviews.first(where: { $0.identifier?.rawValue == "history" }),
           let item = subviews.first(where: { $0.identifier?.rawValue == selected }) {
            scrollToVisible(item.frame.union(detail.frame))
        }
    }

    override func cancelOperation(_ sender: Any?) {
        guard let key = selected else { super.cancelOperation(sender); return }
        selected = nil
        build(focus: key)
    }

    private func detail(_ keys: [String]) {
        guard let key = selected, keys.contains(key), let history = histories[key],
              let sensor = snapshot.readings[key] else { return }
        let name = layout.names[key] ?? key
        y += 3
        let backing = NSBox(frame: NSRect(x: 1, y: y, width: panelWidth - 2, height: 90))
        backing.identifier = NSUserInterfaceItemIdentifier("history")
        backing.boxType = .custom
        backing.cornerRadius = 6
        backing.borderWidth = 0
        backing.fillColor = NSColor.labelColor.withAlphaComponent(0.04)
        addSubview(backing)
        let title = label(name, x: 9, y: y + 5, width: 153, font: .systemFont(ofSize: 11, weight: .medium))
        title.toolTip = "\(sensor.name) · \(key)"
        let value = label("", x: 162, y: y + 5, width: 84, align: .right)
        updates.append { value.setReading($0.text(key), size: 11, weight: .medium) }
        let close = button(key, NSRect(x: 251, y: y, width: 25, height: 24))
        close.identifier = NSUserInterfaceItemIdentifier("close-history")
        close.action = #selector(closeHistory)
        close.selected = false
        close.setAccessibilityLabel(localizedString("Close"))
        close.icon("xmark", frame: NSRect(x: 7, y: 6, width: 12, height: 12))
        let temperatureColor = sensor.group == .GPU ? SensorChart.gpu : SensorChart.cpu
        let color = sensor.type == .temperature ? temperatureColor : SensorChart.power
        let trace = SensorChart.Trace(key: key, title: name, color: color, history: history)
        addChart(NSRect(x: 8, y: y + 23, width: panelWidth - 16, height: 61), traces: [trace], type: sensor.type)
        y += 93
    }

    @objc private func closeHistory() { cancelOperation(nil) }

    private func addChart(_ frame: NSRect, traces: [SensorChart.Trace], type: SensorType, spark: Bool = false) {
        let chart = SensorChart(frame: frame, traces: traces, type: type, spark: spark)
        addSubview(chart)
        charts.append(chart)
    }

    private func overview() {
        let traces = layout.metrics.compactMap { metric -> SensorChart.Trace? in
            guard let history = histories[metric.average] else { return nil }
            return .init(key: metric.average, title: metric.chip, color: metric.chip == "CPU" ? SensorChart.cpu : SensorChart.gpu,
                         history: history)
        }
        let width: CGFloat = layout.metrics.count == 2 ? 130 : panelWidth - 10
        for (index, metric) in layout.metrics.enumerated() {
            let x = CGFloat(index) * 140 + 5
            if index != 0 {
                let divider = NSBox(frame: NSRect(x: x - 5, y: 6, width: 1, height: 42))
                divider.boxType = .separator
                addSubview(divider)
            }
            let average = button(metric.average, NSRect(x: x, y: 0, width: width, height: 55))
            average.dot = metric.chip == "CPU" ? SensorChart.cpu : SensorChart.gpu
            _ = average.label(layout.names[metric.average] ?? metric.chip, x: 12, y: 3, width: width - 79,
                              font: .systemFont(ofSize: 11, weight: .semibold))
            let value = average.label("", x: 1, y: 17, width: width - 2, height: 36)
            updates.append { snapshot in
                let text = snapshot.temperature(snapshot.readings[metric.average]?.panelValue, suffix: "")
                let reading = NSMutableAttributedString(string: text, attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 27, weight: .semibold)
                ])
                if text != "—" {
                    reading.append(NSAttributedString(string: snapshot.unit.symbol, attributes: [
                        .font: NSFont.systemFont(ofSize: 16, weight: .medium)
                    ]))
                }
                value.attributedStringValue = reading
                average.reading(snapshot.text(metric.average))
            }
            if let key = metric.hottest {
                let peak = button(key, NSRect(x: x + width - 67, y: 0, width: 67, height: 19))
                let high = peak.label("", x: 0, y: 3, width: 67, align: .right, color: .secondaryLabelColor)
                updates.append { snapshot in
                    let degrees = snapshot.temperature(snapshot.readings[key]?.panelValue)
                    high.setReading(localizedString("Sensor high value", degrees), size: 10)
                    peak.reading(snapshot.text(key))
                }
            }
        }
        y += 55
        addChart(NSRect(x: 0, y: y, width: panelWidth, height: 79), traces: traces, type: .temperature)
        y += 79
        detail(layout.metrics.flatMap { [$0.average, $0.hottest].compactMap { $0 } })
    }

    private func chips() {
        section()
        let control = NSSegmentedControl(labels: [localizedString("Sensor distribution"), localizedString("Sensor numbers")],
                                         trackingMode: .selectOne, target: self, action: #selector(changeChipDisplay))
        control.controlSize = .small
        control.segmentStyle = .rounded
        control.selectedSegment = dense ? 1 : 0
        control.identifier = NSUserInterfaceItemIdentifier("distribution-mode")
        control.setAccessibilityLabel(localizedString("Sensor chip temperatures"))
        control.sizeToFit()
        let width = min(150, max(88, control.frame.width))
        control.frame = NSRect(x: panelWidth - width - 4, y: y + 2, width: width, height: 22)
        addSubview(control)
        _ = label(localizedString("Sensor chip temperatures"), x: 5, y: y + 5, width: control.frame.minX - 9, font: headingFont)
        y += 26
        let legend = TemperatureLegend(frame: NSRect(x: 5, y: y, width: panelWidth - 10, height: 22))
        addSubview(legend)
        self.legend = legend
        y += 22
        for (group, probes) in layout.groups {
            let keys = probes.map(\.key)
            _ = label(group.title, x: 5, y: y + 4, width: dense ? 145 : 44, font: .systemFont(ofSize: 12, weight: .medium))
            let width: CGFloat = dense ? 105 : 50
            let peak = label("", x: panelWidth - width - 5, y: y + 4, width: width, align: .right)
            let numbers = dense
            updates.append { snapshot in
                let maxValue = keys.compactMap { snapshot.readings[$0]?.panelValue }.max()
                let text = snapshot.temperature(maxValue)
                peak.setReading(numbers ? localizedString("Sensor high value", text) : text, size: 12, weight: .medium)
            }
            if dense { y += 22 }
            let count = dense ? 4 : probes.count
            let step = (dense ? panelWidth - 7 : panelWidth - 106) / CGFloat(count)
            for (i, probe) in probes.enumerated() {
                let column = CGFloat(i % count)
                let x = (dense ? 5 : 51) + (column * step).rounded()
                let width = ((column + 1) * step).rounded() - (column * step).rounded()
                let frame = NSRect(x: x, y: y + CGFloat(i / count) * 26, width: width, height: 26)
                let cell = button(probe.key, frame)
                cell.probe = probe.number
                cell.numbers = dense
                cell.onHover = { [weak self] button in
                    self?.hovered = button
                    self?.updateLegend()
                }
                updates.append { snapshot in
                    let value = snapshot.readings[probe.key]?.panelValue
                    cell.heat = value
                    cell.value = snapshot.temperature(value, suffix: "")
                    cell.reading(snapshot.text(probe.key))
                }
            }
            y += 26 * CGFloat((probes.count + count - 1) / count)
            detail(keys)
        }
        y += 6
    }

    @objc private func changeChipDisplay(_ sender: NSSegmentedControl) {
        dense = sender.selectedSegment == 1
        Store.shared.set(key: "Sensors_popup_numbers", value: dense)
        build(focus: "distribution-mode")
    }

    private func updateLegend() {
        guard let legend else { return }
        let key = hovered?.identifier?.rawValue
        legend.update(name: key.flatMap { layout.names[$0] }, value: key.map(snapshot.text), unit: snapshot.unit, dense: dense)
    }

    private func fans() {
        section()
        let visible = layout.fans.isEmpty ? [layout.fastest].compactMap { $0 } : layout.fans
        let icon = NSImageView(frame: NSRect(x: 5, y: y + 6, width: 16, height: 16))
        icon.image = NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: nil)
        icon.contentTintColor = .secondaryLabelColor
        addSubview(icon)
        let heading = label(localizedString("Fans"), x: 26, y: y + 6, width: 40, font: headingFont)
        if let fastest = layout.fastest {
            updates.append { snapshot in
                guard let fan = snapshot.readings[fastest.key] as? Fan else { return }
                let text = localizedString("Sensor fastest") + " · " + Self.fanText(fan)
                icon.toolTip = text
                heading.toolTip = text
                heading.setAccessibilityValue(text)
            }
        }
        let format = fanFormat
        for (i, fan) in visible.enumerated() {
            let x: CGFloat = 69 + CGFloat(i % 2) * 110
            let top = y + CGFloat(i / 2) * 28
            let width: CGFloat = visible.count == 1 ? 206 : 96
            let name: String
            switch fan.name {
            case localizedString("Left fan"), "Left", "Left fan": name = localizedString("Sensor left")
            case localizedString("Right fan"), "Right", "Right fan": name = localizedString("Sensor right")
            default: name = fan.isComputed ? localizedString("Sensor fastest") : fan.name
            }
            let caption = label(name, x: x, y: top + 6, width: width - (format == .rpm ? 60 : 48))
            let track = FanTrack(frame: NSRect(x: x + caption.intrinsicContentSize.width + 5, y: top + 12,
                                               width: max(0, width - caption.intrinsicContentSize.width - 40), height: 5))
            addSubview(track)
            let reading = label("", x: x + width - 61, y: top + 6, width: 61, align: .right)
            reading.setAccessibilityLabel(fan.isComputed ? name : fan.name)
            updates.append { snapshot in
                let current = snapshot.readings[fan.key] as? Fan
                let percent = format == .percentage && current?.panelValue != nil ? current?.speedPercentage : nil
                let rpm = current.flatMap { $0.panelValue == nil ? nil : $0.formattedValue }
                reading.setReading(percent.map { "\($0)%" } ?? rpm ?? "—", size: 12, weight: .medium)
                track.isHidden = percent == nil
                track.percent = percent ?? 0
                let hint = (fan.isComputed ? name : fan.name) + " · " + (current.map(Self.fanText) ?? "—")
                for view in [caption, reading, track] { view.toolTip = hint }
            }
        }
        y += 28 * CGFloat((visible.count + 1) / 2) + 6
    }

    private static func fanText(_ fan: Fan) -> String {
        guard fan.panelValue != nil else { return "—" }
        return fan.formattedValue + (fan.speedPercentage.map { " · \($0)%" } ?? "")
    }

    private func power() {
        section()
        let foldable = !layout.extra.isEmpty && (layout.systemPower != nil || !layout.power.isEmpty)
        let title = localizedString("Sensor power and energy")
        if foldable {
            disclosure("power", title: title, expanded: showPower, count: layout.extra.count)
        } else {
            heading(title)
        }
        if let key = layout.systemPower {
            item(key, x: 1, width: panelWidth - 2, spark: true)
            y += 24
            detail([key])
        }
        pairs(layout.power)
        if !foldable || showPower { pairs(layout.extra) }
        y += 6
    }

    private func disclosure(_ id: String, title: String, expanded: Bool, count: Int) {
        let control = button(id, NSRect(x: 1, y: y, width: panelWidth - 2, height: 26))
        control.action = #selector(toggleGroup)
        control.setAccessibilityLabel(title)
        control.setAccessibilityExpanded(expanded)
        let field = control.label(title, x: 4, y: 5, width: 175, font: headingFont)
        control.icon(expanded ? "chevron.down" : "chevron.right",
                     frame: NSRect(x: min(field.intrinsicContentSize.width, 175) + 7, y: 7, width: 11, height: 12))
        if !expanded {
            let key = id == "power" ? "Sensor more items" : "Sensor items"
            _ = control.label(localizedString(key, String(count)), x: 198, y: 6, width: 75,
                              font: .monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                              align: .right, color: .secondaryLabelColor)
        }
        y += 26
    }

    @objc private func toggleGroup(_ sender: SensorButton) {
        guard let id = sender.identifier?.rawValue else { return }
        if id == "power" {
            showPower.toggle()
            Store.shared.set(key: "Sensors_popup_power", value: showPower)
            if let selected, layout.extra.contains(selected) { self.selected = nil }
        } else {
            showElectrical.toggle()
            Store.shared.set(key: "Sensors_popup_electrical", value: showElectrical)
            if let selected, layout.electrical.contains(selected) { self.selected = nil }
        }
        build(focus: id)
    }

    private func pairs(_ keys: [String]) {
        for i in stride(from: 0, to: keys.count, by: 2) {
            let row = Array(keys[i..<min(i + 2, keys.count)])
            for (column, key) in row.enumerated() {
                item(key, x: column == 0 ? 1 : 145, width: row.count == 1 ? panelWidth - 2 : 134)
            }
            y += 24
            detail(row)
        }
    }

    private func item(_ key: String, x: CGFloat, width: CGFloat, spark: Bool = false) {
        let control = button(key, NSRect(x: x, y: y, width: width, height: 24))
        let name = layout.names[key] ?? key
        let valueWidth: CGFloat = width > 140 ? 85 : 63
        _ = control.label(name, x: 4, y: 4, width: width - valueWidth - 9 - (spark ? 94 : 0))
        let reading = control.label("", x: width - valueWidth - 4, y: 4, width: valueWidth, align: .right)
        updates.append { snapshot in
            let text = snapshot.text(key)
            reading.setReading(text, size: 12, weight: .medium)
            control.reading(text)
        }
        if spark, let history = histories[key] {
            let trace = SensorChart.Trace(key: key, title: name, color: SensorChart.power, history: history)
            addChart(NSRect(x: 111, y: y + 2, width: 87, height: 20), traces: [trace], type: .power, spark: true)
        }
    }
}
