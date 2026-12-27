import Foundation
import Security
import XPC

final class ClientTrust {
    private let uid: uid_t
    private let expected: SecRequirement
    private let lock = NSLock()
    private var verified: (pid: pid_t, start: UInt64)?

    init(uid: uid_t, expected: SecRequirement) {
        self.uid = uid
        self.expected = expected
    }

    func accepts(_ message: xpc_object_t, from peer: xpc_connection_t) -> Bool {
        // Always authenticate the message itself, never a code object looked up by PID.
        var code: SecCode?
        guard xpc_connection_get_euid(peer) == uid,
              SecCodeCreateWithXPCMessage(message, [], &code) == errSecSuccess,
              let code, SecCodeCheckValidity(code, [], expected) == errSecSuccess else { return false }

        // Cache only the expensive bundle/resource validation, for one process instance.
        let pid = xpc_connection_get_pid(peer)
        var usage = rusage_info_v2()
        let status = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: (rusage_info_t?).self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        guard status == 0, usage.ri_proc_start_abstime != 0 else { return false }
        lock.lock()
        defer { lock.unlock() }
        if verified?.pid == pid, verified?.start == usage.ri_proc_start_abstime { return true }
        var bundle: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode | kSecCSCheckAllArchitectures)
        guard SecCodeCopyStaticCode(code, [], &bundle) == errSecSuccess, let bundle,
              SecStaticCodeCheckValidity(bundle, flags, expected) == errSecSuccess else { return false }
        verified = (pid, usage.ri_proc_start_abstime)
        return true
    }
}
