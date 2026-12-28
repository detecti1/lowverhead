//
//  MemoryPopup.swift
//  Memory
//
//  Created by Serhiy Mytrovtsiy on 18/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

internal class Popup: PopupWrapper {
    private let chartHistory = LineChartData(capacity: 180)

    private let processHeight: CGFloat = 22
    private let pressureHistory = LineChartData(capacity: 180)
    private let activityHistory = NetworkChartData(capacity: 180)
    private var previous: SwapSample?
    private var rates: SwapSample.Rates?
    private var summary: MemorySummary?
    private var chart: LineChartView?
    private var activity: NetworkChartView?
    private var historyPicker: NSSegmentedControl?
    private var expanded: Bool { Store.shared.bool(key: "RAM_historyExpanded", defaultValue: false) }
    private var sliderView: NSView?
    private let processesCache = PopupCache<[TopProcess]>()

    private let loadCache = PopupCache<RAM_Usage>()

    private var processes: ProcessesView? = nil
    private var processesView: NSView? = nil

    private var numberOfProcesses: Int {
        Store.shared.int(key: "\(self.title)_processes", defaultValue: 8)
    }
    private var processesHeight: CGFloat {
        numberOfProcesses == 0 ? 0 : 44 + (processHeight + 2) * CGFloat(numberOfProcesses)
    }

    private var lineChartHistory: Int = 180
    private var lineChartScale: Scale = .none
    private var lineChartFixedScale: Double = 1
    private var chartPrefSection: PreferencesSection? = nil

    private var appColorState: SColor = MetricPalette.appMemory
    private var appColor: NSColor { self.appColorState.additional as? NSColor ?? NSColor.systemRed }
    private var wiredColorState: SColor = MetricPalette.wired
    private var wiredColor: NSColor { self.wiredColorState.additional as? NSColor ?? NSColor.systemBlue }
    private var compressedColorState: SColor = MetricPalette.compressed
    private var compressedColor: NSColor { self.compressedColorState.additional as? NSColor ?? NSColor.lightGray }
    private var freeColorState: SColor = .lightGray
    private var freeColor: NSColor { self.freeColorState.additional as? NSColor ?? NSColor.systemBlue }
    private var chartColorState: SColor = MetricPalette.history
    private var chartColor: NSColor { self.chartColorState.additional as? NSColor ?? NSColor.systemBlue }

    public init(_ module: ModuleType) {
        super.init(module, frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: 0))

        self.orientation = .vertical
        self.distribution = .fill
        self.spacing = 0

        self.appColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_appColor", defaultValue: self.appColorState.key))
        self.wiredColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_wiredColor", defaultValue: self.wiredColorState.key))
        self.compressedColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_compressedColor", defaultValue: self.compressedColorState.key))
        self.freeColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_freeColor", defaultValue: self.freeColorState.key))
        self.chartColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_chartColor", defaultValue: self.chartColorState.key))
        self.lineChartHistory = Store.shared.int(key: "\(self.title)_lineChartHistory", defaultValue: self.lineChartHistory)
        resizeHistory(lineChartHistory)
        self.lineChartScale = Scale.fromString(Store.shared.string(key: "\(self.title)_lineChartScale", defaultValue: self.lineChartScale.key))
        self.lineChartFixedScale = Double(Store.shared.int(key: "\(self.title)_lineChartFixedScale", defaultValue: 100)) / 100
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func loadContent() {
        let summary = MemorySummary(width: frame.width, history: pressureHistory, color: chartColor)
        self.summary = summary
        addSection(summary)
        addSection(initProcesses())
        addSection(makeHistoryHeader())
        updateHistory()
    }

    public override func unloadContent() {
        summary = nil
        processes = nil
        processesView = nil
        historyPicker = nil
        chart = nil
        activity = nil
    }

    public override func appear() {
        replay(processesCache, render: renderProcesses)
        replay(loadCache, render: renderLoad)
    }

    private func resizeHistory(_ count: Int) {
        chartHistory.resize(count)
        pressureHistory.resize(count)
        activityHistory.resize(count)
    }

    private func makeHistoryHeader() -> NSView {
        let row = NSView(frame: NSRect(x: 0, y: 0, width: frame.width, height: 34))
        row.heightAnchor.constraint(equalToConstant: 34).isActive = true
        let button = NSButton(title: localizedString("History"), target: self, action: #selector(toggleHistory))
        button.isBordered = false
        button.setButtonType(.pushOnPushOff)
        button.contentTintColor = .secondaryLabelColor
        button.imagePosition = .imageLeading
        button.imageScaling = .scaleProportionallyDown
        button.alignment = .left
        button.font = .systemFont(ofSize: 12, weight: .medium)
        updateDisclosure(button)
        button.state = expanded ? .on : .off
        button.frame = NSRect(x: 11, y: 5, width: 92, height: 24)
        row.addSubview(button)

        // Keep the saved menu IDs independent of the order of the segments.
        let metrics = [
            (id: 1, label: localizedString("RAM history usage"), help: localizedString("Memory usage")),
            (id: 0, label: localizedString("RAM history pressure"), help: localizedString("Memory pressure")),
            (id: 2, label: localizedString("RAM history swap"), help: localizedString("Swap activity"))
        ]
        let picker = NSSegmentedControl(labels: metrics.map(\.label), trackingMode: .selectOne,
                                        target: self, action: #selector(selectHistory))
        picker.controlSize = .small
        picker.frame = NSRect(x: 106, y: 6, width: frame.width - 116, height: 22)
        picker.setAccessibilityLabel(button.title)
        for (index, metric) in metrics.enumerated() {
            picker.setTag(metric.id, forSegment: index)
            picker.setToolTip(metric.help, forSegment: index)
        }
        let saved = Store.shared.int(key: "RAM_historyMetric", defaultValue: 0)
        if !picker.selectSegment(withTag: saved) { picker.selectSegment(withTag: 0) }
        row.addSubview(picker)
        historyPicker = picker
        return row
    }

    private func updateDisclosure(_ button: NSButton) {
        let symbol = expanded ? "chevron.down" : "chevron.right"
        let chevron = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        // NSButton offsets its title by the image width. Center both glyphs in the same slot.
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            guard let chevron else { return false }
            let origin = NSPoint(x: rect.midX - chevron.size.width / 2, y: rect.midY - chevron.size.height / 2)
            chevron.draw(in: NSRect(origin: origin, size: chevron.size))
            return true
        }
        image.isTemplate = true
        button.image = image
        button.setAccessibilityExpanded(expanded)
    }

    @objc private func toggleHistory(_ sender: NSButton) {
        Store.shared.set(key: "RAM_historyExpanded", value: sender.state == .on)
        updateDisclosure(sender)
        updateHistory()
    }

    @objc private func selectHistory(_ sender: NSSegmentedControl) {
        Store.shared.set(key: "RAM_historyMetric", value: sender.tag(forSegment: sender.selectedSegment))
        updateHistory()
    }

    private func updateHistory() {
        chart?.removeFromSuperview()
        activity?.removeFromSuperview()
        chart = nil
        activity = nil
        historyPicker?.isHidden = !expanded
        defer { resizeToFitContent() }
        guard expanded, let picker = historyPicker else { return }
        let rect = NSRect(x: 0, y: 0, width: frame.width, height: 90)
        let detail: NSView
        let metric = picker.tag(forSegment: picker.selectedSegment)
        if metric == 2 {
            let view = NetworkChartView(frame: rect, num: lineChartHistory,
                                        outColor: MetricPalette.upload.additional as? NSColor ?? .systemPink,
                                        inColor: MetricPalette.download.additional as? NSColor ?? .systemBlue,
                                        scale: .linear, history: activityHistory)
            view.toolTip = localizedString("Swap out ↑ / Swap in ↓")
            activity = view
            detail = view
        } else {
            let history = metric == 0 ? pressureHistory : chartHistory
            let view = LineChartView(frame: rect, color: chartColor, scale: lineChartScale,
                                     fixedScale: lineChartFixedScale, history: history)
            chart = view
            detail = view
        }
        detail.heightAnchor.constraint(equalToConstant: rect.height).isActive = true
        addSection(detail)
    }

    public func loadCallback(_ value: RAM_Usage, cached: Bool = false) {
        // A saved snapshot can populate the summary but has no live sample time.
        if cached {
            apply(value, to: loadCache, render: renderLoad)
            return
        }
        loadCallback(value, uptime: ProcessInfo.processInfo.systemUptime)
    }

    func loadCallback(_ value: RAM_Usage, uptime: TimeInterval) {
        let date = Date()
        let sample = SwapSample(input: value.swapins, output: value.swapouts, time: uptime)
        DispatchQueue.main.async {
            self.rates = sample.rates(since: self.previous, pageSize: Double(vm_page_size))
            self.previous = sample
            if let rates = self.rates {
                self.activityHistory.append(upload: rates.output, download: rates.input, at: date)
            }
            if let pressure = value.pressure.percentage {
                self.pressureHistory.append(DoubleValue(Double(pressure) / 100, at: date))
            }
            if value.total > 0 { self.chartHistory.append(DoubleValue(value.usage, at: date)) }
            guard self.contentLoaded else {
                self.loadCache.value = value
                return
            }
            self.loadCache.apply(value, visible: self.window?.isVisible ?? false, render: self.renderLoad)
            self.summary?.trend.historyUpdated()
            self.chart?.historyUpdated()
            self.activity?.historyUpdated()
        }
    }

    private func renderLoad(_ value: RAM_Usage) {
        summary?.render(value, rates: rates, colors: [appColor, wiredColor, compressedColor, freeColor.withAlphaComponent(0.35)])
    }

    private func initProcesses() -> NSView  {
        let view: NSView = NSView(frame: NSRect(x: 0, y: 0, width: self.frame.width, height: self.processesHeight))
        view.heightAnchor.constraint(equalToConstant: view.frame.height).isActive = true
        self.processesView = view
        guard self.numberOfProcesses != 0 else { return view }

        view.addSubview(MemoryGroup(frame: view.bounds.insetBy(dx: 0, dy: 3)))
        let container = ProcessesView(
            frame: view.bounds.insetBy(dx: 10, dy: 11),
            values: [(localizedString("Usage"), nil)],
            n: numberOfProcesses, iconSize: 16
        )
        container.spacing = 2
        processes = container
        view.addSubview(container)
        return view
    }

    public func processCallback(_ list: [TopProcess]) {
        self.apply(list, to: self.processesCache, render: self.renderProcesses)
    }

    private func renderProcesses(_ list: [TopProcess]) {
        self.processes?.showRankingStatus(.RAM)
        if list.count != self.processes?.count { self.processes?.clear() }

        for i in 0..<list.count {
            let process = list[i]
            self.processes?.set(i, process, [Units(bytes: Int64(process.usage)).getReadableMemory(style: .memory)])
        }
    }

    public func numberOfProcessesUpdated() {
        DispatchQueue.main.async(execute: {
            guard self.contentLoaded, (self.processes?.count ?? 0) != self.numberOfProcesses else { return }

            self.processesView?.removeFromSuperview()
            self.processes = nil
            self.addSection(self.initProcesses(), at: 1)
            self.replay(self.processesCache, render: self.renderProcesses)
            self.resizeToFitContent()
        })
    }

    // MARK: - Settings

    public override func settings() -> NSView? {
        let view = SettingsContainerView()

        view.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Keyboard shortcut"), component: KeyboardShartcutView(
                callback: self.setKeyboardShortcut,
                value: self.keyboardShortcut
            ))
        ]))

        view.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("App color"), component: self.colorSelectView(
                action: #selector(self.toggleAppColor),
                items: [MetricPalette.appMemory] + SColor.allColors,
                selected: self.appColorState.key
            )),
            PreferencesRow(localizedString("Wired color"), component: self.colorSelectView(
                action: #selector(self.toggleWiredColor),
                items: [MetricPalette.wired] + SColor.allColors,
                selected: self.wiredColorState.key
            )),
            PreferencesRow(localizedString("Compressed color"), component: self.colorSelectView(
                action: #selector(self.toggleCompressedColor),
                items: [MetricPalette.compressed] + SColor.allColors,
                selected: self.compressedColorState.key
            )),
            PreferencesRow(localizedString("Free color"), component: self.colorSelectView(
                action: #selector(self.toggleFreeColor),
                items: SColor.allColors,
                selected: self.freeColorState.key
            ))
        ]))

        self.sliderView = self.sliderView(
            action: #selector(self.toggleLineChartFixedScale),
            value: Int(self.lineChartFixedScale * 100),
            initialValue: "\(Int(self.lineChartFixedScale * 100)) %"
        )
        self.chartPrefSection = PreferencesSection([
            PreferencesRow(localizedString("Chart color"), component: self.colorSelectView(
                action: #selector(self.toggleChartColor),
                items: [MetricPalette.history] + SColor.allColors,
                selected: self.chartColorState.key
            )),
            PreferencesRow(localizedString("Chart history"), component: self.selectView(
                action: #selector(self.toggleLineChartHistory),
                items: LineChartHistory,
                selected: "\(self.lineChartHistory)"
            )),
            PreferencesRow(localizedString("Main chart scaling"), component: self.selectView(
                action: #selector(self.toggleLineChartScale),
                items: Scale.allCases,
                selected: self.lineChartScale.key
            )),
            PreferencesRow(localizedString("Scale value"), component: self.sliderView!)
        ])
        self.chartPrefSection?.setRowVisibility(3, newState: self.lineChartScale == .fixed)
        view.addArrangedSubview(self.chartPrefSection!)

        return view
    }

    @objc private func toggleAppColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.appColorState = SColor.fromString(key, defaultValue: self.appColorState)
        Store.shared.set(key: "\(self.title)_appColor", value: self.appColorState.key)
        self.replay(self.loadCache, render: self.renderLoad)
    }
    @objc private func toggleWiredColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.wiredColorState = SColor.fromString(key, defaultValue: self.wiredColorState)
        Store.shared.set(key: "\(self.title)_wiredColor", value: self.wiredColorState.key)
        self.replay(self.loadCache, render: self.renderLoad)
    }
    @objc private func toggleCompressedColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.compressedColorState = SColor.fromString(key, defaultValue: self.compressedColorState)
        Store.shared.set(key: "\(self.title)_compressedColor", value: self.compressedColorState.key)
        self.replay(self.loadCache, render: self.renderLoad)
    }
    @objc private func toggleFreeColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.freeColorState = SColor.fromString(key, defaultValue: self.freeColorState)
        Store.shared.set(key: "\(self.title)_freeColor", value: self.freeColorState.key)
        self.replay(self.loadCache, render: self.renderLoad)
    }
    @objc private func toggleChartColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.chartColorState = SColor.fromString(key, defaultValue: self.chartColorState)
        Store.shared.set(key: "\(self.title)_chartColor", value: self.chartColorState.key)
        if let color = self.chartColorState.additional as? NSColor {
            self.chart?.setColor(color)
            self.summary?.trend.setColor(color)
        }
    }
    @objc private func toggleLineChartHistory(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let value = Int(key) else { return }
        self.lineChartHistory = value
        resizeHistory(value)
        Store.shared.set(key: "\(self.title)_lineChartHistory", value: value)
        self.activity?.reinit(value)
        self.chart?.reinit(value)
        self.summary?.trend.reinit(value)
    }
    @objc private func toggleLineChartScale(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String,
              let value = Scale.allCases.first(where: { $0.key == key }) else { return }
        self.chartPrefSection?.setRowVisibility(3, newState: value == .fixed)
        self.lineChartScale = value
        self.chart?.setScale(self.lineChartScale, fixedScale: self.lineChartFixedScale)
        Store.shared.set(key: "\(self.title)_lineChartScale", value: key)
        self.display()
    }
    @objc private func toggleLineChartFixedScale(_ sender: NSSlider) {
        let value = Int(sender.doubleValue)

        if let field = self.sliderView?.subviews.first(where: { $0 is NSTextField }), let view = field as? NSTextField {
            view.stringValue = "\(value) %"
        }

        self.lineChartFixedScale = sender.doubleValue / 100
        self.chart?.setScale(self.lineChartScale, fixedScale: self.lineChartFixedScale)
        Store.shared.set(key: "\(self.title)_lineChartFixedScale", value: value)
    }
}

struct SwapSample {
    struct Rates {
        let input: Double
        let output: Double
    }

    let input: Int64
    let output: Int64
    let time: TimeInterval

    func rates(since previous: Self?, pageSize: Double) -> Rates? {
        guard let previous, time > previous.time, input >= previous.input, output >= previous.output else { return nil }
        let factor = pageSize / (time - previous.time)
        return Rates(input: Double(input - previous.input) * factor, output: Double(output - previous.output) * factor)
    }
}

private final class MemoryGroup: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let path = NSBezierPath(roundedRect: bounds, xRadius: 11, yRadius: 11)
        NSColor.labelColor.withAlphaComponent(dark ? 0.065 : 0.045).setFill()
        path.fill()
    }
}

private final class MemorySummary: NSView {
    override var isFlipped: Bool { true }
    let trend: LineChartView
    private let status = NSTextField(labelWithString: "—")
    private let pressure = NSTextField(labelWithString: "")
    private let swap = NSTextField(labelWithString: "—")
    private let swapOut = NSTextField(labelWithString: "—")
    private let swapIn = NSTextField(labelWithString: "—")
    private let used = NSTextField(labelWithString: "—")
    private let percent = NSTextField(labelWithString: "")
    private let bar = BarChartView(size: 9, horizontal: true, animation: false)
    private var dots: [NSView] = []
    private var amounts: [NSTextField] = []

    init(width: CGFloat, history: LineChartData, color: NSColor) {
        let column = width / 2 - 18
        let right = width / 2 + 8
        trend = LineChartView(frame: NSRect(x: 12, y: 53, width: column - 2, height: 25),
                              color: color, animation: false, history: history)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 202))
        heightAnchor.constraint(equalToConstant: frame.height).isActive = true

        addSubview(MemoryGroup(frame: NSRect(x: 0, y: 0, width: width, height: 88)))
        addSubview(MemoryGroup(frame: NSRect(x: 0, y: 94, width: width, height: 105)))
        let divider = NSBox(frame: NSRect(x: width / 2, y: 13, width: 1, height: 62))
        divider.boxType = .separator
        addSubview(divider)

        func place(_ field: NSTextField, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ font: NSFont,
                   secondary: Bool = false, trailing: Bool = false) {
            field.font = font
            field.frame = NSRect(x: x, y: y, width: w, height: ceil(font.pointSize * 1.5))
            field.textColor = secondary ? .secondaryLabelColor : .labelColor
            field.alignment = trailing ? .right : .left
            field.lineBreakMode = .byTruncatingTail
            addSubview(field)
        }
        let caption = NSFont.systemFont(ofSize: 11, weight: .medium)
        let number = NSFont.monospacedDigitSystemFont(ofSize: 16, weight: .semibold)
        let small = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        place(NSTextField(labelWithString: localizedString("Memory pressure")), 10, 9, column + 4, caption, secondary: true)
        place(NSTextField(labelWithString: "SWAP"), right, 9, column, caption, secondary: true)
        place(pressure, 10, 27, 60, .monospacedDigitSystemFont(ofSize: 18, weight: .semibold))
        place(status, 68, 32, 65, caption, trailing: true)
        trend.setTooltipEnabled(false)
        addSubview(trend)
        place(swap, right, 28, column + 2, number)
        swap.toolTip = localizedString("Swap used / currently allocated")
        for (index, field) in [swapOut, swapIn].enumerated() {
            let x = right + CGFloat(index) * 63
            let arrow = NSTextField(labelWithString: index == 0 ? "↑" : "↓")
            place(arrow, x, 57, 15, .systemFont(ofSize: 12, weight: .semibold))
            arrow.textColor = (index == 0 ? MetricPalette.upload : MetricPalette.download).additional as? NSColor
            place(field, x + 12, 58, 51, small, secondary: true)
            field.toolTip = localizedString("Swap out ↑ / Swap in ↓")
        }
        place(used, 10, 104, width - 86, number)
        place(percent, width - 78, 106, 68, .monospacedDigitSystemFont(ofSize: 13, weight: .medium), trailing: true)
        bar.frame = NSRect(x: 12, y: 131, width: width - 24, height: 9)
        addSubview(bar)

        let names = [localizedString("App"), localizedString("Wired"), localizedString("Compressed"), localizedString("Free")]
        let labelFont = NSFont.systemFont(ofSize: 11)
        let lengths = names.map { ceil(($0 as NSString).size(withAttributes: [.font: labelFont]).width) }
        let shift = min(13, max(0, max(lengths[0], lengths[2]) - 56))
        for (index, name) in names.enumerated() {
            let left = index % 2 == 0
            let x = left ? 12 : right + shift
            let cellWidth = left ? column + shift : column - shift - 2
            let y = index < 2 ? 151.0 : 174.0
            let dot = NSView(frame: NSRect(x: x, y: y + 4, width: 7, height: 7))
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 3.5
            dots.append(dot)
            addSubview(dot)
            let label = NSTextField(labelWithString: name)
            label.toolTip = name
            place(label, x + 10, y, cellWidth - 61, labelFont, secondary: true)
            let amount = NSTextField(labelWithString: "—")
            place(amount, x + cellWidth - 51, y, 53, small, trailing: true)
            amounts.append(amount)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func memory(_ bytes: Double) -> String {
        if bytes == 0 { return "0 B" }
        return Units(bytes: Int64(bytes)).getReadableMemory(style: .memory)
    }

    private func rate(_ bytes: Double) -> String {
        if bytes < 1000 { return "\(Int(bytes)) B/s" }
        return Units(bytes: Int64(bytes)).getReadableSpeed().replacingOccurrences(of: " ", with: "")
    }

    private func pair(_ field: NSTextField, _ current: Double, _ total: Double) {
        let primary = memory(current)
        let secondary = " / " + memory(total)
        guard field.stringValue != primary + secondary else { return }
        let text = NSMutableAttributedString(string: primary + secondary)
        for size in stride(from: 16.0, through: 10, by: -1) {
            text.addAttributes([.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold),
                                .foregroundColor: NSColor.labelColor], range: NSRange(location: 0, length: primary.utf16.count))
            text.addAttributes([.font: NSFont.monospacedDigitSystemFont(ofSize: max(size - 3, 10), weight: .regular),
                                .foregroundColor: NSColor.secondaryLabelColor],
                               range: NSRange(location: primary.utf16.count, length: secondary.utf16.count))
            if text.size().width <= field.bounds.width - 5 { break }
        }
        field.attributedStringValue = text
    }

    private func fit(_ field: NSTextField, text: String, size: CGFloat, weight: NSFont.Weight = .regular) {
        guard field.stringValue != text else { return }
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        let available = field.bounds.width - 6
        field.font = width <= available ? font : .monospacedDigitSystemFont(
            ofSize: max(9, floor(size * available / width)), weight: weight
        )
        field.stringValue = text
    }

    func render(_ value: RAM_Usage, rates: SwapSample.Rates?, colors: [NSColor]) {
        fit(status, text: "● " + localizedString(value.pressure.value.rawValue.capitalized), size: 11, weight: .medium)
        status.textColor = value.pressure.value.pressureColor()
        pressure.stringValue = value.pressure.percentage.map { "\($0)%" } ?? "—"
        trend.isHidden = value.pressure.percentage == nil
        pair(swap, value.swap.used, value.swap.total)
        fit(swapOut, text: rates.map { rate($0.output) } ?? "—", size: 11)
        fit(swapIn, text: rates.map { rate($0.input) } ?? "—", size: 11)
        pair(used, value.used, value.total)
        percent.stringValue = value.total > 0 ? String(format: "%.1f%%", value.usage * 100) : "—"
        let bytes = [value.app, value.wired, value.compressed, value.free]
        for i in bytes.indices {
            dots[i].layer?.backgroundColor = colors[i].cgColor
            fit(amounts[i], text: memory(bytes[i]), size: 11)
        }
        bar.isHidden = value.total <= 0
        if value.total > 0 {
            bar.setValues(zip(bytes, colors).map { ColorValue($0 / value.total, color: $1) })
        }
    }
}
