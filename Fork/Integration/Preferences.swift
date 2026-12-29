/// Polling intervals in seconds when there is no saved preference.
public enum ReaderIntervalDefaults {
    public static let live = 1
    public static let diskCapacity = 10
    public static let diskSMART = 30
    public static let batteryStatus = 5
    public static let loadAverage = 15
    public static let connectivity = 1
}

extension Store {
    public func applyFreshDefaults() {
        // A successful import skips the wizard. Reinstalling the service can also
        // reach first-run setup with an existing profile.
        guard !exist(key: "setupProcess"), !exist(key: "runAtLoginInitialized") else { return }
        applyFreshMenubarStyles()
        let combined = "RAM_combinedProcesses"
        if !exist(key: combined) { set(key: combined, value: true) }
    }

    // File imports may originate from Stats. They cannot grant consent, transfer
    // credentials, change a fan mode, or skip local setup.
    static func portablePreferences(_ values: [String: Any]) -> [String: Any] {
        let localKeys: Set<String> = [
            "LowverheadCollectorReady", "setupProcess", "runAtLoginInitialized", "version", "update-interval",
            "telemetry_id", "access_token", "refresh_token", "Clock_ntpSync", "Clock_ntpEnabled",
            "Network_connectivityEnabled", "Sensors_fanControl", "Sensors_speed", "Sensors_fansSync"
        ]
        let localPrefixes = [
            "remote_", "Remote_", "updater_", "support_", "fan_",
            "Network_publicIP", "Network_notifications_publicIP"
        ]
        return values.filter { key, _ in
            !localKeys.contains(key) && !key.hasSuffix("_system_stats") && !localPrefixes.contains(where: key.hasPrefix)
        }
    }
}
