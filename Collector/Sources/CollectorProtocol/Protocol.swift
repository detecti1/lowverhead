import Collector
import Foundation
import XPC

package let collectorService = "local.lowverhead.collector"

package enum SigningPeer: String {
    case app = "local.lowverhead.app"
    case collector = "local.lowverhead.collector"
}

// Apple requirement syntax identifies a particular leaf by its certificate fingerprint.
// The peer's identifier is fixed here, never taken from an incoming message.
package func codeRequirement(for peer: SigningPeer, certificate hash: String) -> String? {
    guard hash.utf8.count == 40, hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
    else { return nil }
    return "identifier \"\(peer.rawValue)\" and certificate leaf = H\"\(hash)\""
}

package enum Request {
    case ping
    case ram(combined: Bool, limit: Int)
    case cpu(token: UUID, limit: Int)
    case disk(token: UUID, limit: Int)
    case power(token: UUID, limit: Int)
    case network(token: UUID, limit: Int)
    case networkTotals
    case networkSample

    // Keep older clients working. New clients require a daemon that timestamps traffic samples.
    private enum Operation: Int64 {
        case legacyPing = 1, ram, cpu, disk, power, pingWithPower, network, networkTotals, pingWithNetwork
        case networkSample, pingWithNetworkSample
    }
    package static let limits = 1...15

    package var message: xpc_object_t {
        let object = xpc_dictionary_create_empty()
        func delta(_ token: UUID, _ limit: Int) {
            withUnsafePointer(to: token.uuid) {
                $0.withMemoryRebound(to: UInt8.self, capacity: 16) {
                    xpc_dictionary_set_uuid(object, "token", $0)
                }
            }
            xpc_dictionary_set_int64(object, "limit", Int64(limit))
        }
        let operation: Operation
        switch self {
        case .ping:
            operation = .pingWithNetworkSample
        case .networkTotals:
            operation = .networkTotals
        case .networkSample:
            operation = .networkSample
        case let .network(token, limit):
            operation = .network
            delta(token, limit)
        case let .ram(combined, limit):
            operation = .ram
            xpc_dictionary_set_bool(object, "combined", combined)
            xpc_dictionary_set_int64(object, "limit", Int64(limit))
        case let .cpu(token, limit):
            operation = .cpu
            delta(token, limit)
        case let .disk(token, limit):
            operation = .disk
            delta(token, limit)
        case let .power(token, limit):
            operation = .power
            delta(token, limit)
        }
        xpc_dictionary_set_int64(object, "v1", operation.rawValue)
        return object
    }

    package init?(_ object: xpc_object_t) {
        guard xpc_get_type(object) == XPC_TYPE_DICTIONARY,
              let operation = Operation(rawValue: xpc_dictionary_get_int64(object, "v1")) else { return nil }
        let count = xpc_dictionary_get_count(object)
        switch operation {
        case .networkTotals, .networkSample:
            guard count == 1 else { return nil }
            self = operation == .networkSample ? .networkSample : .networkTotals
            return
        case .legacyPing, .pingWithPower, .pingWithNetwork, .pingWithNetworkSample:
            guard count == 1 else { return nil }
            self = .ping
            return
        default: break
        }
        let limit = Int(xpc_dictionary_get_int64(object, "limit"))
        guard count == 3, Self.limits.contains(limit) else { return nil }
        if operation == .ram {
            guard let combined = xpc_dictionary_get_value(object, "combined"),
                  xpc_get_type(combined) == XPC_TYPE_BOOL else { return nil }
            self = .ram(combined: xpc_bool_get_value(combined), limit: limit)
        } else {
            guard let bytes = xpc_dictionary_get_uuid(object, "token") else { return nil }
            let token = NSUUID(uuidBytes: bytes) as UUID
            switch operation {
            case .cpu: self = .cpu(token: token, limit: limit)
            case .disk: self = .disk(token: token, limit: limit)
            case .network: self = .network(token: token, limit: limit)
            case .power: self = .power(token: token, limit: limit)
            default: return nil
            }
        }
    }
}

package enum Reply: Codable {
    case pong, invalidRequest, untrusted, warmingUp, permissionDenied, scanFailed
    case ram([ProcessUsage]), cpu([ProcessUsage]), disk([DiskUsage]), power([ProcessUsage])

    case network([NetworkUsage])
    case networkTotals(count: Int, download: Int64, upload: Int64)
    case networkSample(count: Int, download: Int64, upload: Int64, uptime: TimeInterval)

    private static let capacity = 4096

    package func send(to peer: xpc_connection_t, for request: xpc_object_t) {
        guard let reply = xpc_dictionary_create_reply(request) else { return }
        if let data = try? JSONEncoder().encode(self), data.count <= Self.capacity {
            data.withUnsafeBytes { xpc_dictionary_set_data(reply, "v1", $0.baseAddress, $0.count) }
        }
        xpc_connection_send_message(peer, reply)
    }

    package static func decode(_ reply: xpc_object_t) -> Reply? {
        var size = 0
        guard xpc_get_type(reply) == XPC_TYPE_DICTIONARY, xpc_dictionary_get_count(reply) == 1,
              let bytes = xpc_dictionary_get_data(reply, "v1", &size), size <= capacity else { return nil }
        return try? JSONDecoder().decode(Reply.self, from: Data(bytes: bytes, count: size))
    }
}
