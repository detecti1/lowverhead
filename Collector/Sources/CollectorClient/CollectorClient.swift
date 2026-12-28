import Collector
import CollectorProtocol
import Foundation
import XPC

public enum CollectorClientError: Error, Equatable {
    case unavailable, timeout, untrusted, invalidRequest, permissionDenied, scanFailed, invalidReply, warmingUp
}

/// Synchronous. Call from a background thread and retain a separate token for each active reader.
public struct CollectorClient: Sendable {
    private let transport: Transport

    public init(signingCertificate: String) {
        self.init(service: collectorService, signingCertificate: signingCertificate)
    }

    init(service: String, signingCertificate: String) {
        transport = Transport(service: service, certificate: signingCertificate)
    }

    public func ping() throws {
        guard case .pong = try call(.ping) else { throw CollectorClientError.invalidReply }
    }

    public func ram(combined: Bool, limit: Int) throws -> [ProcessUsage] {
        guard case let .ram(rows) = try call(.ram(combined: combined, limit: limit)), rows.count <= limit
        else { throw CollectorClientError.invalidReply }
        return rows
    }

    public func cpu(token: UUID, limit: Int) throws -> [ProcessUsage] {
        guard case let .cpu(rows) = try call(.cpu(token: token, limit: limit)), rows.count <= limit
        else { throw CollectorClientError.invalidReply }
        return rows
    }

    public func power(token: UUID, limit: Int) throws -> [ProcessUsage] {
        guard case let .power(rows) = try call(.power(token: token, limit: limit)), rows.count <= limit
        else { throw CollectorClientError.invalidReply }
        return rows
    }

    public func disk(token: UUID, limit: Int) throws -> [DiskUsage] {
        guard case let .disk(rows) = try call(.disk(token: token, limit: limit)), rows.count <= limit
        else { throw CollectorClientError.invalidReply }
        return rows
    }

    public func network(token: UUID, limit: Int) throws -> [NetworkUsage] {
        guard case let .network(rows) = try call(.network(token: token, limit: limit)), rows.count <= limit
        else { throw CollectorClientError.invalidReply }
        return rows
    }

    public func networkTotals() throws -> (count: Int, download: Int64, upload: Int64) {
        guard case let .networkTotals(count, download, upload) = try call(.networkTotals),
              count >= 0, download >= 0, upload >= 0 else { throw CollectorClientError.invalidReply }
        return (count, download, upload)
    }

    /// The uptime belongs to the scan, even when a recent ranking provided the counters.
    public func networkSample() throws -> (count: Int, download: Int64, upload: Int64, uptime: TimeInterval) {
        guard case let .networkSample(count, download, upload, uptime) = try call(.networkSample),
              count >= 0, download >= 0, upload >= 0, uptime.isFinite, uptime >= 0 else {
            throw CollectorClientError.invalidReply
        }
        return (count, download, upload, uptime)
    }

    private final class Pending {
        let ready = DispatchSemaphore(value: 0)
        var result: Result<Reply, CollectorClientError> = .failure(.unavailable)

        func receive(_ response: xpc_object_t) {
            defer { ready.signal() }
            if #available(macOS 15, *), response === XPC_ERROR_PEER_CODE_SIGNING_REQUIREMENT {
                result = .failure(.untrusted)
            } else if xpc_get_type(response) != XPC_TYPE_ERROR {
                result = Reply.decode(response).map(Result.success) ?? .failure(.invalidReply)
            }
        }
    }

    // Retain a retired connection until other in-flight callers have finished.
    private final class Channel {
        let connection: xpc_connection_t

        init(service: String) {
            let flags = service == collectorService ? UInt64(XPC_CONNECTION_MACH_SERVICE_PRIVILEGED) : 0
            connection = xpc_connection_create_mach_service(service, .global(), flags)
        }

        deinit { xpc_connection_cancel(connection) }
    }

    private final class Transport: @unchecked Sendable {
        private let service: String
        private let requirement: String?
        private let lock = NSLock()
        private var current: Channel?

        init(service: String, certificate: String) {
            self.service = service
            requirement = codeRequirement(for: .collector, certificate: certificate)
        }

        func acquire() throws -> Channel {
            lock.lock()
            defer { lock.unlock() }
            if let current { return current }
            guard let requirement else { throw CollectorClientError.untrusted }
            let channel = Channel(service: service)
            let connection = channel.connection
            xpc_connection_set_event_handler(connection) { [weak self, weak channel] event in
                if xpc_get_type(event) == XPC_TYPE_ERROR, let channel {
                    self?.retire(channel)
                }
            }
            guard xpc_connection_set_peer_code_signing_requirement(connection, requirement) == 0
            else { throw CollectorClientError.untrusted }
            current = channel
            xpc_connection_activate(connection)
            return channel
        }

        func retire(_ channel: Channel) {
            lock.lock()
            defer { lock.unlock() }
            if current === channel { current = nil }
        }
    }

    private func call(_ request: Request) throws -> Reply {
        let channel = try transport.acquire()
        defer { withExtendedLifetime(channel) {} }
        let pending = Pending()
        xpc_connection_send_message_with_reply(channel.connection, request.message, .global()) { pending.receive($0) }
        // Never replay a request that may already have advanced a sampling baseline.
        guard pending.ready.wait(timeout: .now() + 2) == .success else {
            transport.retire(channel)
            throw CollectorClientError.timeout
        }
        if case .failure = pending.result { transport.retire(channel) }
        let reply = try pending.result.get()
        switch reply {
        case .invalidRequest: throw CollectorClientError.invalidRequest
        case .permissionDenied: throw CollectorClientError.permissionDenied
        case .scanFailed: throw CollectorClientError.scanFailed
        case .untrusted: throw CollectorClientError.untrusted
        case .warmingUp: throw CollectorClientError.warmingUp
        default: return reply
        }
    }
}
