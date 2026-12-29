import AppKit
@testable import Kit
@testable import StatsNet

func checkNetworkPopup() throws {
    let store = Store.shared
    store.set(key: "Network_processes", value: 8)
    store.set(key: "Network_interfaceDetails", value: true)
    defer {
        for key in ["processes", "interfaceDetails", "connectivityEnabled", "speedUnit", "base", "reverseOrder"] {
            store.remove("Network_" + key)
        }
    }
    let popup = StatsNet.Popup(.network)
    func views(_ view: NSView) -> [NSView] {
        view.subviews.filter { !$0.isHidden }.flatMap { [$0] + views($0) }
    }
    func text(_ value: String) -> NSTextField? {
        views(popup).compactMap { $0 as? NSTextField }.first { $0.stringValue == value }
    }
    func button(_ hint: String) -> NSButton {
        guard let control = views(popup).compactMap({ $0 as? NSButton }).first(where: { $0.toolTip == localizedString(hint) })
        else { fail("Missing network action " + hint) }
        return control
    }
    func refresh() {
        flush()
        popup.appear()
        popup.layoutSubtreeIfNeeded()
    }

    var sample = Network_Usage(total: Bandwidth(upload: 1_800_000_000, download: 8_410_000_000),
                               laddr: Network_addr(v4: "192.0.2.24"), dns: ["192.0.2.1"],
                               interface: Network_interface(status: true, displayName: "Wi-Fi", BSDName: "en0",
                                                            address: "02:00:00:00:00:01", transmitRate: 1200),
                               connectionType: .wifi, wifiDetails: Network_wifi(standard: "802.11ax", channel: "40 (5 GHz, 80 MHz)"),
                               wifiLocationAuthorization: .notDetermined)
    for i in 0..<180 {
        let t = Double(i)
        let up = 12_000 + 110_000 * (1 + cos(t / 2)) + 3_000_000 * pow(abs(sin(t / 23)), 10)
        let down = 900_000 + 1_600_000 * sin(t / 2) + 16_000_000 * pow(abs(cos(t / 29 + 1)), 4)
        sample.bandwidth = Bandwidth(upload: Int64(up), download: Int64(abs(down)))
        popup.usageCallback(sample)
    }
    sample.bandwidth = Bandwidth(upload: 2_460_000, download: 18_700_000)
    popup.usageCallback(sample)
    flush()
    popup.prepareForDisplay()
    refresh()
    guard text(localizedString("Sampling…")) == nil, text(localizedString("Connectivity check")) == nil,
          text("192.0.2.24")?.isSelectable == true else { fail("Initial network state") }
    let initial = popup.frame.height
    let interfaceY = button("Details").convert(button("Details").bounds, to: popup).midY
    func checkPosition() {
        let details = button("Details")
        guard popup.frame.height == initial, details.convert(details.bounds, to: popup).midY == interfaceY else {
            fail("Network ranking moved the interface action")
        }
    }
    try capturePanels([popup], dark: false, name: "network-sampling-light")
    try capturePanels([popup], dark: true, name: "network-sampling-dark")
    guard button("Details").title.isEmpty else { fail("Disclosure obscures interface status") }
    var requests = 0
    popup.locationPermissionAction = { requests += 1 }
    guard let permission = views(popup).compactMap({ $0 as? NSButton }).first(where: {
        $0.title == localizedString("Allow access to Wi-Fi details")
    }) else { fail("Missing Wi-Fi access action") }
    permission.performClick(nil)
    guard requests == 1 else { fail("Wi-Fi action did not reach the reader") }

    let names = ["Browser", "Cloud Drive", "Music", "Messages", "Mail", "Terminal", "Photos", "Background Network Helper"]
    let rates = [(165, 12400), (1820, 3600), (18, 1500), (308, 652), (107, 342), (26, 100), (21, 82), (5, 9)]
    let processes = names.enumerated().map { i, name in
        Network_Process(pid: -100 - i, name: name, download: rates[i].1 * 1000, upload: rates[i].0 * 1000)
    }
    popup.processCallback(processes)
    refresh()
    try capturePanels([popup], dark: false, name: "network-light")
    func aligned(_ value: NSTextField, _ label: String) -> Bool {
        let x = value.convert(value.bounds, to: popup).maxX
        return views(popup).compactMap { $0 as? NSTextField }.contains {
            $0.stringValue == label && $0.convert($0.bounds, to: popup).maxX == x
        }
    }
    checkPosition()
    guard text(localizedString("Sampling…")) == nil,
          let up = text("165 KB/s"), let down = text("12.4 MB/s"), up.frame.maxX < down.frame.maxX,
          aligned(up, "↑ " + localizedString("Uploading")), aligned(down, "↓ " + localizedString("Downloading"))
    else { fail("Network upload and download columns") }
    for key in ["Total upload", "Total download", "Local IP", "Network name", "Channel", "Physical address"] {
        guard let caption = text(localizedString(key)), caption.bounds.width >= min(66, caption.intrinsicContentSize.width)
        else { fail("Truncated network caption " + key) }
    }
    let expanded = popup.frame.height
    button("Details").performClick(nil)
    guard popup.frame.height < expanded, text("802.11ax") == nil, text("192.0.2.24") != nil else { fail("Interface collapse") }
    try capturePanels([popup], dark: true, name: "network-dark")
    let settings = popup.settings()!
    guard let reverse = views(settings).compactMap({ $0 as? NSSwitch }).first else { fail("Missing reverse order control") }
    reverse.performClick(nil)
    try capturePanels([popup], dark: false, name: "network-reversed")
    guard let upPeak = text("↑ 3.2 MB/s"), let downPeak = text("↓ 18.7 MB/s"),
          upPeak.convert(upPeak.bounds, to: popup).midY < downPeak.convert(downPeak.bounds, to: popup).midY,
          aligned(up, "↑ " + localizedString("Uploading")) else { fail("Inverting the chart mixed up directions") }
    popup.releaseContent()
    popup.processCallback([]) // Last consumer stopped.
    flush()
    popup.prepareForDisplay()
    refresh()
    guard text("802.11ax") == nil, text("165 KB/s") != nil else { fail("Network popup replay") }
    button("Details").performClick(nil)
    guard text("802.11ax") != nil, text("192.0.2.1") != nil else { fail("Interface expansion") }
    popup.processCallback(Array(processes.prefix(3)))
    refresh()
    checkPosition()
    guard text("Music") != nil, text("Messages") == nil else { fail("Partial ranking kept stale rows") }
    var expired = processes
    for index in expired.indices { expired[index].time = Date(timeIntervalSinceNow: -4) }
    popup.releaseContent()
    popup.processCallback(expired)
    flush()
    popup.prepareForDisplay()
    refresh()
    checkPosition()
    guard text("Browser") == nil else { fail("Expired ranking on reopen") }

    // Exercise the reader's actual status mapping, including recovery after an error.
    let reader = StatsNet.ProcessReader(.network)
    reader.setInterval(30)
    reader.unlock()
    func expectResult(_ result: @escaping () throws -> [RankingService.Entry], name: String?) {
        reader.fetch = { _, _, _, _ in try result() }
        var received = false
        reader.callbackHandler = { popup.processCallback($0 ?? []); received = true }
        if reader.active { reader.read() } else { reader.start() }
        let deadline = Date(timeIntervalSinceNow: 2)
        while !received && Date() < deadline { flush() }
        refresh()
        checkPosition()
        guard received else { fail("Missing network result") }
        if let name {
            guard text(name) != nil else { fail("Missing live process") }
        } else {
            guard text("Browser") == nil, text(RankingService.header(.network)) != nil else { fail("Missing error or stale rows") }
        }
    }
    let success = { [RankingService.Entry(pid: -100, name: "Browser", usage: 0, read: 7, write: 11)] }
    expectResult(success, name: "Browser")
    // The settings preview keeps this 30 s reader active while the popup is closed.
    popup.releaseContent()
    popup.processCallback(expired)
    flush()
    reader.start()
    popup.prepareForDisplay()
    refresh()
    guard text("Browser") != nil else { fail("Discarded active network preview sample") }
    reader.stop()
    refresh()
    guard text("Browser") == nil else { fail("Old network sample survived preview closure") }
    expectResult(success, name: "Browser")
    expectResult({ throw CocoaError(.xpcConnectionInterrupted) }, name: nil)
    try capturePanels([popup], dark: false, name: "network-unavailable")
    expectResult(success, name: "Browser")
    expectResult({ [] }, name: nil)
    expectResult(success, name: "Browser")
    reader.stop()
    refresh()
    guard text("Browser") != nil else { fail("Stop discarded recent display") }
    var unitEdge: CGFloat?
    for bytes: Int64 in [0, 111_000, 888_000, 999_000, 1_000_000, 9_900_000, 10_000_000] {
        sample.bandwidth.upload = bytes
        popup.usageCallback(sample)
        flush()
        let (value, unit) = Units(bytes: bytes).getReadableTuple()
        guard let number = text(value), let suffix = text(unit),
              number.intrinsicContentSize.width <= number.bounds.width,
              number.frame.maxX <= suffix.frame.minX,
              unitEdge == nil || suffix.frame.minX == unitEdge else { fail("Network speed alignment") }
        unitEdge = suffix.frame.minX
    }
    store.set(key: "Network_speedUnit", value: SizeUnit.KB.key)
    store.set(key: "Network_base", value: "bit")
    popup.usageCallback(sample)
    refresh()
    guard text("Kb/s") != nil else { fail("Missing fixed bit rate") }
    button("Reset").performClick(nil)
    guard text(Units(bytes: 0).getReadableMemory()) != nil else { fail("Reset did not clear totals") }
    sample.connectionType = .ethernet
    sample.interface = Network_interface(status: true, displayName: "Ethernet", BSDName: "en1", transmitRate: 0)
    sample.dns = ["192.0.2.7", "192.0.2.8"]
    sample.laddr = Network_addr(v6: "2001:db8::24")
    sample.processBandwidthUnavailable = true
    popup.usageCallback(sample)
    popup.processCallback([])
    refresh()
    guard text("802.11ax") == nil, text("192.0.2.8") != nil, text("2001:db8::24") != nil,
          text("0 Mbps") != nil, text("—") != nil, text("165 KB/s") == nil else { fail("Stale Wi-Fi, speed or process values") }
    store.set(key: "Network_processes", value: 0)
    popup.numberOfProcessesUpdated()
    ConnectivityReader.enabled = true
    popup.connectivityCallback(nil)
    refresh()
    guard text(localizedString("Top processes")) == nil, text(localizedString("Checking…")) != nil else { fail("Pending check") }
    popup.connectivityCallback(Network_Connectivity(status: true, latency: 12, jitter: 1.2))
    refresh()
    try capturePanels([popup], dark: false, name: "network-online")
    let online = popup.frame.height
    guard text(localizedString("Online")) != nil else { fail("Missing connectivity result") }
    popup.connectivityCallback(Network_Connectivity(status: false, latency: 3000, jitter: 999))
    refresh()
    guard text(localizedString("Offline")) != nil, popup.frame.height < online else { fail("Stale latency") }
    popup.connectivityCallback(Network_Connectivity(status: true, latency: 16, jitter: 2.8))
    refresh()
    guard text(localizedString("Latency") + "  14.0 ms") != nil,
          text(localizedString("Jitter") + "  2.0 ms") != nil else { fail("Offline samples skewed recovery") }
    ConnectivityReader.enabled = false
    popup.connectivityCallback(nil)
    refresh()
    guard text(localizedString("Connectivity check")) == nil else { fail("Disabled connectivity section") }
    popup.releaseContent()

    // Exercise the real window callback without displaying or activating the test window.
    store.set(key: "Network_processes", value: 8)
    let live = StatsNet.Popup(.network)
    let window = PopupWindow(title: localizedString("Network"), module: .network, view: live) { _ in }
    live.prepareForDisplay()
    window.setFrameTopLeftPoint(NSPoint(x: 8, y: NSScreen.main?.visibleFrame.maxY ?? 800))
    let before = window.frame
    live.processCallback([Network_Process(pid: -1, name: "Current", download: 123, upload: 456)])
    flush()
    guard window.frame == before, views(live).contains(where: { ($0 as? NSTextField)?.stringValue == "Current" }) else {
        fail("First live network ranking failed to render in place")
    }
    live.releaseContent()
    print("Network popup passed asymmetric ranking, replay, Wi-Fi permission, interface and connectivity transitions")
}
