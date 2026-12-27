import Foundation
import CoreBluetooth
import Kit
@testable import Bluetooth

func fail(_ message: String, line: UInt = #line) -> Never {
    fputs("Bluetooth check failed at line \(line). \(message)\n", stderr)
    exit(EXIT_FAILURE)
}

func check(_ condition: Bool, _ message: String = "Unexpected result", line: UInt = #line) {
    if !condition { fail(message, line: line) }
}

// Cover multi-device and grouped output even when those accessories are absent.
let report = DevicesReader.profilerDevices(from: [
    "device_connected": [
        ["Speaker": ["device_address": "AA:01", "device_batteryLevelMain": "0%"]],
        ["Earbuds": ["device_address": "BB:02", "device_batteryLevelCase": "78%",
                     "device_batteryLevelRight": "15%", "device_batteryLevelLeft": "14%"]]
    ],
    "device_not_connected": [["Keyboard": ["device_address": "CC:03"]]]
])
check(report.0.map(\.address) == ["aa-01", "bb-02"] && report.1 == ["cc-03"])
check(report.0.map(\.name) == ["Speaker", "Earbuds"])
check(report.0[0].batteryLevel.map(\.value) == ["0"])
check(report.0[1].batteryLevel.map(\.value) == ["78", "14", "15"])

let grouped = DevicesReader.accessoryLevels(from: [
    ["Name": "Case", "Current Capacity": 72, "Accessory Identifier": "box", "Group Identifier": "g",
     "Part Identifier": "Case", "Power Source State": "AC Power"],
    ["Name": "Earbuds", "Current Capacity": 47, "Accessory Identifier": "pair", "Group Identifier": "g",
     "Part Identifier": "Combined", "Combined Parts": [
        ["Part Identifier": "Left", "Current Capacity": 46, "Is Charging": false],
        ["Part Identifier": "Right", "Current Capacity": 48, "Is Charging": true]
     ]]
])
check(grouped.count == 1 && grouped[0].name == "Earbuds" && grouped[0].address == "pair")
let parts = grouped[0].batteryLevel
check(parts.map(\.key) == ["case", "left", "right"] && parts.map(\.value) == ["72", "46", "48"])
check(parts.map { $0.additional as? String } == ["charging", "discharging", "charging"])

// Compare actual inputs to the reader without writing identifiers to logs or disk.
func accessories(_ sources: [[String: Any]]) -> NSArray {
    let fields = ["Name", "Accessory Identifier", "Current Capacity", "Part Identifier", "Group Identifier",
                  "Accessory Category", "Is Charging", "Power Source State", "Vendor ID", "Product ID", "Combined Parts"]
    return sources.filter { $0["Accessory Identifier"] != nil }.map { entry in
        entry.filter { fields.contains($0.key) }
    } as NSArray
}

func originalAccessories() -> NSArray {
    guard let xml = process(path: "/usr/bin/pmset", arguments: ["-g", "accps", "-xml"], timeout: 10)
        else { fail("pmset did not return a snapshot") }
    let sources = xml.components(separatedBy: "<?xml").dropFirst().map { chunk -> [String: Any] in
        guard let dict = try? PropertyListSerialization.propertyList(from: Data(("<?xml" + chunk).utf8), format: nil) as? [String: Any]
            else { fail("Invalid power source property list") }
        return dict
    }
    return accessories(sources)
}

func childrenMilliseconds() -> Double {
    var usage = rusage()
    check(getrusage(RUSAGE_CHILDREN, &usage) == 0)
    func ms(_ t: timeval) -> Double { Double(t.tv_sec) * 1000 + Double(t.tv_usec) / 1000 }
    return ms(usage.ru_utime) + ms(usage.ru_stime)
}

func measured<T>(_ label: String, native: Bool, _ read: () -> T) -> T {
    let children = childrenMilliseconds()
    let cpu = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
    let start = DispatchTime.now().uptimeNanoseconds
    let result = read()
    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    let own = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - cpu) / 1e6
    let child = childrenMilliseconds() - children
    print(label, String(format: "ms wall=%.3f self=%.3f children=%.3f", elapsed, own, child))
    if native { check(child == 0, "Unexpected child process activity") }
    return result
}

for _ in 1...5 {
    let native = measured("IOPS", native: true) { accessories(DevicesReader.powerSources()) }
    let reference = measured("pmset", native: false, originalAccessories)
    check(native == reference, "Accessory snapshot differs. Repeat with stable devices and charge levels.")
    print("Matching accessory records", native.count)
}

guard let reporter = Bundle(path: "/System/Library/SystemProfiler/SPBluetoothReporter.spreporter")?.principalClass as? NSObject.Type,
      reporter.instancesRespond(to: NSSelectorFromString("setBluetoothDevicesDicts:")) else {
    fail("Native reporter unavailable. Reader will use the compatibility path.")
}
print("Native reporter available")
guard CBManager.authorization == .allowedAlways else {
    print("SKIP live Bluetooth comparison. No existing authorization.")
    exit(0)
}
let native = measured("SPBluetoothReporter", native: true) { DevicesReader.profilerDevices(from: DevicesReader.deviceReport()) }
let reference = measured("system_profiler", native: false) {
    guard let json = process(path: "/usr/sbin/system_profiler", arguments: ["SPBluetoothDataType", "-json"], timeout: 10),
          let result = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
          let data = (result["SPBluetoothDataType"] as? [[String: Any]])?.first else {
        fail("system_profiler did not return a snapshot")
    }
    return DevicesReader.profilerDevices(from: data)
}
check(native.1 == reference.1 && native.0.count == reference.0.count)
for (a, b) in zip(native.0, reference.0) {
    check(a.name == b.name && a.address == b.address)
    check(a.batteryLevel.map(\.key) == b.batteryLevel.map(\.key))
    check(a.batteryLevel.map(\.value) == b.batteryLevel.map(\.value))
}
print("Matching connected/disconnected records", native.0.count, native.1.count)
