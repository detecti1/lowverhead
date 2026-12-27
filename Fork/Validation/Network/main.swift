import Foundation
import Network
import Kit
@testable import StatsNet
@testable import StatsClock

guard getuid() != 0, Bundle.main.bundleIdentifier?.hasPrefix("local.lowverhead.network.") == true,
      let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.resolvingSymlinksInPath().path ==
        URL(fileURLWithPath: home + "/Library/Application Support").resolvingSymlinksInPath().path else {
    fatalError("Expected an isolated test home")
}

func waitFor(_ description: String, _ condition: () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 4)
    while !condition() && Date() < deadline {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    }
    precondition(condition(), description)
}

let store = Store.shared
precondition(!ConnectivityReader.enabled && !ClockReader.ntpEnabled)
store.set(key: "Network_publicIP", value: true)
store.set(key: "Network_publicIPRefreshInterval", value: "hour")
store.set(key: "Network_notifications_publicIP_state", value: true)
store.set(key: "Clock_ntpSync", value: true)
store.set(key: "Clock_ntpServer", value: "127.0.0.1")
let parameters = NWParameters.tcp
parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
let listener = try NWListener(using: parameters)
var receivedHead = false
var clientClosed = false
listener.newConnectionHandler = { client in
    client.start(queue: .main)
    client.receive(minimumIncompleteLength: 5, maximumLength: 4096) { data, _, _, _ in
        receivedHead = data?.starts(with: "HEAD ".utf8) == true
        // Leave the response outstanding until the reader cancels the HTTP probe.
        client.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, done, error in
            clientClosed = done || error != nil
            client.cancel()
        }
    }
}
listener.start(queue: .main)
waitFor("HTTP listener ready") { (listener.port?.rawValue ?? 0) != 0 }
let httpHost = "http://127.0.0.1:\(listener.port!.rawValue)"
store.set(key: "Network_HTTPHost", value: httpHost)
store.set(key: "Network_ICMPHost", value: "127.0.0.1")
precondition(!ConnectivityReader.enabled && !ClockReader.ntpEnabled)

let clock = ClockReader(.clock)
clock.read()
precondition(abs(clock.value!.timeIntervalSinceNow) < 1)
ClockReader.ntpEnabled = true
precondition(!ConnectivityReader.enabled)
clock.alignOffset = 10
clock.start()
ClockReader.ntpEnabled = false
clock.stop()
precondition(clock.alignOffset == 0)

let saved = Network_Usage(total: Bandwidth(upload: 12, download: 34),
                          laddr: Network_addr(v4: "127.0.0.1"), raddr: Network_addr(v4: "192.0.2.1"))
DB.shared.insert(key: "Network@UsageReader", value: saved)
let usage = UsageReader(.network)
precondition(usage.value?.raddr.v4 == nil && usage.usage.raddr.v4 == nil && usage.usage.laddr.v4 == "127.0.0.1")
precondition(usage.usage.total.download == 34)
usage.terminate()

DB.shared.insert(key: "Network@ConnectivityReader", value: Network_Connectivity(status: false))
let reader = ConnectivityReader(.network)
var samples = [Network_Connectivity]()
reader.callbackHandler = { if let sample = $0 { samples.append(sample) } }
for mode in ["icmp", "http"] {
    store.set(key: "Network_connectivityMode", value: mode)
    reader.start()
    reader.read()
    precondition(!reader.active && reader.value == nil && samples.isEmpty)
    precondition(ConnectivityReader.pendingStatus == localizedString("Disabled"))
}

ConnectivityReader.enabled = true
precondition(!ClockReader.ntpEnabled)
store.set(key: "Network_HTTPHost", value: "")
reader.start()
precondition(!reader.active && ConnectivityReader.pendingStatus == localizedString("Disabled"))
store.set(key: "Network_HTTPHost", value: httpHost)
reader.start()
precondition(reader.active && ConnectivityReader.pendingStatus == localizedString("Unknown"))
waitFor("HTTP HEAD on loopback") { receivedHead }
ConnectivityReader.enabled = false
reader.stop()
waitFor("client closed the outstanding request") { clientClosed }
listener.cancel()
precondition(samples.isEmpty)
store.set(key: "Network_connectivityMode", value: "icmp")
ConnectivityReader.enabled = true
reader.start()
waitFor("ICMP sample") { !samples.isEmpty }
precondition(samples.first?.status == true, "Expected a real ICMP reply from 127.0.0.1")
ConnectivityReader.enabled = false
reader.stop()
let count = samples.count
reader.start()
RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.5))
precondition(!reader.active && reader.value == nil && samples.count == count)
precondition(store.string(key: "Network_ICMPHost", defaultValue: "") == "127.0.0.1")
precondition(store.string(key: "Network_HTTPHost", defaultValue: "") == httpHost)
precondition(store.string(key: "Clock_ntpServer", defaultValue: "") == "127.0.0.1")
print("PASS defaults, legacy options, saved state, clock reset, loopback HTTP cancellation, ICMP, stop and restart")
