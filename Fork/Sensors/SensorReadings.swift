import AppKit
import Kit

// Classification happens when the list changes. The catalog's numeric suffix
// identifies a reading even when earlier entries are absent or hidden.
struct SensorLayout {
    enum Group: String, CaseIterable {
        case efficiency = "CPU efficiency core "
        case performance = "CPU performance core "
        case superCore = "CPU super core "
        case gpu = "GPU "

        var title: String {
            switch self {
            case .efficiency: return localizedString("CPU efficiency group")
            case .performance: return localizedString("CPU performance group")
            case .superCore: return localizedString("CPU super group")
            case .gpu: return "GPU"
            }
        }
    }

    struct Probe {
        let key: String
        let number: Int
    }

    struct Metric {
        let chip: String
        let average: String
        let hottest: String?
    }

    var metrics: [Metric] = []
    var groups: [(Group, [Probe])] = []
    var fans: [Fan] = []
    var fastest: Fan?
    var temperatures: [String] = []
    var systemPower: String?
    var power: [String] = []
    var extra: [String] = []
    var electrical: [String] = []
    var names: [String: String] = [:]

    init(_ sensors: [Sensor_p]) {
        let keys = Set(sensors.map(\.key))
        for chip in ["CPU", "GPU"] {
            let average = "Average " + chip, hottest = "Hottest " + chip
            if keys.contains(average) {
                metrics.append(Metric(chip: chip, average: average, hottest: keys.contains(hottest) ? hottest : nil))
                names[average] = localizedString("Sensor mean", chip)
            }
            names[hottest] = localizedString("Sensor peak", chip)
        }
        var byGroup: [Group: [Probe]] = [:]
        for sensor in sensors {
            let key = sensor.key
            if names[key] == nil { names[key] = Self.caption(sensor) }
            switch sensor.type {
            case .fan:
                if let fan = sensor as? Fan {
                    if fan.isComputed { fastest = fan } else { fans.append(fan) }
                }
            case .temperature:
                if metrics.contains(where: { $0.average == key || $0.hottest == key }) { continue }
                if sensor.average, let group = Group.allCases.first(where: { sensor.name.hasPrefix($0.rawValue) }),
                   let number = Int(sensor.name.dropFirst(group.rawValue.count)) {
                    byGroup[group, default: []].append(Probe(key: key, number: number))
                    names[key] = "\(group.title) \(number)"
                } else {
                    temperatures.append(key)
                }
            case .power, .energy:
                switch key {
                case "PSTR": systemPower = key
                case "CPU Power", "GPU Power", "RAM Power", "ANE Power": power.append(key)
                default: extra.append(key)
                }
            case .voltage, .current: electrical.append(key)
            }
        }
        for group in Group.allCases {
            if let probes = byGroup[group] { groups.append((group, probes.sorted { $0.number < $1.number })) }
        }
        func ordered(_ keys: [String], _ order: [String]) -> [String] {
            order.filter(keys.contains) + keys.filter { !order.contains($0) }
        }
        temperatures = ordered(temperatures, ["TW0P", "TH0x", "TB1T", "TB2T", "TaLP", "TaRF"])
        power = ordered(power, ["CPU Power", "GPU Power", "RAM Power", "ANE Power"])
        extra = ordered(extra, ["PPBR", "PDTR", "Average System Total", "Total System Consumption"])
        electrical = ordered(electrical, ["VD0R", "VP0R", "ID0R", "IDBR"])
    }

    private static func caption(_ sensor: Sensor_p) -> String {
        switch sensor.name {
        case "Airport": return "Wi-Fi"
        case "CPU Power": return "CPU"
        case "GPU Power": return "GPU"
        case "RAM Power": return localizedString("Sensor memory")
        case "ANE Power": return "ANE"
        case "System Total": return localizedString("Sensor system power")
        case "Average System Total": return localizedString("Sensor average power")
        case "Total System Consumption": return localizedString("Sensor consumption")
        case "Battery 1": return localizedString("Battery") + " 1"
        case "Battery 2": return localizedString("Battery") + " 2"
        case "Airflow left": return localizedString("Sensor left airflow")
        case "Airflow right": return localizedString("Sensor right airflow")
        case "12V rail": return localizedString("Sensor 12V rail")
        case "DC In": return localizedString("Sensor DC input")
        case "Brightness": return localizedString("Sensor display")
        default: return localizedString(sensor.name)
        }
    }
}

enum SensorText {
    static func degrees(_ celsius: Double, unit: UnitTemperature) -> Double {
        unit == .fahrenheit ? celsius * 1.8 + 32 : celsius
    }

    static func number(_ value: Double, _ type: SensorType, unit: UnitTemperature) -> String {
        switch type {
        case .temperature: return String(format: "%.1f", degrees(value, unit: unit))
        case .voltage: return value >= 100 ? String(Int(value)) : String(format: "%.3f", value)
        case .power, .current, .energy: return value >= 100 ? String(Int(value)) : String(format: "%.2f", value)
        case .fan: return String(Int(value))
        }
    }

    static func reading(_ value: Double, _ type: SensorType, unit: UnitTemperature) -> String {
        let text = number(value, type, unit: unit)
        switch type {
        case .temperature: return text + unit.symbol
        case .power: return text + " W"
        case .current: return text + " A"
        case .voltage: return text + " V"
        case .energy: return text + " Wh"
        case .fan: return text + " RPM"
        }
    }
}

// Keep zero watts and stopped fans distinct from a missing reading.
extension Sensor_p {
    var panelValue: Double? {
        guard value.isFinite, (self as? Sensor)?.powerUnavailable != true else { return nil }
        if type == .fan && value == 1 { return nil }
        return value
    }
}

struct SensorSnapshot {
    let unit = UnitTemperature.current
    let readings: [String: Sensor_p]

    init(_ values: [Sensor_p]) {
        readings = Dictionary(values.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
    }

    func text(_ key: String) -> String {
        guard let sensor = readings[key], let value = sensor.panelValue else { return "—" }
        return SensorText.reading(value, sensor.type, unit: unit)
    }

    func temperature(_ value: Double?, suffix: String = "°") -> String {
        guard let value else { return "—" }
        return SensorText.number(value, .temperature, unit: unit) + suffix
    }
}
