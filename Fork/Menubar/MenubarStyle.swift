import AppKit

/// One independent opt-in per supported module and widget, outside Stats' preference keys.
final class MenubarStyle: NSObject {
    private let key: String
    private let module: String
    private let type: widget_t
    private(set) var enabled: Bool
    private var changed: (() -> Void)?

    init?(module: String, type: widget_t, preview: Bool, config: NSDictionary?) {
        switch (module, type) {
        case ("CPU", .barChart), ("RAM", .pieChart), ("Sensors", .stack), ("Network", .speed): break
        default: return nil
        }
        // Leave the upstream widget picker thumbnails alone.
        if preview && config?["Lowverhead"] as? Bool != true { return nil }
        self.module = module
        self.type = type
        key = "Lowverhead.\(module).\(type.rawValue).style"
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
    static let pink = NSColor(srgbRed: 247/255, green: 79/255, blue: 158/255, alpha: 1)
    static let blue = NSColor(srgbRed: 0, green: 122/255, blue: 1, alpha: 1)
    static let yellow = NSColor(srgbRed: 1, green: 198/255, blue: 0, alpha: 1)

    static func outline(_ path: NSBezierPath) {
        NSColor.labelColor.withAlphaComponent(0.5).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}
