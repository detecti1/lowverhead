import AppKit

/// One independent opt-in per supported module and widget, outside Stats' preference keys.
final class MenubarStyle: NSObject {
    private let key: String
    private(set) var enabled: Bool
    private var changed: (() -> Void)?

    init(module: String, type: widget_t) {
        key = "Lowverhead.\(module).\(type.rawValue).style"
        enabled = Store.shared.bool(key: key, defaultValue: false)
    }

    func addSwitch(to view: SettingsContainerView, changed: @escaping () -> Void) {
        self.changed = changed
        let control = NSSwitch()
        control.controlSize = .mini
        control.identifier = NSUserInterfaceItemIdentifier(key)
        control.target = self
        control.action = #selector(toggle)
        control.state = enabled ? .on : .off
        control.setAccessibilityLabel("Lowverhead")
        view.addArrangedSubview(PreferencesSection([
            PreferencesRow("Lowverhead", component: control)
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
