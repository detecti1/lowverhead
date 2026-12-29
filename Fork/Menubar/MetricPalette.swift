import AppKit

/// Shared by the menu bar, popups, portal and previews. Each affected color picker
/// offers its own Lowverhead default alongside the standard and custom colors.
public enum MetricPalette {
    private static let teal = SColor(key: "lowverhead.teal", value: "Lowverhead",
                                     additional: NSColor(srgbRed: 48/255, green: 191/255, blue: 165/255, alpha: 1))
    private static let pink = SColor(key: "lowverhead.pink", value: "Lowverhead",
                                     additional: NSColor(srgbRed: 247/255, green: 79/255, blue: 158/255, alpha: 1))
    private static let blue = SColor(key: "lowverhead.blue", value: "Lowverhead",
                                     additional: NSColor(srgbRed: 0, green: 122/255, blue: 1, alpha: 1))
    private static let yellow = SColor(key: "lowverhead.yellow", value: "Lowverhead",
                                       additional: NSColor(srgbRed: 1, green: 198/255, blue: 0, alpha: 1))

    // Popup-only choices. Restoring one removes the preference so other CPU
    // views keep their original defaults and imported standard colors survive.
    public static let cpuUser = SColor(key: "lowverhead.cpu.user", value: "Lowverhead",
                                       additional: tint(light: 0x3286e7, dark: 0x65b1ff))
    public static let cpuSystem = SColor(key: "lowverhead.cpu.system", value: "Lowverhead",
                                         additional: tint(light: 0xe87567, dark: 0xff9586))

    private static func tint(light: Int, dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
    }

    static let byKey = Dictionary(uniqueKeysWithValues: [teal, pink, blue, yellow, cpuUser, cpuSystem].map { ($0.key, $0) })

    public static let efficiency = teal
    public static let performance = pink
    public static let superCore = blue
    public static let appMemory = blue
    public static let wired = pink
    public static let compressed = yellow
    public static let upload = pink
    public static let download = blue
    public static let history = blue

    // The former “Lowverhead” menu item saved a preset key even when restoring
    // the default. Retire only those exact choices before CPU views read them.
    public static func retireCPULoadPresets() {
        let presets = ["CPU_systemColor": pink, "CPU_userColor": blue, "CPU_chartColor": blue]
        for (key, preset) in presets where Store.shared.string(key: key, defaultValue: "") == preset.key {
            Store.shared.remove(key)
        }
    }
}
