import Foundation
import Kit
@testable import Sensors

let list = Sensors_List()
var cpu = Sensor(key: "CPU Power", name: "CPU", group: .CPU, type: .power,
                 platforms: Platform.apple, isComputed: true, powerUnavailable: true)

// A missing interval can leave the previous numeric reading on the sensor.
cpu.value = 12
list.sensors = [cpu]
guard list.previewSensors.isEmpty && list.historyValues.isEmpty else {
    print("FAIL: unavailable power entered preview history")
    exit(1)
}

cpu.powerUnavailable = false
for watts in [0.0, 12.0] {
    cpu.value = watts
    list.sensors = [cpu]
    guard list.historyValues[cpu.key] == watts / 100 else {
        print("FAIL: lost a valid power reading")
        exit(1)
    }
}
print("Sensor preview passed for unavailable, zero and resumed power")
