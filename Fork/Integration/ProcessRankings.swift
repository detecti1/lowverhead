import Cocoa
@_implementationOnly import CollectorClient

public enum RankingService {
    private static let client = CollectorClient(
        signingCertificate: Bundle.main.object(forInfoDictionaryKey: "LowverheadSigningCertificate") as? String ?? ""
    )

    public static func ping() throws { try client.ping() }

    public static func networkSample() throws -> (count: Int, download: Int64, upload: Int64, uptime: TimeInterval) {
        try client.networkSample()
    }

    // The daemon returns only IDs and counters. Resolve display names locally for the visible rows.
    private static func name(_ pid: Int32) -> String {
        if pid == 0 { return "kernel_task" }
        if let name = NSRunningApplication(processIdentifier: pid)?.localizedName { return name }
        var buffer = [CChar](repeating: 0, count: 256)
        if proc_name(pid, &buffer, UInt32(buffer.count)) > 0 { return String(cString: buffer) }
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout.size(ofValue: info)
        if sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 {
            return withUnsafeBytes(of: &info.kp_proc.p_comm) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
        }
        return "PID \(pid)"
    }

    public struct Entry {
        public let pid: Int
        public let name: String
        public let usage: Double
        public let read, write: Int
    }

    fileprivate static func sample(_ module: ModuleType, token: UUID, limit: Int, combined: Bool) throws -> [Entry] {
        if module == .network {
            return try client.network(token: token, limit: limit).map { row in
                Entry(pid: Int(row.pid), name: name(row.pid), usage: 0, read: row.download, write: row.upload)
            }
        }
        if module == .disk {
            return try client.disk(token: token, limit: limit).map { row in
                func rate(_ bytes: Int) -> Int {
                    let value = Double(bytes) / row.elapsedSeconds
                    return value >= Double(Int.max) ? Int.max : Int(value.rounded())
                }
                return Entry(pid: Int(row.pid), name: name(row.pid), usage: 0, read: rate(row.read), write: rate(row.write))
            }
        }
        let rows = switch module {
        case .CPU: try client.cpu(token: token, limit: limit)
        case .battery: try client.power(token: token, limit: limit)
        default: try client.ram(combined: combined, limit: limit)
        }
        return rows.map {
            Entry(pid: Int($0.pid), name: name($0.pid),
                  usage: module == .CPU ? ($0.usage * 10).rounded() / 10 : $0.usage, read: 0, write: 0)
        }
    }

    // A signed app can exercise the real transport without starting modules or persisting any process data.
    public static func verify() throws {
        try ping()
        let token = UUID()
        for module in [ModuleType.CPU, .disk, .battery, .network] {
            do { _ = try sample(module, token: token, limit: 8, combined: false) }
            catch CollectorClientError.warmingUp { continue }
            throw CollectorClientError.invalidReply
        }
        let totals = try networkSample()
        print("Network processes=\(totals.count) download=\(totals.download) upload=\(totals.upload)")
        for combined in [false, true] {
            let rows = try sample(.RAM, token: token, limit: 8, combined: combined)
            guard !rows.isEmpty else { throw CollectorClientError.scanFailed }
            print("RAM combined=\(combined) rows=\(rows.count)")
        }
        Thread.sleep(forTimeInterval: 1)
        for module in [ModuleType.CPU, .disk, .battery, .network] {
            let rows = try sample(module, token: token, limit: 8, combined: false)
            print("\(module.stringValue) rows=\(rows.count)")
        }
    }

    // Both popups and previews render on the main queue.
    fileprivate enum Status {
        case ready(interval: TimeInterval)
        case warmingUp(String)
        case unavailable(String)
    }
    fileprivate static var status: [ModuleType: Status] = [:]

    // A still-visible settings preview shares its current sample with the popup.
    // Once the reader stops, only a quick reopen may reuse the previous display.
    public static func canDisplay(_ module: ModuleType, sampledAt: Date) -> Bool {
        let age = Date().timeIntervalSince(sampledAt)
        if case .ready(let interval) = status[module] { return (0..<max(3, interval)).contains(age) }
        return (0..<3).contains(age)
    }

    // CPU and network popups draw placeholders during warmup. The settings preview
    // still uses the regular header, including the sampling message.
    public static func resultMessage(_ module: ModuleType) -> String? {
        guard case .unavailable(let text) = status[module] else { return nil }
        return text
    }

    static func header(_ module: ModuleType) -> String {
        if case .warmingUp(let text) = status[module] { return text }
        return resultMessage(module) ?? localizedString("Process")
    }
}

open class NativeProcessReader<Row: Codable>: Reader<[Row]> {
    private let kind: ModuleType
    private let convert: (RankingService.Entry) -> Row
    private let lockState = NSLock()
    private var token = UUID()
    private enum Baseline { case disabled, waiting, established }
    private var baseline = Baseline.waiting
    private var pending = false
    private let warmupInterval: TimeInterval = 0.25
    private var lastRequest: TimeInterval?
    internal var fetch = RankingService.sample

    public init(_ module: ModuleType, convert: @escaping (RankingService.Entry) -> Row,
                callback: @escaping ([Row]?) -> Void) {
        kind = module
        self.convert = convert
        // Never replay cached PIDs from a previous launch.
        super.init(module, popup: true, preview: module != .battery)
        value = nil
        callbackHandler = callback
        // Both inherit their module's update interval from Reader.initStoreValues.
        if module == .battery || module == .network { return }
        let interval = module == .disk ? ReaderIntervalDefaults.live :
            Store.shared.int(key: "\(module.stringValue)_updateTopInterval", defaultValue: ReaderIntervalDefaults.live)
        setInterval(max(1, interval))
    }

    // Called under lockState. A disabled ranking cannot lend a baseline to a
    // later visible ranking, even when both use one settings preview.
    private func resetSession(_ state: Baseline = .waiting) {
        token = UUID()
        baseline = state
        pending = false
        lastRequest = nil
    }

    public override func pause() {
        // A new visible session needs a fresh baseline and exactly one initial read.
        // Discard the suspended timer so Reader.start() handles that read on resume.
        stop()
    }

    public override func stop() {
        let wasActive = active
        super.stop()
        lockState.withLock { resetSession() }
        value = nil
        if wasActive {
            if case .ready = RankingService.status[kind] { RankingService.status[kind] = nil }
            callbackHandler([])
        }
    }

    public override func read() { request() }

    private func request(ifCurrent previous: UUID? = nil, afterBaseline started: TimeInterval? = nil) {
        lockState.lock()
        guard active, previous == nil || previous == token else { lockState.unlock(); return }
        let limit = Store.shared.int(key: "\(kind.stringValue)_processes", defaultValue: kind == .disk ? 5 : 8)
        let fastStart = kind == .network || kind == .CPU
        if fastStart && (limit == 0) != (baseline == .disabled) {
            resetSession(limit == 0 ? .disabled : .waiting)
        }
        guard !pending else { lockState.unlock(); return }
        let sampleInterval = interval ?? Double(defaultInterval)
        let firstRead: TimeInterval?
        if fastStart && limit > 0 {
            let now = ProcessInfo.processInfo.systemUptime
            // Skip the extra read if another request intervened or the next tick is too close.
            if let started, lastRequest != started || now - started >= sampleInterval - warmupInterval {
                lockState.unlock()
                return
            }
            if kind == .network, let lastRequest, now - lastRequest > 3 * sampleInterval {
                resetSession()
            }
            firstRead = baseline == .waiting ? now : nil
            lastRequest = now
        } else {
            firstRead = nil
        }
        let generation = token
        pending = true
        lockState.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let combined = self.kind == .RAM && Store.shared.bool(key: "RAM_combinedProcesses", defaultValue: false)
            var rows: [Row] = []
            let state: RankingService.Status
            let zh = Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true
            do {
                if limit > 0 {
                    rows = try self.fetch(self.kind, generation, limit, combined).map(self.convert)
                }
                state = rows.isEmpty ? .unavailable(zh ? "暂无数据" : "No data") : .ready(interval: sampleInterval)
            } catch CollectorClientError.warmingUp {
                state = .warmingUp(zh ? "采样中…" : "Sampling…")
            } catch CollectorClientError.permissionDenied {
                state = .unavailable(zh ? "权限不足" : "Access denied")
            } catch CollectorClientError.scanFailed {
                state = .unavailable(zh ? "读取失败" : "Read failed")
            } catch {
                state = .unavailable(zh ? "服务不可用" : "Unavailable")
            }
            DispatchQueue.main.async { [weak self, rows] in
                guard let self else { return }
                self.lockState.lock()
                guard generation == self.token else { self.lockState.unlock(); return }
                self.pending = false
                // A transport error before the first valid baseline must not
                // consume the one early sample reserved for this session.
                if firstRead != nil, case .warmingUp = state { self.baseline = .established }
                self.lockState.unlock()
                guard self.active else { return }
                RankingService.status[self.kind] = state
                self.value = rows
                self.callbackHandler(rows)
                guard case .warmingUp = state else { return }
                if let firstRead {
                    DispatchQueue.main.asyncAfter(deadline: .now() + self.warmupInterval) { [weak self] in
                        self?.request(ifCurrent: generation, afterBaseline: firstRead)
                    }
                } else if self.kind != .network && (self.interval ?? 1) > 1 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.request(ifCurrent: generation) }
                }
            }
        }
    }
}

open class TopProcessReader: NativeProcessReader<TopProcess> {
    public init(_ module: ModuleType, callback: @escaping ([TopProcess]?) -> Void = { _ in }) {
        super.init(module, convert: { TopProcess(pid: $0.pid, name: $0.name, usage: $0.usage) }, callback: callback)
    }
}
