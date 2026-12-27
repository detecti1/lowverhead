import CollectorProtocol
import Foundation
import Security
import XPC

@main
enum Service {
    static func main() {
        let args = CommandLine.arguments
        var expected: SecRequirement?
        guard args.count == 4, !args[1].isEmpty, args[1].utf8.count < 128,
              let uid = uid_t(args[3]), uid > 0,
              geteuid() == 0 ? args[1] == collectorService : geteuid() == uid,
              let rule = codeRequirement(for: .app, certificate: args[2]),
              SecRequirementCreateWithString(rule as CFString, [], &expected) == errSecSuccess,
              let expected else { exit(2) }

        let trust = ClientTrust(uid: uid, expected: expected)
        let rankings = Rankings()
        let listener = xpc_connection_create_mach_service(args[1], nil, UInt64(XPC_CONNECTION_MACH_SERVICE_LISTENER))
        xpc_connection_set_event_handler(listener) { peer in
            guard xpc_get_type(peer) == XPC_TYPE_CONNECTION else { exit(1) }
            // Require the pinned leaf and identifier on the connection receiving each message.
            guard xpc_connection_set_peer_code_signing_requirement(peer, rule) == 0 else { exit(2) }
            xpc_connection_set_event_handler(peer) { message in
                guard xpc_get_type(message) == XPC_TYPE_DICTIONARY,
                      let sender = xpc_dictionary_get_remote_connection(message) else { return }
                guard trust.accepts(message, from: sender) else {
                    Reply.untrusted.send(to: sender, for: message)
                    return
                }
                let reply = Request(message).map(rankings.handle) ?? .invalidRequest
                reply.send(to: sender, for: message)
            }
            xpc_connection_activate(peer)
        }
        xpc_connection_activate(listener)
        withExtendedLifetime(listener) { dispatchMain() }
    }
}
