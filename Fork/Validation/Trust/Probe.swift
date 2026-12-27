import Foundation
@testable import CollectorClient

// A fixed, unprivileged test endpoint only. No inventory or ranking data leaves the process.
let args = CommandLine.arguments
guard args.count == 3, getuid() != 0, args[1].hasPrefix("local.lowverhead.validation."),
      UUID(uuidString: String(args[1].suffix(36))) != nil else { exit(2) }
let client = CollectorClient(service: args[1], signingCertificate: args[2])
print("ready")
fflush(stdout)
while let operation = readLine() {
    let start = DispatchTime.now().uptimeNanoseconds
    var result = "ok"
    do {
        switch operation {
        case "ping": try client.ping()
        case "ram": _ = try client.ram(combined: true, limit: 8)
        default: exit(2)
        }
    } catch CollectorClientError.permissionDenied where operation == "ram" {
        result = "restricted"
    } catch {
        fputs("Probe failed: \(error)\n", stderr)
        exit(1)
    }
    print(result, DispatchTime.now().uptimeNanoseconds - start)
    fflush(stdout)
}
