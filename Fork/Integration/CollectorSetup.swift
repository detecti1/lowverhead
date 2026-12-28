import Cocoa
import CryptoKit
import Kit

enum CollectorSetup {
    private static let app = Bundle.main
    private static let ready = "LowverheadCollectorReady"
    static func text(_ english: String, _ chinese: String) -> String {
        app.preferredLocalizations.first?.hasPrefix("zh") == true ? chinese : english
    }

    private enum Failure: Error { case invalidBundle, invalidSignature, installationFailed(String) }

    // Diagnostics run before initializing AppKit, modules or the shared Store.
    static func dispatchCLI() {
        guard app.bundleIdentifier == "local.lowverhead.app", geteuid() != 0 else {
            fputs("Use the application produced by Fork/build.sh as a regular user.\n", stderr)
            exit(2)
        }
        guard let option = CommandLine.arguments.dropFirst().first, option.hasPrefix("--collector-") else { return }
        do {
            switch option {
            case "--collector-check": try RankingService.ping()
            case "--collector-verify": try RankingService.verify()
            case "--collector-preflight": try manage("preflight")
            case "--collector-install":
                // A compatible, trusted service survives normal app upgrades.
                // The explicit Repair action in Settings can still replace it.
                if (try? RankingService.ping()) != nil {
                    print("Reusing the installed collector")
                } else {
                    try manage("install")
                }
            case "--collector-uninstall":
                try manage("remove")
                Store.shared.remove(ready)
            default: exit(2)
            }
            print("\(option) OK")
            exit(0)
        } catch {
            fputs("\(option) failed: \(error)\n", stderr)
            exit(1)
        }
    }

    private static func manage(_ action: String) throws {
        var code: SecCode?
        var signed: SecStaticCode?
        var details: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSCheckNestedCode | kSecCSStrictValidate | kSecCSCheckAllArchitectures)
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &signed) == errSecSuccess, let signed,
              SecStaticCodeCheckValidity(signed, flags, nil) == errSecSuccess,
              SecCodeCopySigningInformation(signed, SecCSFlags(rawValue: kSecCSSigningInformation), &details) == errSecSuccess,
              let chain = (details as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = chain.first,
              let pin = app.object(forInfoDictionaryKey: "LowverheadSigningCertificate") as? String,
              let resource = app.url(forResource: "manage-collector", withExtension: "sh"),
              let digest = app.object(forInfoDictionaryKey: "LowverheadCollectorSHA256") as? String,
              let installer = app.object(forInfoDictionaryKey: "LowverheadInstallerSHA256") as? String
        else { throw Failure.invalidSignature }

        let helper = app.bundleURL.appendingPathComponent("Contents/Helpers/LowverheadCollector")
        let script = try Data(contentsOf: resource)
        func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
        // Match the actual signing leaf to the pin sealed in Info.plist.
        guard hex(Insecure.SHA1.hash(data: SecCertificateCopyData(leaf) as Data)) == pin,
              hex(SHA256.hash(data: script)) == installer,
              try hex(SHA256.hash(data: Data(contentsOf: helper))) == digest,
              let body = String(data: script, encoding: .utf8) else { throw Failure.invalidBundle }
        if action == "preflight" { return }

        // Pass the checked bytes directly. Never ask root to source a file at a writable path.
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", """
        on run args
            set cmd to "/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin /bin/bash -c " & quoted form of item 1 of args & " Lowverhead"
            repeat with i from 2 to 6
                set cmd to cmd & " " & quoted form of item i of args
            end repeat
            return do shell script cmd with administrator privileges
        end run
        """, body, action, String(getuid()), app.bundlePath, pin, digest]
        let pipe = Pipe()
        task.standardError = pipe
        try task.run()
        let message = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            throw Failure.installationFailed(String(decoding: message.prefix(500), as: UTF8.self))
        }
        if action == "install" { try RankingService.ping() }
    }

    private static func ask(_ title: String, _ details: String, _ buttons: [String]) -> Int {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        buttons.forEach { alert.addButton(withTitle: $0) }
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }

    private static var explanation: String {
        text("CPU, memory, disk, battery and network rankings and process-based traffic totals need a read-only system service. macOS will request administrator approval. The service starts on demand. Only the installing account can use it, through compatible builds with the same app identifier and signing certificate. You can remove it in Settings.",
             "CPU、内存、磁盘、电池、网络排行及按进程汇总的流量需要只读系统服务。macOS 会请求管理员授权。服务按需启动。只有安装服务的账户才能通过应用标识和签名证书均匹配的兼容版本使用它。你可以在设置中卸载服务。")
    }

    // Inspect local preferences before consent without constructing or starting modules.
    private static func showSettings() {
        let store = Store.shared
        func state(_ key: String) -> String {
            store.bool(key: key, defaultValue: false) ? text("On", "开") : text("Off", "关")
        }
        let intervals = [ModuleType.CPU, .RAM, .GPU, .sensors].map { module in
            let name = module.stringValue
            let seconds = store.int(key: "\(name)_updateInterval", defaultValue: ReaderIntervalDefaults.live)
            return "\(localizedString(name))  \(seconds) s"
        }
        let details = [
            text("Connectivity checks", "连通性检测") + "  " + state("Network_connectivityEnabled"),
            text("NTP sync", "NTP 同步") + "  " + state("Clock_ntpEnabled"),
            "", text("Refresh intervals", "刷新间隔")
        ] + intervals
        _ = ask(text("Current local settings", "当前本机设置"), details.joined(separator: "\n"), [text("Back", "返回")])
    }

    static func prepare() -> Bool {
        let store = Store.shared
        if !store.bool(key: ready, defaultValue: false) {
            while (try? RankingService.ping()) == nil {
                let choice = ask(text("Set up Lowverhead", "设置 Lowverhead"), explanation,
                                 [text("Install and verify", "安装并验证"), text("View settings", "查看设置"), text("Quit", "退出")])
                if choice == 1 {
                    showSettings()
                    continue
                }
                guard choice == 0 else { return false }
                if perform("install") { break }
            }
            if let source = UserDefaults.standard.persistentDomain(forName: "eu.exelban.Stats"), !source.isEmpty,
               !store.exist(key: "setupProcess") {
                let choice = ask(text("Preferences", "偏好设置"),
                                 text("Copy preferences once? Stats stays unchanged. Accounts, network consent and helper settings are excluded.",
                                      "是否复制一次 Stats 偏好设置？原配置保持不变。不会复制账户、联网授权或特权服务设置。"),
                                 [text("Start fresh", "全新开始"), text("Copy from Stats", "从 Stats 复制")])
                if choice == 1 { store.copyStatsPreferences(source) }
            }
            store.applyFreshMenubarStyles()
            store.set(key: ready, value: true)
        } else {
            DispatchQueue.global(qos: .utility).async {
                do { try RankingService.ping() } catch {
                    DispatchQueue.main.async {
                        let info = text("Process rankings are unavailable. Other monitoring continues. You can repair the service now or later in Settings.",
                                        "进程排行暂时不可用。其他监控仍会继续。可以立即修复服务，也可以稍后在设置中修复。")
                        if ask("Lowverhead", info, [text("Repair", "修复"), text("Later", "稍后")]) == 0 {
                            _ = perform("install")
                        }
                    }
                }
            }
        }
        return true
    }

    static func repair() {
        if ask("Lowverhead", explanation, [text("Repair", "修复"), text("Cancel", "取消")]) == 0 {
            _ = perform("install")
        }
    }

    static func remove() {
        let message = text("Remove the read-only service and quit Lowverhead? You will need to install it again on next launch.",
                           "卸载只读采集服务并退出 Lowverhead？下次启动时需要重新安装。")
        if ask("Lowverhead", message, [text("Cancel", "取消"), text("Uninstall", "卸载")]) == 1 && perform("remove") {
            Store.shared.remove(ready)
            NSApp.terminate(nil)
        }
    }

    private static func perform(_ action: String) -> Bool {
        // Keep the main run loop responsive while macOS displays its authorization dialog.
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 48), styleMask: [.titled],
                            backing: .buffered, defer: false)
        panel.title = text("Lowverhead system service", "Lowverhead 系统服务")
        let indicator = NSProgressIndicator(frame: NSRect(x: 20, y: 14, width: 280, height: 20))
        panel.contentView?.addSubview(indicator)
        indicator.startAnimation(nil)
        panel.center()
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try manage(action) }
            DispatchQueue.main.async {
                switch result {
                case .success: NSApp.stopModal(withCode: .OK)
                case .failure(let error):
                    panel.subtitle = String(describing: error)
                    NSApp.stopModal(withCode: .cancel)
                }
            }
        }
        let result = NSApp.runModal(for: panel)
        panel.orderOut(nil)
        if result == .OK { return true }
        _ = ask(text("Could not update the service", "无法更新采集服务"), panel.subtitle, ["OK"])
        return false
    }
}
