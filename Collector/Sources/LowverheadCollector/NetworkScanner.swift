import Collector
import Foundation

struct NetworkCounter: Equatable {
    let identity: UInt64
    var download: Int64
    var upload: Int64
}

typealias NetworkSnapshot = [Int32: NetworkCounter]

// NetworkStatistics filters sources by credentials without reporting an error.
// Only the root service can provide a complete snapshot. A fresh manager per
// query, like nettop -P -L 1, excludes the lifetime totals of closed sockets.
enum NetworkScanner {
    static func scan() throws -> NetworkSnapshot {
        guard geteuid() == 0 else { throw CollectorError.permissionDenied }
        guard let api = NetworkStatistics.shared else { throw CollectorError.scanFailed }
        return try api.snapshot()
    }
}

struct NetworkStatistics {
    typealias Source = UnsafeRawPointer
    typealias Added = @convention(block) (Source) -> Void
    typealias Updated = @convention(block) (NSDictionary) -> Void
    typealias Done = @convention(block) () -> Void

    let create: @convention(c) (CFAllocator?, DispatchQueue, @escaping Added) -> Source?
    let destroy: @convention(c) (Source) -> Void
    let tcp, udp: @convention(c) (Source, UInt64) -> Void
    let query: @convention(c) (Source, @escaping Done) -> Void
    let properties: @convention(c) (Source) -> Unmanaged<NSDictionary>?
    let counts: @convention(c) (Source, @escaping Updated) -> Void
    let removed: @convention(c) (Source, @escaping Done) -> Void

    static let shared = NetworkStatistics()

    private init?() {
        // Private ABI. Keep the framework loaded while callbacks can run.
        let path = "/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics"
        guard let library = dlopen(path, RTLD_LOCAL | RTLD_NOW),
              let create = dlsym(library, "NStatManagerCreate"),
              let destroy = dlsym(library, "NStatManagerDestroy"),
              let tcp = dlsym(library, "NStatManagerAddAllTCPWithFilter"),
              let udp = dlsym(library, "NStatManagerAddAllUDPWithFilter"),
              let query = dlsym(library, "NStatManagerQueryAllSourcesUpdate"),
              let properties = dlsym(library, "NStatSourceCopyProperties"),
              let counts = dlsym(library, "NStatSourceSetCountsBlock"),
              let removed = dlsym(library, "NStatSourceSetRemovedBlock") else { return nil }
        self.create = unsafeBitCast(create, to: type(of: self.create))
        self.destroy = unsafeBitCast(destroy, to: type(of: self.destroy))
        self.tcp = unsafeBitCast(tcp, to: type(of: self.tcp))
        self.udp = unsafeBitCast(udp, to: type(of: self.udp))
        self.query = unsafeBitCast(query, to: type(of: self.query))
        self.properties = unsafeBitCast(properties, to: type(of: self.properties))
        self.counts = unsafeBitCast(counts, to: type(of: self.counts))
        self.removed = unsafeBitCast(removed, to: type(of: self.removed))
    }

    func snapshot() throws -> NetworkSnapshot {
        let queue = DispatchQueue(label: "local.lowverhead.collector.network")
        let ready = DispatchSemaphore(value: 0)
        var result: NetworkSnapshot?
        var sources = [Source: NSDictionary?]()
        guard let manager = create(nil, queue, { source in
            // Keep unresolved live sources until counts arrive or the source is removed.
            sources.updateValue(properties(source)?.takeRetainedValue(), forKey: source)
            counts(source) { sources[source] = $0 }
            removed(source) { sources.removeValue(forKey: source) }
        }) else { throw CollectorError.scanFailed }
        defer {
            // Destroy cancels subscriptions. Balance the separate Create retain as well.
            destroy(manager)
            Unmanaged<AnyObject>.fromOpaque(manager).release()
        }
        tcp(manager, 0)
        udp(manager, 0)
        query(manager) {
            defer { ready.signal() }
            result = Self.aggregate(sources)
        }
        guard ready.wait(timeout: .now() + 1) == .success, let result else { throw CollectorError.scanFailed }
        return result
    }

    static func aggregate(_ sources: [Source: NSDictionary?]) -> NetworkSnapshot? {
        var snapshot = NetworkSnapshot()
        for row in sources.values {
            guard let row, let pid = (row["processID"] as? NSNumber)?.int32Value,
                  let identity = (row["uniqueProcessID"] as? NSNumber)?.uint64Value,
                  let rx = (row["rxBytes"] as? NSNumber)?.int64Value,
                  let tx = (row["txBytes"] as? NSNumber)?.int64Value,
                  pid >= 0, rx >= 0, tx >= 0 else { return nil }
            var counter = snapshot[pid] ?? NetworkCounter(identity: identity, download: 0, upload: 0)
            guard counter.identity == identity else { return nil }
            counter.download += rx
            counter.upload += tx
            snapshot[pid] = counter
        }
        return snapshot
    }
}
