//
//  CPUPopup.swift
//  CPU
//
//  Created by Serhiy Mytrovtsiy on 15/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

internal final class Popup: PopupWrapper {
    private let chartHistory = LineChartData(capacity: 180)
    private let systemHistory = LineChartData(capacity: 180)
    private var header: Overview?
    private var chart: UsageChart?
    private var breakdown: Breakdown?
    private var coreSection: CoreDistribution?
    private var ranking: ProcessRanking?
    private var uptime: NSTextField?
    private var limits: [NSTextField] = []
    private var recentProcesses: (date: Date, rows: [TopProcess])?
    private weak var chartPrefSection: PreferencesSection?
    private var sliderView: NSView?
    private let loadCache = PopupCache<CPU_Load>()
    private let temperatureCache = PopupCache<Double?>()
    private let frequencyCache = PopupCache<CPU_Frequency?>()
    private let limitCache = PopupCache<CPU_Limit>()
    private let averageCache = PopupCache<CPU_AverageLoad>()

    private var lineChartHistory: Int = 180
    private var lineChartScale: Scale = .none
    private var lineChartFixedScale: Double = 1

    private var systemColorState = MetricPalette.cpuSystem
    private var systemColor: NSColor { self.systemColorState.additional as? NSColor ?? NSColor.systemRed }
    private var userColorState = MetricPalette.cpuUser
    private var userColor: NSColor { self.userColorState.additional as? NSColor ?? NSColor.systemBlue }
    private var idleColorState: SColor = .lightGray
    private var idleColor: NSColor { self.idleColorState.additional as? NSColor ?? NSColor.lightGray }
    private var chartColorState: SColor = .systemAccent
    private var chartColor: NSColor { self.chartColorState.additional as? NSColor ?? NSColor.systemBlue }
    private var eCoresColorState: SColor = MetricPalette.efficiency
    private var eCoresColor: NSColor { self.eCoresColorState.additional as? NSColor ?? NSColor.systemTeal }
    private var pCoresColorState: SColor = MetricPalette.performance
    private var pCoresColor: NSColor { self.pCoresColorState.additional as? NSColor ?? NSColor.systemBlue }
    private var sCoresColorState: SColor = MetricPalette.superCore
    private var sCoresColor: NSColor { self.sCoresColorState.additional as? NSColor ?? NSColor.systemOrange }

    private var numberOfProcesses: Int {
        Store.shared.int(key: "\(self.title)_processes", defaultValue: 8)
    }

    public init(_ module: ModuleType) {
        super.init(module, frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: 0))

        self.spacing = 0
        self.orientation = .vertical

        self.systemColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_systemColor", defaultValue: ""), defaultValue: MetricPalette.cpuSystem)
        self.userColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_userColor", defaultValue: ""), defaultValue: MetricPalette.cpuUser)
        self.idleColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_idleColor", defaultValue: self.idleColorState.key))
        self.chartColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_chartColor", defaultValue: self.chartColorState.key))
        self.eCoresColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_eCoresColor", defaultValue: self.eCoresColorState.key))
        self.pCoresColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_pCoresColor", defaultValue: self.pCoresColorState.key))
        self.sCoresColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_sCoresColor", defaultValue: self.sCoresColorState.key))
        self.lineChartHistory = Store.shared.int(key: "\(self.title)_lineChartHistory", defaultValue: self.lineChartHistory)
        self.chartHistory.resize(self.lineChartHistory)
        self.systemHistory.resize(self.lineChartHistory)
        self.lineChartScale = Scale.fromString(Store.shared.string(key: "\(self.title)_lineChartScale", defaultValue: self.lineChartScale.key))
        self.lineChartFixedScale = Double(Store.shared.int(key: "\(self.title)_lineChartFixedScale", defaultValue: 100)) / 100
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadContent() {
        let header = Overview()
        let chart = UsageChart(total: chartHistory, system: systemHistory)
        let breakdown = Breakdown()
        let coreSection = CoreDistribution()
        coreSection.onResize = { [weak self] in self?.resizeToFitContent() }
        let ranking = ProcessRanking(columns: [
            .init(localizedString("CPU process scale"), color: .secondaryLabelColor, hint: localizedString("CPU process scale hint"))
        ])
        self.header = header
        self.chart = chart
        self.breakdown = breakdown
        self.coreSection = coreSection
        self.ranking = ranking
        updateColors()
        chart.setScale(lineChartScale, fixedScale: lineChartFixedScale)
        addSection(header)
        addSection(chart)
        addSection(breakdown)
        if !isARM {
            let section = Section(47, separator: true)
            for (i, key) in ["Scheduler limit", "Speed limit"].enumerated() {
                let y = 4 + CGFloat(i) * 21
                _ = section.label(localizedString(key), x: 5, y: y, width: 204, color: .secondaryLabelColor)
                limits.append(section.label("—", x: 210, y: y, width: 65, font: numberFont, align: .right))
            }
            addSection(section)
        }
        addSection(coreSection)
        addSection(ranking)
        let footer = Section(25, separator: true)
        _ = footer.label(SystemKit.shared.device.info.cpu?.name ?? "CPU", x: 5, y: 6, width: 124,
                         font: .systemFont(ofSize: 11, weight: .semibold), color: .secondaryLabelColor)
        uptime = footer.label("", x: 130, y: 6, width: 145, align: .right, color: .secondaryLabelColor)
        addSection(footer)
    }

    override func unloadContent() {
        header = nil
        chart = nil
        breakdown = nil
        coreSection = nil
        ranking = nil
        uptime = nil
        limits.removeAll()
    }

    override func appear() {
        updateUptime()
        replay(loadCache, render: renderLoad)
        replay(temperatureCache, render: renderTemperature)
        replay(frequencyCache, render: renderFrequency)
        replay(averageCache, render: renderAverage)
        replay(limitCache, render: renderLimit)
        renderProcesses()
        resizeToFitContent()
    }

    private static let duration: DateComponentsFormatter = {
        let format = DateComponentsFormatter()
        format.maximumUnitCount = 2
        format.unitsStyle = .abbreviated
        format.allowedUnits = [.day, .hour, .minute]
        return format
    }()

    private func updateUptime() {
        let elapsed = SystemKit.shared.device.bootDate.flatMap { Self.duration.string(from: $0, to: Date()) }
        uptime?.setReading(localizedString("CPU uptime", elapsed ?? "—"), size: 11)
    }

    private func updateColors() {
        chart?.setColors(user: userColor, system: systemColor, outline: chartColor)
        breakdown?.colors = [userColor, systemColor, idleColor]
        coreSection?.setColors(efficiency: eCoresColor, performance: pCoresColor, superCore: sCoresColor)
    }

    func loadCallback(_ value: CPU_Load, cached: Bool = false, at date: Date = Date()) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.loadCache.value = value
            if !cached {
                // Identical timestamps keep the two rings aligned across gaps and history changes.
                self.chartHistory.append(DoubleValue(value.totalUsage, at: date))
                self.systemHistory.append(DoubleValue(value.systemLoad, at: date))
                self.chart?.historyUpdated()
            }
            if self.contentLoaded { self.renderLoad(value) }
        }
    }

    private func renderLoad(_ value: CPU_Load) {
        header?.update(value.totalUsage)
        breakdown?.update(value)
        coreSection?.update(value)
    }

    func temperatureCallback(_ value: Double?) {
        apply(value, to: temperatureCache, render: renderTemperature)
    }

    private func renderTemperature(_ value: Double?) {
        let text = value.flatMap { $0.isFinite && $0 > 0 ? temperature($0) : nil }
        header?.heat.setReading(text ?? "—", size: 13, weight: .semibold)
    }

    func frequencyCallback(_ value: CPU_Frequency?) {
        apply(value, to: frequencyCache, render: renderFrequency)
    }

    private func renderFrequency(_ value: CPU_Frequency?) {
        let frequency = value?.value.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        header?.speed?.setReading(frequency.map { String(format: "%.2f GHz", $0 / 1000) } ?? "—", size: 13, weight: .semibold)
        header?.speed?.toolTip = frequency.map { "\(localizedString("All cores")) · \(Int($0)) MHz" }
        coreSection?.update(frequency: value)
    }

    func limitCallback(_ value: CPU_Limit?) {
        if let value { apply(value, to: limitCache, render: renderLimit) }
    }

    private func renderLimit(_ value: CPU_Limit) {
        for (field, reading) in zip(limits, [value.scheduler, value.speed]) {
            field.stringValue = "\(reading)%"
        }
    }

    func averageCallback(_ value: CPU_AverageLoad?) {
        if let value { apply(value, to: averageCache, render: renderAverage) }
    }

    private func renderAverage(_ value: CPU_AverageLoad) {
        breakdown?.update(value)
        updateUptime()
    }

    func processCallback(_ list: [TopProcess]?) {
        guard let list else { return }
        let date = Date()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if !list.isEmpty {
                self.recentProcesses = (date, list)
            } else if RankingService.resultMessage(.CPU) != nil {
                self.recentProcesses = nil
            }
            self.renderProcesses()
        }
    }

    func numberOfProcessesUpdated() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.numberOfProcesses == 0 { self.recentProcesses = nil }
            self.renderProcesses()
        }
    }

    private func renderProcesses() {
        guard let ranking else { return }
        if let date = recentProcesses?.date, !(0..<3).contains(Date().timeIntervalSince(date)) {
            recentProcesses = nil
        }
        let resized = ranking.update(recentProcesses?.rows ?? [], limit: numberOfProcesses, message: RankingService.resultMessage(.CPU)) {
            [String(format: "%.1f%%", $0.usage)]
        }
        if resized { resizeToFitContent() }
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
            PreferencesRow(localizedString("System color"), component: self.colorSelectView(
                action: #selector(self.toggleSystemColor),
                items: [MetricPalette.cpuSystem] + SColor.allColors,
                selected: self.systemColorState.key
            )),
            PreferencesRow(localizedString("User color"), component: self.colorSelectView(
                action: #selector(self.toggleUserColor),
                items: [MetricPalette.cpuUser] + SColor.allColors,
                selected: self.userColorState.key
            )),
            PreferencesRow(localizedString("Idle color"), component: self.colorSelectView(
                action: #selector(self.toggleIdleColor),
                items: SColor.allColors,
                selected: self.idleColorState.key
            ))
        ]))

        view.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Efficiency cores color"), component: self.colorSelectView(
                action: #selector(self.toggleECoresColor),
                items: [MetricPalette.efficiency] + SColor.allColors,
                selected: self.eCoresColorState.key
            )),
            PreferencesRow(localizedString("Performance cores color"), component: self.colorSelectView(
                action: #selector(self.togglePCoresColor),
                items: [MetricPalette.performance] + SColor.allColors,
                selected: self.pCoresColorState.key
            )),
            PreferencesRow(localizedString("Super cores color"), component: self.colorSelectView(
                action: #selector(self.toggleSCoresColor),
                items: [MetricPalette.superCore] + SColor.allColors,
                selected: self.sCoresColorState.key
            ))
        ]))

        self.sliderView = self.sliderView(
            action: #selector(self.toggleLineChartFixedScale),
            value: Int(self.lineChartFixedScale * 100),
            initialValue: "\(Int(self.lineChartFixedScale * 100)) %"
        )
        let section = PreferencesSection([
            PreferencesRow(localizedString("Chart color"), component: self.colorSelectView(
                action: #selector(self.toggleChartColor),
                items: SColor.allColors,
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
        view.addArrangedSubview(section)
        self.chartPrefSection = section
        self.chartPrefSection?.setRowVisibility(3, newState: self.lineChartScale == .fixed)

        return view
    }

    @objc private func toggleSystemColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.systemColorState = SColor.fromString(key, defaultValue: self.systemColorState)
        if self.systemColorState == MetricPalette.cpuSystem {
            Store.shared.remove("\(self.title)_systemColor")
        } else {
            Store.shared.set(key: "\(self.title)_systemColor", value: self.systemColorState.key)
        }
        updateColors()
    }

    @objc private func toggleUserColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.userColorState = SColor.fromString(key, defaultValue: self.userColorState)
        if self.userColorState == MetricPalette.cpuUser {
            Store.shared.remove("\(self.title)_userColor")
        } else {
            Store.shared.set(key: "\(self.title)_userColor", value: self.userColorState.key)
        }
        updateColors()
    }

    @objc private func toggleIdleColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.idleColorState = SColor.fromString(key, defaultValue: self.idleColorState)
        Store.shared.set(key: "\(self.title)_idleColor", value: self.idleColorState.key)
        updateColors()
    }

    @objc private func toggleChartColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.chartColorState = SColor.fromString(key, defaultValue: self.chartColorState)
        Store.shared.set(key: "\(self.title)_chartColor", value: self.chartColorState.key)
        updateColors()
    }

    @objc private func toggleECoresColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.eCoresColorState = SColor.fromString(key, defaultValue: self.eCoresColorState)
        Store.shared.set(key: "\(self.title)_eCoresColor", value: self.eCoresColorState.key)
        updateColors()
    }

    @objc private func togglePCoresColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.pCoresColorState = SColor.fromString(key, defaultValue: self.pCoresColorState)
        Store.shared.set(key: "\(self.title)_pCoresColor", value: self.pCoresColorState.key)
        updateColors()
    }

    @objc private func toggleSCoresColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.sCoresColorState = SColor.fromString(key, defaultValue: self.sCoresColorState)
        Store.shared.set(key: "\(self.title)_sCoresColor", value: self.sCoresColorState.key)
        updateColors()
    }

    @objc private func toggleLineChartHistory(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let value = Int(key) else { return }
        self.lineChartHistory = value
        self.chartHistory.resize(value)
        Store.shared.set(key: "\(self.title)_lineChartHistory", value: value)
        self.systemHistory.resize(value)
        self.chart?.historyUpdated()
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

func percentage(_ value: Double?) -> String {
    guard let value, value.isFinite else { return "—" }
    return "\(Int((value * 100).rounded()))%"
}

// Round the boundary and the upper edge together so the legend matches the headline.
struct UsageSplit {
    let total, user, system: String

    init(total: Double, system: Double) {
        let top = Int((total * 100).rounded())
        let base = Int((system * 100).rounded())
        self.total = "\(top)%"
        self.user = "\(top - base)%"
        self.system = "\(base)%"
    }
}

private final class Overview: Section {
    private var total: NSTextField!
    private(set) var heat: NSTextField!
    private(set) var speed: NSTextField?

    init() {
        super.init(35)
        total = label("—", x: 4, y: -6, width: 106, height: 42, font: .monospacedDigitSystemFont(ofSize: 32, weight: .bold))
        total.setAccessibilityLabel(localizedString("CPU usage"))
        total.toolTip = localizedString("CPU usage")
        func metric(_ symbol: String, title: String, x: CGFloat, width: CGFloat) -> NSTextField {
            let icon = NSImageView(frame: NSRect(x: x, y: 4, width: 17, height: 16))
            icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            icon.contentTintColor = .secondaryLabelColor
            icon.toolTip = localizedString(title)
            addSubview(icon)
            let field = label("—", x: x + 18, y: 4, width: width, font: numberFont, align: .right)
            field.setAccessibilityLabel(localizedString(title))
            return field
        }
        heat = metric("thermometer", title: "Temperature", x: isARM ? 116 : 210, width: 46)
        if isARM {
            speed = metric("waveform.path.ecg", title: "Frequency", x: 190, width: 67)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ value: Double) {
        let text = percentage(value)
        guard text != total.stringValue else { return }
        let reading = NSMutableAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 32, weight: .bold)])
        reading.addAttribute(.font, value: NSFont.systemFont(ofSize: 20, weight: .semibold),
                             range: NSRange(location: reading.length - 1, length: 1))
        total.attributedStringValue = reading
    }
}

private final class Breakdown: Section {
    private var readings: [NSTextField] = []
    private var swatches: [CGFloat] = []
    private var averages: [NSTextField] = []
    var colors: [NSColor] = [] { didSet { needsDisplay = true } }

    init() {
        super.init(58)
        for (i, key) in ["User", "System", "CPU history idle"].enumerated() {
            let caption = localizedString(key)
            let font = NSFont.systemFont(ofSize: 11)
            let width = ceil((caption as NSString).size(withAttributes: [.font: font]).width)
            let extra = i == 1 ? min(8, max(0, (width - 22) / 2)) : 0
            let x = CGFloat([6, 103, 200][i]) - extra
            let edge = CGFloat([81, 178, 275][i]) + extra
            swatches.append(x)
            _ = label(caption, x: x + 11, y: 9, width: edge - x - 42, font: font, color: .secondaryLabelColor)
            let field = label("—", x: edge - 39, y: 9, width: 39, font: numberFont, align: .right)
            field.setAccessibilityLabel(caption)
            readings.append(field)
        }
        _ = label(localizedString("CPU load mean"), x: 5, y: 33, width: 56, font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        for (i, minutes) in [1, 5, 15].enumerated() {
            let edge = CGFloat([123, 196, 275][i])
            let width: CGFloat = i == 2 ? 31 : 25
            let caption = localizedString("CPU minutes", String(minutes))
            _ = label(caption, x: edge - 39 - width, y: 34, width: width,
                      font: .monospacedDigitSystemFont(ofSize: 10, weight: .regular), align: .right, color: .secondaryLabelColor)
            let field = label("—", x: edge - 39, y: 33, width: 39, font: numberFont, align: .right)
            field.setAccessibilityLabel(localizedString("Average load") + " " + caption)
            averages.append(field)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        for (i, color) in colors.enumerated() {
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: swatches[i], y: 13, width: 8, height: 8), xRadius: 2.5, yRadius: 2.5).fill()
        }
    }

    func update(_ value: CPU_Load) {
        let usage = UsageSplit(total: value.totalUsage, system: value.systemLoad)
        for (field, text) in zip(readings, [usage.user, usage.system, percentage(value.idleLoad)]) {
            field.stringValue = text
        }
    }

    func update(_ value: CPU_AverageLoad) {
        for (field, load) in zip(averages, [value.load1, value.load5, value.load15]) {
            field.setReading(load.isFinite ? String(format: "%.2f", load) : "—", size: 12, weight: .medium)
        }
    }
}
