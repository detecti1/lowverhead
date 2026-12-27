import Foundation
import IOKit.ps
import Kit

extension DevicesReader {
    // Use the same system reporter as SPBluetoothDataType. Its setter writes the
    // exported keys, including device_not_connected instead of the raw device_paired.
    static func deviceReport() -> [String: Any] {
        let selector = NSSelectorFromString("setBluetoothDevicesDicts:")
        if let reporterType = Bundle(path: "/System/Library/SystemProfiler/SPBluetoothReporter.spreporter")?.principalClass as? NSObject.Type,
           reporterType.instancesRespond(to: selector) {
            let report = NSMutableDictionary()
            _ = reporterType.init().perform(selector, with: report)
            return report as? [String: Any] ?? [:]
        }

        // The reporter is a private plug-in. Only use the CLI on systems without
        // that interface. An empty native report is a valid snapshot.
        guard let result = process(path: "/usr/sbin/system_profiler", arguments: ["SPBluetoothDataType", "-json"], timeout: 10),
              let json = try? JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any],
              let reports = json["SPBluetoothDataType"] as? [[String: Any]] else { return [:] }
        return reports.first ?? [:]
    }

    static func profilerDevices(from report: [String: Any]) -> ([bleDevice], [String]) {
        typealias Rows = [[String: [String: Any]]]
        let keys = ["device_batteryLevelCase", "device_batteryLevelLeft", "device_batteryLevelRight",
                    "Left Battery Level", "Right Battery Level", "device_batteryLevelMain"]
        var list: [bleDevice] = []
        for row in report["device_connected"] as? Rows ?? [] {
            for (name, fields) in row {
                guard let address = fields["device_address"] as? String else { continue }
                let levels = keys.compactMap { key -> KeyValue_t? in
                    guard let value = fields[key] as? String else { return nil }
                    return KeyValue_t(key: key, value: value.replacingOccurrences(of: "%", with: ""))
                }
                list.append(bleDevice(name: name, address: address.replacingOccurrences(of: ":", with: "-").lowercased(), batteryLevel: levels))
            }
        }
        let disconnected = (report["device_not_connected"] as? Rows ?? []).flatMap { row in
            row.values.compactMap { ($0["device_address"] as? String)?.replacingOccurrences(of: ":", with: "-").lowercased() }
        }
        return (list, disconnected)
    }

    // IOPSCopyPowerSourcesInfo excludes accessories. Resolve the private typed
    // variant at runtime so a missing symbol cannot prevent the app from loading.
    static func powerSources() -> [[String: Any]] {
        typealias CopyByType = @convention(c) (CInt) -> Unmanaged<CFTypeRef>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOPSCopyPowerSourcesByType") else {
            error("IOPSCopyPowerSourcesByType is unavailable")
            return []
        }
        let copyByType = unsafeBitCast(symbol, to: CopyByType.self)
        let allSources: CInt = 0 // kIOPSSourceAll, as used by pmset -g accps
        guard let info = copyByType(allSources)?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            error("Unable to read accessory power sources")
            return []
        }
        return sources.compactMap { IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any] }
    }
}
