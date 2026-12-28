import AppKit

private let styledWidgets: [(String, widget_t)] = [
    ("CPU", .barChart), ("RAM", .pieChart), ("Sensors", .stack), ("Network", .speed)
]

private func styleKey(_ module: String, _ type: widget_t) -> String {
    "Lowverhead.\(module).\(type.rawValue).style"
}

extension Store {
    public func applyFreshMenubarStyles() {
        // A successful Stats import skips the wizard. Reinstalling the service can also
        // reach first-run setup with an existing profile that has no style keys.
        guard !exist(key: "setupProcess"), !exist(key: "runAtLoginInitialized") else { return }
        for (module, type) in styledWidgets {
            let key = styleKey(module, type)
            if !exist(key: key) { set(key: key, value: true) }
        }
    }
}

final class MenubarStyle: NSObject {
    private let key: String
    private let module: String
    private let type: widget_t
    private(set) var enabled: Bool
    private var changed: (() -> Void)?

    init?(module: String, type: widget_t, preview: Bool, config: NSDictionary?) {
        guard styledWidgets.contains(where: { $0 == (module, type) }) else { return nil }
        // Leave the upstream widget picker thumbnails alone.
        if preview && config?["Lowverhead"] as? Bool != true { return nil }
        self.module = module
        self.type = type
        key = styleKey(module, type)
        enabled = preview || Store.shared.bool(key: key, defaultValue: false)
    }

    func addSwitch(to view: SettingsContainerView, changed: @escaping () -> Void) {
        self.changed = changed
        let control = NSSwitch()
        control.controlSize = .mini
        control.identifier = NSUserInterfaceItemIdentifier(key)
        control.target = self
        control.action = #selector(toggle)
        control.state = enabled ? .on : .off
        let label = type == .speed || type == .stack ? "Lowverhead · " + localizedString("Two rows") : "Lowverhead"
        control.setAccessibilityLabel(label)
        let components = NSStackView()
        let config: NSDictionary = ["Lowverhead": true, "Preview": ["Values": "44°,39°"]]
        if let sample = type.newView(module: module, config: config, icon: nil, preview: true) {
            let width = sample.widthAnchor.constraint(equalToConstant: sample.frame.width)
            sample.widthHandler = { [weak sample, weak width] in
                if let sample { width?.constant = sample.frame.width }
            }
            components.addArrangedSubview(sample)
            NSLayoutConstraint.activate([width, sample.heightAnchor.constraint(equalToConstant: sample.frame.height)])
        }
        components.addArrangedSubview(control)
        view.addArrangedSubview(PreferencesSection([
            PreferencesRow(label, component: components)
        ]))
    }

    @objc private func toggle(_ sender: NSSwitch) {
        enabled = sender.state == .on
        Store.shared.set(key: key, value: enabled)
        changed?()
    }
}

enum MenuDrawing {
    static func outline(_ path: NSBezierPath) {
        NSColor.labelColor.withAlphaComponent(0.5).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}
