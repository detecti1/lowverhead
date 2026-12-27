import AppKit

/// Only live status items participate. Settings previews can render even with no active display.
@MainActor
public final class MenuDisplay: NSObject {
    public static let shared = MenuDisplay()
    public nonisolated static let changed = Notification.Name("LowverheadMenuDisplayChanged")
    // A synchronous change notification during initialization can re-enter shared.
    public private(set) var asleep = MenuDisplay.allDisplaysAsleep()
    private let pending = NSHashTable<NSView>.weakObjects()
    private var sleepCheck: DispatchWorkItem?
    var pendingCount: Int { pending.count }

    private override init() {
        super.init()
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(screensDidSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(wake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(refresh), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func screensDidSleep() { confirmSleep(using: Self.allDisplaysAsleep) }

    func confirmSleep(using allAsleep: @escaping () -> Bool) {
        sleepCheck?.cancel()
        setAsleep(allAsleep())
        guard !asleep else { return }

        // The workspace notification can precede the CoreGraphics power transition.
        // Check once more, still requiring every online display to be asleep.
        let check = DispatchWorkItem { [weak self] in
            self?.sleepCheck = nil
            self?.setAsleep(allAsleep())
        }
        sleepCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: check)
    }

    @objc func wake() {
        sleepCheck?.cancel()
        setAsleep(false)
    }

    @objc private func refresh() { setAsleep(Self.allDisplaysAsleep()) }

    private static func allDisplaysAsleep() -> Bool {
        // Online displays include sleeping displays. An empty or changing list is inconclusive.
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return false }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count) + 1)
        var received: UInt32 = 0
        guard CGGetOnlineDisplayList(count + 1, &displays, &received) == .success, received == count else { return false }
        return displays.prefix(Int(count)).allSatisfy { CGDisplayIsAsleep($0) != 0 }
    }

    func deferDisplay(_ view: NSView) -> Bool {
        guard asleep else { return false }
        pending.add(view)
        return true
    }

    func setAsleep(_ value: Bool) {
        guard asleep != value else { return }
        asleep = value
        if !value {
            for view in pending.allObjects { view.needsDisplay = true }
            pending.removeAllObjects()
        }
        NotificationCenter.default.post(name: Self.changed, object: self)
    }
}
