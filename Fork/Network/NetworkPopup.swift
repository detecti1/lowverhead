//
//  NetworkPopup.swift
//  Net
//
//  Created by Serhiy Mytrovtsiy on 24/05/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

// Keep sample history alive while AppKit releases the popup's controls between openings.
internal final class Popup: PopupWrapper {
    private let bandwidthHistory = NetworkChartData(capacity: 180)
    private var connectivityHistory = GridChartData(capacity: 90)
    private var checks: [Network_Connectivity] = []
    private var latestUsage: Network_Usage?
    // Display only. The ranking service builds a new baseline after the last consumer leaves.
    private var recentProcesses: [Network_Process] = []
    private var dashboard: TrafficHeader?
    private var chart: NetworkChartView?
    private var totals: TrafficTotals?
    private var ranking: ProcessRanking?
    private var interface: InterfaceSection?
    private var connectivity: ConnectivitySection?
    var locationPermissionAction: (() -> Void)?

    private var reverseOrderState = false
    private var chartHistory: Int = 180
    private var chartScale: Scale = .none
    private var chartFixedScale: Int = 12
    private var chartFixedScaleSize: SizeUnit = .MB
    private weak var chartPrefSection: PreferencesSection?
    private var base: DataSizeBase {
        DataSizeBase(rawValue: Store.shared.string(key: "\(self.title)_base", defaultValue: "byte")) ?? .byte
    }
    private var speedUnit: String {
        networkSpeedUnit(from: Store.shared.string(key: "\(self.title)_speedUnit", defaultValue: NetworkSpeedUnitAuto)).key
    }
    private var numberOfProcesses: Int {
        Store.shared.int(key: "\(self.title)_processes", defaultValue: 8)
    }
    private var interfaceDetailsState = false
    private var downloadColorState: SColor = MetricPalette.download
    private var downloadColor: NSColor { downloadColorState.additional as? NSColor ?? .systemBlue }
    private var uploadColorState: SColor = MetricPalette.upload
    private var uploadColor: NSColor { uploadColorState.additional as? NSColor ?? .systemRed }

    // Preserve the series colors in the chart, with higher contrast for small labels.
    private var uploadText: NSColor {
        uploadColorState.key == MetricPalette.upload.key ? Self.pink : uploadColor
    }
    private var downloadText: NSColor {
        downloadColorState.key == MetricPalette.download.key ? Self.blue : downloadColor
    }

    private static let pink = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 1, green: 0.48, blue: 0.70, alpha: 1)
            : NSColor(srgbRed: 0.78, green: 0.11, blue: 0.40, alpha: 1)
    }
    private static let blue = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.40, green: 0.71, blue: 1, alpha: 1)
            : NSColor(srgbRed: 0.02, green: 0.37, blue: 0.76, alpha: 1)
    }

    public init(_ module: ModuleType) {
        super.init(module, frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: 0))

        self.spacing = 0
        self.orientation = .vertical

        self.downloadColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_downloadColor", defaultValue: self.downloadColorState.key))
        self.uploadColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_uploadColor", defaultValue: self.uploadColorState.key))
        self.reverseOrderState = Store.shared.bool(key: "\(self.title)_reverseOrder", defaultValue: self.reverseOrderState)
        self.chartHistory = Store.shared.int(key: "\(self.title)_chartHistory", defaultValue: self.chartHistory)
        self.bandwidthHistory.resize(self.chartHistory)
        self.chartScale = Scale.fromString(Store.shared.string(key: "\(self.title)_chartScale", defaultValue: self.chartScale.key))
        self.chartFixedScale = Store.shared.int(key: "\(self.title)_chartFixedScale", defaultValue: self.chartFixedScale)
        self.chartFixedScaleSize = SizeUnit.fromString(Store.shared.string(key: "\(self.title)_chartFixedScaleSize", defaultValue: self.chartFixedScaleSize.key))
        self.interfaceDetailsState = Store.shared.bool(key: "\(self.title)_interfaceDetails", defaultValue: self.interfaceDetailsState)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadContent() {
        let dashboard = TrafficHeader(upload: uploadText, download: downloadText)
        let chart = NetworkChartView(
            frame: NSRect(x: 0, y: 0, width: frame.width, height: 96),
            num: chartHistory, reversedOrder: reverseOrderState, outColor: uploadColor, inColor: downloadColor,
            scale: chartScale, fixedScale: Double(chartFixedScaleSize.toBytes(chartFixedScale)),
            history: bandwidthHistory, showDirections: true
        )
        chart.setBase(base)
        chart.setSpeedUnit(speedUnit)
        chart.heightAnchor.constraint(equalToConstant: 96).isActive = true
        let totals = TrafficTotals(target: self, action: #selector(resetTotalNetworkUsage))
        let ranking = ProcessRanking(columns: [
            .init("↑ " + localizedString("Uploading"), color: uploadText),
            .init("↓ " + localizedString("Downloading"), color: downloadText)
        ])
        let interface = InterfaceSection(target: self, toggle: #selector(toggleInterfaceDetails),
                                         permission: #selector(requestLocationPermission))
        self.dashboard = dashboard
        self.chart = chart
        self.totals = totals
        self.ranking = ranking
        self.interface = interface
        for view in [dashboard, chart, totals, ranking, interface] as [NSView] {
            addSection(view)
        }
    }

    override func unloadContent() {
        dashboard = nil
        chart = nil
        totals = nil
        ranking = nil
        interface = nil
        connectivity = nil
    }

    override func appear() {
        if let usage = latestUsage { renderUsage(usage) }
        renderProcesses()
        renderConnectivity()
        resizeToFitContent()
    }

    func numberOfProcessesUpdated() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.numberOfProcesses == 0 { self.recentProcesses = [] }
            if self.contentLoaded { self.renderProcesses() }
        }
    }

    @objc private func requestLocationPermission() {
        guard let action = locationPermissionAction else { return }
        if latestUsage?.wifiLocationAuthorization == .denied {
            (window as? PopupWindow)?.dismissIfUnlocked()
        }
        action()
    }

    func usageCallback(_ value: Network_Usage) {
        let date = Date()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.latestUsage = value
            if value.processBandwidthUnavailable != true {
                self.bandwidthHistory.append(upload: Double(value.bandwidth.upload),
                                             download: Double(value.bandwidth.download), at: date)
            }
            guard self.contentLoaded else { return }
            self.renderUsage(value)
            self.chart?.historyUpdated()
        }
    }

    private func renderUsage(_ value: Network_Usage) {
        let base = self.base, unit = speedUnit
        chart?.setBase(base)
        chart?.setSpeedUnit(unit)
        dashboard?.update(value, base: base, unit: unit)
        totals?.update(value.total, lastReset: value.lastReset)
        updateInterface(value)
    }

    private func updateInterface(_ value: Network_Usage) {
        if interface?.update(value, expanded: interfaceDetailsState) == true {
            resizeToFitContent()
        }
    }

    @objc private func toggleInterfaceDetails() {
        interfaceDetailsState.toggle()
        Store.shared.set(key: "\(title)_interfaceDetails", value: interfaceDetailsState)
        if let usage = latestUsage { updateInterface(usage) }
    }

    @objc private func resetTotalNetworkUsage() {
        NotificationCenter.default.post(name: .resetTotalNetworkUsage, object: nil)
        latestUsage?.total = Bandwidth()
        latestUsage?.lastReset = Date()
        totals?.update(Bandwidth(), lastReset: latestUsage?.lastReset)
    }

    func processCallback(_ list: [Network_Process]) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Stopping the reader also delivers an empty list. Only a completed
            // empty result or a failure invalidates the last successful display.
            if !list.isEmpty {
                self.recentProcesses = list
            } else if RankingService.resultMessage(.network) != nil {
                self.recentProcesses = []
            }
            self.renderProcesses()
        }
    }

    private func renderProcesses() {
        guard let ranking else { return }
        if let sampledAt = recentProcesses.first?.time, !RankingService.canDisplay(.network, sampledAt: sampledAt) {
            self.recentProcesses = []
        }
        let base = self.base, unit = speedUnit
        let resized = ranking.update(recentProcesses, limit: numberOfProcesses, message: RankingService.resultMessage(.network)) { row in
            [Units(bytes: Int64(row.upload)).getReadableSpeed(base: base, unit: unit),
             Units(bytes: Int64(row.download)).getReadableSpeed(base: base, unit: unit)]
        }
        if resized {
            resizeToFitContent()
        }
    }

    func connectivityCallback(_ value: Network_Connectivity?) {
        let date = Date()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let value {
                if self.checks.count == 90 { self.checks.removeFirst() }
                self.checks.append(value)
                self.connectivityHistory.append(value.status, at: date)
            } else {
                // A target or mode change starts a different series.
                self.checks.removeAll()
                self.connectivityHistory = GridChartData(capacity: 90)
                self.connectivity?.removeFromSuperview()
                self.connectivity = nil
            }
            if self.contentLoaded { self.renderConnectivity() }
        }
    }

    private func renderConnectivity() {
        guard ConnectivityReader.configured else {
            connectivity?.removeFromSuperview()
            connectivity = nil
            resizeToFitContent()
            return
        }
        if connectivity == nil {
            let section = ConnectivitySection(history: connectivityHistory)
            addSection(section)
            connectivity = section
        }
        if connectivity?.update(checks) == true { resizeToFitContent() }
    }

    // MARK: - Popup preferences

    public override func settings() -> NSView? {
        let view = SettingsContainerView()

        view.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Keyboard shortcut"), component: KeyboardShartcutView(
                callback: self.setKeyboardShortcut,
                value: self.keyboardShortcut
            ))
        ]))

        view.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Color of download"), component: self.colorSelectView(
                action: #selector(self.toggleDownloadColor),
                items: [MetricPalette.download] + SColor.allColors,
                selected: self.downloadColorState.key
            )),
            PreferencesRow(localizedString("Color of upload"), component: self.colorSelectView(
                action: #selector(self.toggleUploadColor),
                items: [MetricPalette.upload] + SColor.allColors,
                selected: self.uploadColorState.key
            ))
        ]))

        view.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Reverse order"), component: self.switchView(
                action: #selector(self.toggleReverseOrder),
                state: self.reverseOrderState
            ))
        ]))

        let section = PreferencesSection([
            PreferencesRow(localizedString("Chart history"), component: self.selectView(
                action: #selector(self.toggleChartHistory),
                items: LineChartHistory,
                selected: "\(self.chartHistory)"
            )),
            PreferencesRow(localizedString("Main chart scaling"), component: self.selectView(
                action: #selector(self.toggleChartScale),
                items: Scale.allCases,
                selected: self.chartScale.key
            )),
            PreferencesRow(localizedString("Scale value"), component: StepperInput(
                self.chartFixedScale, range: NSRange(location: 1, length: 1023),
                unit: self.chartFixedScaleSize.key, units: SizeUnit.allCases,
                callback: self.toggleFixedScale, unitCallback: self.toggleFixedScaleSize
            ))
        ])
        self.chartPrefSection = section
        view.addArrangedSubview(section)
        self.chartPrefSection?.setRowVisibility(2, newState: self.chartScale == .fixed)

        return view
    }

    @objc private func toggleUploadColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.uploadColorState = SColor.fromString(key, defaultValue: self.uploadColorState)
        Store.shared.set(key: "\(self.title)_uploadColor", value: self.uploadColorState.key)
        dashboard?.upload.setColor(uploadText)
        ranking?.headers[0].textColor = uploadText
        chart?.setColors(out: uploadColor)
    }
    @objc private func toggleDownloadColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.downloadColorState = SColor.fromString(key, defaultValue: self.downloadColorState)
        Store.shared.set(key: "\(self.title)_downloadColor", value: self.downloadColorState.key)
        dashboard?.download.setColor(downloadText)
        ranking?.headers[1].textColor = downloadText
        chart?.setColors(in: downloadColor)
    }
    @objc private func toggleReverseOrder(_ sender: NSControl) {
        self.reverseOrderState = controlState(sender)
        self.chart?.setReverseOrder(self.reverseOrderState)
        Store.shared.set(key: "\(self.title)_reverseOrder", value: self.reverseOrderState)
        self.display()
    }
    @objc private func toggleChartHistory(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let value = Int(key) else { return }
        self.chartHistory = value
        self.bandwidthHistory.resize(value)
        Store.shared.set(key: "\(self.title)_chartHistory", value: value)
        self.chart?.reinit(self.chartHistory)
    }
    @objc private func toggleChartScale(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String,
              let value = Scale.allCases.first(where: { $0.key == key }) else { return }
        self.chartScale = value
        self.chart?.setScale(self.chartScale, Double(self.chartFixedScaleSize.toBytes(self.chartFixedScale)))
        self.chartPrefSection?.setRowVisibility(2, newState: self.chartScale == .fixed)
        Store.shared.set(key: "\(self.title)_chartScale", value: key)
        self.display()
    }
    @objc private func toggleFixedScale(_ newValue: Int) {
        self.chartFixedScale = newValue
        self.chart?.setScale(self.chartScale, Double(self.chartFixedScaleSize.toBytes(newValue)))
        Store.shared.set(key: "\(self.title)_chartFixedScale", value: newValue)
    }
    private func toggleFixedScaleSize(_ newValue: KeyValue_p) {
        guard let newUnit = newValue as? SizeUnit else { return }
        self.chartFixedScaleSize = newUnit
        Store.shared.set(key: "\(self.title)_chartFixedScaleSize", value: self.chartFixedScaleSize.key)
        self.chart?.setScale(self.chartScale, Double(newUnit.toBytes(self.chartFixedScale)))
        self.display()
    }
}

private final class TrafficHeader: Section {
    let upload: SpeedColumn
    let download: SpeedColumn

    init(upload: NSColor, download: NSColor) {
        self.upload = SpeedColumn(x: 0, title: "↑ " + localizedString("Uploading"), color: upload)
        self.download = SpeedColumn(x: panelWidth / 2, title: "↓ " + localizedString("Downloading"), color: download)
        super.init(57)
        addSubview(self.upload)
        addSubview(self.download)
        let divider = NSBox(frame: NSRect(x: panelWidth / 2, y: 4, width: 1, height: 38))
        divider.boxType = .separator
        addSubview(divider)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ value: Network_Usage, base: DataSizeBase, unit: String) {
        if value.processBandwidthUnavailable == true {
            upload.update(nil)
            download.update(nil)
        } else {
            upload.update(Units(bytes: value.bandwidth.upload).getReadableTuple(base: base, unit: unit))
            download.update(Units(bytes: value.bandwidth.download).getReadableTuple(base: base, unit: unit))
        }
    }
}

private final class SpeedColumn: NSView {
    private let title: NSTextField
    private let value = NSTextField(labelWithString: "—")
    private let unit = NSTextField(labelWithString: "")

    init(x: CGFloat, title: String, color: NSColor) {
        self.title = NSTextField(labelWithString: title)
        super.init(frame: NSRect(x: x, y: 0, width: panelWidth / 2, height: 57))
        self.title.font = headingFont
        self.title.alignment = .center
        self.title.lineBreakMode = .byTruncatingTail
        self.title.frame = NSRect(x: 2, y: 39, width: bounds.width - 4, height: 18)
        self.title.fitCaption()
        self.title.toolTip = title
        value.setAccessibilityLabel(title)
        value.font = .monospacedDigitSystemFont(ofSize: 24, weight: .bold)
        unit.font = headingFont
        addSubview(self.title)
        addSubview(value)
        addSubview(unit)
        setColor(color)
        update(nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setColor(_ color: NSColor) {
        title.textColor = color
        value.textColor = color
        unit.textColor = color
    }

    func update(_ speed: (String, String)?) {
        // Reserve a stable right edge for four digits and a separate, baseline-aligned unit.
        let edge = bounds.midX + 10
        let reading = speed?.0 ?? "—"
        let suffix = speed?.1 ?? ""
        guard value.frame.isEmpty || value.stringValue != reading || unit.stringValue != suffix else { return }
        value.alignment = speed == nil ? .center : .right
        value.frame = NSRect(x: 1, y: 8, width: speed == nil ? bounds.width - 2 : edge - 1, height: 32)
        value.setReading(reading, size: 24, weight: .bold)
        unit.stringValue = suffix
        unit.frame = NSRect(x: edge, y: 8, width: bounds.width - edge, height: 18)
        value.setFrameOrigin(NSPoint(x: 1, y: 12 - value.lastBaselineOffsetFromBottom))
        unit.setFrameOrigin(NSPoint(x: edge, y: 13 - unit.lastBaselineOffsetFromBottom))
        let description = speed.map { "\($0.0) \($0.1)" } ?? localizedString("Unavailable")
        toolTip = "\(title.stringValue): \(description)"
        value.setAccessibilityValue(description)
    }
}

private final class TrafficTotals: Section {
    private let upload = NSTextField(labelWithString: "—")
    private let download = NSTextField(labelWithString: "—")
    private let elapsed = DateComponentsFormatter()
    private var trailingLayout: (caption: NSTextField, valueFrame: NSRect)?

    init(target: AnyObject, action: Selector) {
        let names = [localizedString("Total upload"), localizedString("Total download")]
        let font = NSFont.systemFont(ofSize: 11)
        // Long translations share a second baseline rather than squeezing either counter.
        let stacked = names.contains { $0.widthOfString(usingFont: font) > 62 }
        super.init(stacked ? 48 : 39)
        elapsed.maximumUnitCount = 2
        elapsed.unitsStyle = .full
        elapsed.allowedUnits = [.day, .hour, .minute]
        let inset: CGFloat = 4
        let buttonSize: CGFloat = 24
        let columnWidth = (bounds.width - buttonSize) / 2 - inset - 3
        let captionY: CGFloat = stacked ? 5 : 11
        let valueY: CGFloat = stacked ? 22 : captionY
        for (index, field) in [upload, download].enumerated() {
            let name = names[index]
            let x = index == 0 ? inset : bounds.width - inset - columnWidth
            let captionWidth = stacked ? columnWidth : ceil(name.widthOfString(usingFont: font)) + 5
            let caption = label(name, x: x, y: captionY, width: captionWidth, font: font,
                                align: stacked ? .center : .left, color: .secondaryLabelColor)
            caption.toolTip = name
            let start = stacked ? x : x + captionWidth
            field.frame = NSRect(x: start, y: valueY, width: x + columnWidth - start, height: 18)
            field.alignment = stacked ? .center : (index == 0 ? .left : .right)
            if !stacked && index == 1 { trailingLayout = (caption, field.frame) }
            field.setAccessibilityLabel(name)
            addSubview(field)
        }
        let reset = NSButton(title: "", target: target, action: action)
        reset.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: localizedString("Reset"))
        reset.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: font.pointSize, weight: .medium)
        reset.imagePosition = .imageOnly
        reset.isBordered = false
        reset.contentTintColor = .secondaryLabelColor
        // Center the symbol on the visible text, independent of the button hit area.
        let textCenter = ceil((captionY + valueY + font.ascender - font.descender) / 2)
        reset.frame = NSRect(x: bounds.midX - buttonSize / 2, y: textCenter - buttonSize / 2,
                             width: buttonSize, height: buttonSize)
        reset.toolTip = localizedString("Reset")
        addSubview(reset)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ total: Bandwidth, lastReset: Date?) {
        upload.setReading(Units(bytes: total.upload).getReadableMemory(), size: 11, weight: .semibold)
        let received = Units(bytes: total.download).getReadableMemory()
        if received != download.stringValue {
            if let layout = trailingLayout { download.frame = layout.valueFrame }
            download.setReading(received, size: 11, weight: .semibold)
            if let (caption, available) = trailingLayout {
                // Pack the pair against the outer edge without moving the reset button.
                let width = min(available.width, ceil(download.intrinsicContentSize.width) + 3)
                download.frame = available.divided(atDistance: width, from: .maxXEdge).slice
                caption.frame.origin.x = download.frame.minX - caption.bounds.width
            }
        }
        toolTip = lastReset.flatMap { elapsed.string(from: $0, to: Date()) }.map { localizedString("Last reset", $0) }
    }
}

// MARK: - Interface and address

private final class InterfaceSection: Section {
    private var title: NSTextField!
    private var status: NSTextField!
    private var address: Fields!
    private let disclosure = NSButton()
    private let permission: NSButton
    private var detailKeys: [String] = []

    init(target: AnyObject, toggle: Selector, permission action: Selector) {
        permission = NSButton(title: "", target: target, action: action)
        super.init(57, separator: true)
        title = label(localizedString("Interface"), x: 5, y: 9, width: 182, font: headingFont)
        status = label("", x: 187, y: 9, width: 68, align: .right, color: .secondaryLabelColor)
        disclosure.frame = NSRect(x: 2, y: 3, width: panelWidth - 4, height: 27)
        disclosure.isEnabled = false
        disclosure.title = ""
        disclosure.isBordered = false
        disclosure.imagePosition = .imageRight
        disclosure.alignment = .right
        disclosure.contentTintColor = .secondaryLabelColor
        disclosure.target = target
        disclosure.action = toggle
        disclosure.toolTip = localizedString("Details")
        addSubview(disclosure)
        permission.bezelStyle = .rounded
        permission.controlSize = .small
        permission.font = .systemFont(ofSize: 11)
        permission.isHidden = true
        addSubview(permission)
        address = addDetail(.init("Local IP", localizedString("Unknown")), y: 32)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private struct Detail {
        let name: String
        let text: String
        let hint: String?
        init(_ name: String, _ text: String, hint: String? = nil) {
            self.name = name
            self.text = text
            self.hint = hint
        }
    }

    private struct Fields {
        let label: NSTextField
        let value: NSTextField
    }
    private var fields: [Fields] = []
    private var expanded: Bool?

    private func addDetail(_ detail: Detail, y: CGFloat) -> Fields {
        let key = detail.name.isEmpty ? "" : localizedString(detail.name)
        let caption = label(key, x: 5, y: y, width: 110, color: .secondaryLabelColor)
        let width = min(ceil(caption.intrinsicContentSize.width) + 6, 104)
        caption.setFrameSize(NSSize(width: width, height: 18))
        caption.fitCaption()
        let value = label("", x: width + 10, y: y, width: panelWidth - width - 15, font: numberFont, align: .right)
        value.setAccessibilityLabel(key)
        value.isSelectable = true
        return Fields(label: caption, value: value)
    }

    func update(_ usage: Network_Usage, expanded: Bool) -> Bool {
        disclosure.isEnabled = true
        let unknown = localizedString("Unknown")
        let wifi = usage.wifiDetails
        if let device = usage.interface {
            let country = usage.connectionType == .wifi ? wifi.countryCode.map { ", \($0)" } ?? "" : ""
            title.stringValue = "\(device.displayName) (\(device.BSDName)\(country))"
            status.stringValue = localizedString(device.status ? "Up" : "Down")
        } else {
            title.stringValue = unknown
            status.stringValue = ""
        }
        title.toolTip = title.stringValue
        disclosure.setAccessibilityLabel("\(title.stringValue), \(localizedString("Details"))")
        if self.expanded != expanded {
            self.expanded = expanded
            disclosure.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)
            disclosure.setAccessibilityValue(expanded)
        }
        let ip = [usage.laddr.v4, usage.laddr.v6].compactMap { $0 }.first { !$0.isEmpty } ?? unknown
        address.value.setReading(ip, size: 12, weight: .medium)
        let isWiFi = usage.connectionType == .wifi
        let auth = usage.wifiLocationAuthorization
        let needsAccess = expanded && isWiFi && (auth == .notDetermined || auth == .denied)
        permission.isHidden = !needsAccess
        if needsAccess {
            permission.title = localizedString(auth == .notDetermined ? "Allow access to Wi-Fi details" : "Open Location Settings")
            permission.toolTip = permission.title
        }

        var next: [Detail] = []
        if expanded {
            if isWiFi {
                let signal = wifi.RSSI.map { " (\($0))" } ?? ""
                next.append(Detail("Network name", needsAccess ? "" : (wifi.ssid ?? unknown) + signal))
            }
            if let mac = usage.interface?.address, !mac.isEmpty {
                next.append(Detail("Physical address", mac))
            }
            if isWiFi {
                if let standard = wifi.standard { next.append(Detail("Wi-Fi standard", standard)) }
                if let channel = wifi.channel {
                    let rssi = wifi.RSSI.map { "\($0) dBm" } ?? unknown
                    let noise = wifi.noise.map { "\($0) dBm" } ?? unknown
                    let hint = "RSSI: \(rssi)\nNoise: \(noise)\nChannel number: \(wifi.channelNumber ?? unknown)\nChannel band: \(wifi.channelBand ?? unknown)\nChannel width: \(wifi.channelWidth ?? unknown)"
                    next.append(Detail("Channel", channel, hint: hint))
                }
            }
            if let speed = usage.interface?.transmitRate, speed.isFinite, speed >= 0 {
                next.append(Detail("Link speed", String(format: "%.0f Mbps", speed)))
            }
            for (i, server) in usage.dns.enumerated() {
                next.append(Detail(i == 0 ? "DNS Server" : "", server))
            }
        }
        if !detailKeys.elementsEqual(next, by: { $0 == $1.name }) {
            fields.forEach { $0.label.removeFromSuperview(); $0.value.removeFromSuperview() }
            fields = next.enumerated().map { addDetail($0.element, y: 32 + CGFloat($0.offset) * 22) }
            detailKeys = next.map(\.name)
            let y = 32 + CGFloat(fields.count) * 22
            address.value.frame.origin.y = y
            address.label.frame.origin.y = y
        }
        if needsAccess, let first = fields.first {
            let width = min(permission.intrinsicContentSize.width, panelWidth - first.value.frame.minX - 3)
            permission.frame = NSRect(x: panelWidth - width - 3, y: 30, width: width, height: 20)
        }
        for (row, detail) in zip(fields, next) {
            row.value.isHidden = needsAccess && detail.name == "Network name"
            row.value.setReading(detail.text, size: 12, weight: .medium)
            if let hint = detail.hint { row.value.toolTip = hint }
        }
        return setHeight(57 + CGFloat(next.count) * 22)
    }
}

// MARK: - Optional connectivity check

private final class ConnectivitySection: Section {
    private var status: NSTextField!
    private var latency: NSTextField!
    private var jitter: NSTextField!
    private let history: GridChartView

    init(history: GridChartData) {
        self.history = GridChartView(frame: NSRect(x: 5, y: 0, width: panelWidth - 10, height: 16),
                                     grid: (90, 1), history: history)
        super.init(0, separator: true)
        _ = label(localizedString("Connectivity check"), x: 5, y: 9, width: 175, font: headingFont)
        status = label("", x: 180, y: 9, width: 95, align: .right)
        latency = label("", x: 5, y: 31, width: 135, color: .secondaryLabelColor)
        jitter = label("", x: 140, y: 31, width: 135, align: .right, color: .secondaryLabelColor)
        addSubview(self.history)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ checks: [Network_Connectivity]) -> Bool {
        let online = checks.last?.status == true
        latency.isHidden = !online
        jitter.isHidden = !online
        history.isHidden = checks.isEmpty
        guard !checks.isEmpty else {
            status.stringValue = localizedString("Checking…")
            return setHeight(32)
        }
        status.stringValue = localizedString(online ? "Online" : "Offline")
        if online {
            // Keep outages on the grid, but only successful replies have timings.
            let replies = checks.filter(\.status)
            func average(_ key: KeyPath<Network_Connectivity, Double>) -> Double {
                (replies.reduce(0) { $0 + $1[keyPath: key] } / Double(replies.count)).rounded(toPlaces: 2)
            }
            latency.setReading("\(localizedString("Latency"))  \(average(\.latency)) ms", size: 11)
            jitter.setReading("\(localizedString("Jitter"))  \(average(\.jitter)) ms", size: 11)
        }
        history.frame.origin.y = online ? 52 : 32
        history.historyUpdated()
        return setHeight(history.frame.maxY + 5)
    }
}
