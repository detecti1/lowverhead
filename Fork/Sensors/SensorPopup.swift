import AppKit
import Kit

// The popup owns the controls only while open. Its samples survive closing,
// filtering and unit changes, including sensors without a visible row.
final class SensorPopupContent {
    private(set) var histories: [String: LineChartData] = [:]
    private var latest: [Sensor_p] = []
    private var pending = false
    private weak var panel: SensorPanel?

    func setCatalog(_ sensors: [Sensor_p]) {
        latest = sensors
        let keys = Set(sensors.map(\.key))
        histories = histories.filter { keys.contains($0.key) }
    }

    func install(in popup: Popup, sensors: [Sensor_p], showUnknown: Bool, format: FanValue) {
        panel?.removeFromSuperview()
        let visible = sensors.filter { (showUnknown || $0.group != .unknown) && $0.popupState }
        for sensor in visible where sensor.type != .fan && histories[sensor.key] == nil {
            histories[sensor.key] = LineChartData(capacity: 120)
        }
        let panel = SensorPanel(sensors: visible, readings: latest, histories: histories, format: format)
        pending = false
        self.panel = panel
        panel.onResize = { [weak popup] in popup?.resizeToFitContent() }
        popup.addSection(panel)
        popup.resizeToFitContent()
    }

    func record(_ values: [Sensor_p], at date: Date) {
        for case let sensor as Sensor in values {
            guard let value = sensor.panelValue else { continue }
            // Keep fractional Celsius values so switching units also converts past readings.
            let point = DoubleValue(value / 100, at: date)
            if histories[sensor.key] == nil { histories[sensor.key] = LineChartData(capacity: 120) }
            histories[sensor.key]?.append(point)
        }
        latest = values
        pending = true
    }

    func refresh() {
        // Preparing and presenting the same popup both call appear().
        guard let panel, pending || panel.unit != UnitTemperature.current else { return }
        pending = false
        panel.update(latest)
    }
}

extension Popup {
    func usageCallback(_ values: [Sensor_p], at date: Date = Date()) {
        DispatchQueue.main.async {
            self.sensorContent.record(values, at: date)
            if self.contentLoaded && self.window?.isVisible == true { self.appear() }
        }
    }
}
