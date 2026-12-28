import Foundation
import Kit
@testable import Sensors

let list = Sensors_List()
var cpu = Sensor(key: "CPU Power", name: "CPU", group: .CPU, type: .power,
                 platforms: Platform.apple, isComputed: true, powerUnavailable: true)
let reading = SensorReading(cpu)

func check(_ ok: Bool, line: Int = #line) {
    if !ok { print("FAIL: sensor preview at line \(line)"); exit(1) }
}

func sample(_ watts: Double?) {
    // A missing interval can leave the previous numeric reading on the sensor.
    cpu.setPowerReading(watts)
    list.sensors = [cpu]
    guard let row = list.previewSensors.first, row.key == cpu.key else {
        print("FAIL: missing power removed the selected sensor")
        exit(1)
    }
    let point = reading.update(row, at: Date())
    let expected = watts.map { $0 / 100 }
    check(reading.value == watts && point?.value == expected && list.historyValues[cpu.key] == expected)
}

sample(nil)
check(reading.minimum == nil && reading.maximum == nil)
sample(12)
let peak = reading.format(reading.maximum)
sample(nil)
check(reading.format(reading.value) == "—" && peak != "—" && reading.format(reading.maximum) == peak)
sample(0)
check(reading.minimum == 0 && reading.maximum == 12)
check(reading.history.snapshot().compactMap { $0?.value } == [0.12, 0])
let power = SensorPowerReader()
check(power.systemEnergy(watts: 10, at: 1) == nil)
check(power.systemEnergy(watts: 10, at: 361)?.wattHours == 1)
check(power.systemEnergy(watts: nil, at: 362) == nil)
check(power.systemEnergy(watts: 30, at: 800) == nil)
let recovered = power.systemEnergy(watts: 30, at: 1160)
check(recovered?.wattHours == 4 && recovered?.averageWatts == 20)
let idle = power.systemEnergy(watts: 0, at: 1880)
check(idle?.wattHours == 4 && idle?.averageWatts == 10)
let source = LineChartData(capacity: 8)
for time in [0.0, 3, 6, 15] {
    source.append(DoubleValue(time, at: Date(timeIntervalSince1970: time)))
}
let restored = LineChartData(capacity: 600)
restored.restoreSnapshot(source.snapshot())
check(restored.snapshot().map { $0?.value } == [nil, nil, 0, 3, 6, nil, nil, 15])
let next = DoubleValue(18, at: Date(timeIntervalSince1970: 18))
restored.append(next)
source.append(next)
check(restored.snapshot().map { $0?.value } == source.snapshot().map { $0?.value })
print("Sensor preview preserved missing, peak and zero power across live and database samples")
