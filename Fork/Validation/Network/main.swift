import Foundation
import Network
@testable import Kit
@testable import StatsNet
@testable import StatsClock

// Test failures are CLI errors. A trapping Swift assertion opens Crash Reporter.
func fail(_ message: String, line: UInt = #line) -> Never {
    fputs("Network checks failed at line \(line): \(message)\n", stderr)
    exit(EXIT_FAILURE)
}

func check(_ condition: Bool, _ message: String = "Unexpected result", line: UInt = #line) {
    if !condition { fail(message, line: line) }
}

guard getuid() != 0, Bundle.main.bundleIdentifier?.hasPrefix("local.lowverhead.network.") == true,
      let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
      FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.resolvingSymlinksInPath().path ==
        URL(fileURLWithPath: home + "/Library/Application Support").resolvingSymlinksInPath().path else {
    fail("Expected an isolated test home")
}

func waitFor(_ description: String, _ condition: () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 4)
    while !condition() && Date() < deadline {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
    }
    check(condition(), "Timed out waiting for " + description)
}

let legacy: [String: Any] = [
    "Network_connectivityEnabled": true, "Network_ICMPHost": "127.0.0.1",
    "Clock_ntpEnabled": true, "Clock_ntpServer": "localhost", "Clock_ntpSync": true,
    "Network_publicIP": true, "Network_notifications_publicIP_state": true,
    "access_token": "dummy", "remote_id": "dummy", "remote_control": true,
    "Remote_machine_123": true, "Remote_state": true,
    "Sensors_fanControl": true, "fan_0_mode": 1, "update-interval": "silent",
    "setupProcess": true, "CPU_updateInterval": 3
]
check(Set(Store.portablePreferences(legacy).keys) == ["CPU_updateInterval", "Clock_ntpServer", "Network_ICMPHost"],
      "Imported preferences could alter local permissions")
let store = Store.shared
check(!ConnectivityReader.enabled && !ClockReader.ntpEnabled)
store.copyStatsPreferences(legacy)
check(!ConnectivityReader.enabled && !ClockReader.ntpEnabled, "Import enabled a network probe")
check(store.int(key: "CPU_updateInterval", defaultValue: 0) == 3, "Import lost saved interval")
for key in ["Network_publicIP", "access_token", "remote_control", "update-interval"] {
    check(!store.exist(key: key), "Imported a restricted preference: " + key)
}
// Never consult real credentials or an external server in this fixture.
let oldID = UUID()
store.set(key: "remote_id", value: oldID.uuidString)
store.set(key: "remote_monitoring", value: true)
store.set(key: "remote_control", value: true)
store.set(key: "remote_update", value: true)
guard let local = URL(string: "https://127.0.0.1:1") else { fail("Invalid test endpoint") }
SystemStats.host = local
SystemStats.authHost = local
SystemStats.brokerHost = local
let remote = SystemStats.shared
check(remote.id != oldID, "Activated a saved remote identity")
remote.start()
NotificationCenter.default.post(name: .remoteLoginSuccess, object: nil)
check(!remote.isAuthorized && remote.plan == nil, "Accepted a remote login event")

store.set(key: "Network_publicIP", value: true)
store.set(key: "Network_publicIPRefreshInterval", value: "hour")
store.set(key: "Network_notifications_publicIP_state", value: true)
store.set(key: "Clock_ntpSync", value: true)
store.set(key: "Clock_ntpServer", value: "127.0.0.1")
let parameters = NWParameters.tcp
parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
let listener: NWListener
do {
    listener = try NWListener(using: parameters)
} catch {
    fail("Cannot create the loopback listener: \(error)")
}
listener.stateUpdateHandler = { state in
    if case .failed(let error) = state { fail("Loopback listener failed: \(error)") }
}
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
guard let port = listener.port else { fail("No loopback port") }
let httpHost = "http://127.0.0.1:\(port.rawValue)"
store.set(key: "Network_HTTPHost", value: httpHost)
store.set(key: "Network_ICMPHost", value: "127.0.0.1")
check(!ConnectivityReader.enabled && !ClockReader.ntpEnabled)

let clock = ClockReader(.clock)
clock.read()
guard let localTime = clock.value else { fail("Missing clock value") }
check(abs(localTime.timeIntervalSinceNow) < 1)
ClockReader.ntpEnabled = true
check(!ConnectivityReader.enabled)
clock.alignOffset = 10
clock.start()
ClockReader.ntpEnabled = false
clock.stop()
check(clock.alignOffset == 0)

let saved = Network_Usage(total: Bandwidth(upload: 12, download: 34),
                          laddr: Network_addr(v4: "127.0.0.1"), raddr: Network_addr(v4: "192.0.2.1"))
DB.shared.insert(key: "Network@UsageReader", value: saved)
let usage = UsageReader(.network)
check(usage.value?.historyValues.isEmpty == true && usage.usage.historyValues.isEmpty,
      "Restoring interface totals created a sample before the first read")
check(usage.value?.raddr.v4 == nil && usage.usage.raddr.v4 == nil && usage.usage.laddr.v4 == "127.0.0.1")
check(usage.usage.total.download == 34)
// The isolated bundle has no signing pin. Process mode must not run nettop
// or attribute a failed sample to the regular interface's counters.
store.set(key: "Network_interface", value: "lo0")
store.set(key: "Network_reader", value: "process")
var replay: Network_Usage?
let restored = UsageReader(.network) { value in
    guard var value else { return }
    value.resetBandwidth(cached: true)
    replay = value
}
check(replay?.historyValues.isEmpty == true, "Saved process counters yielded a zero on launch")
check(restored.usage.historyValues.isEmpty && restored.usage.total.download == 34)
restored.terminate()
usage.read()
check(usage.usage.processBandwidthUnavailable == true && usage.usage.total.download == 34)
check(usage.usage.historyValues.isEmpty, "Missing process data entered history as zero")
final class ProcessTrafficFixture: UsageReader {
    var counters: Bandwidth?
    var elapsed: TimeInterval = 1
    var snapshotAge: TimeInterval = 0
    var beforeReply: (() -> Void)?
    private var uptime: TimeInterval = 0
    override var sampleUptime: TimeInterval {
        uptime += elapsed
        return uptime
    }
    override var vpnConnection: Bool { true }
    override func readProcessBandwidth() -> CounterSample? {
        let sample = counters.map { (bytes: $0, uptime: sampleUptime - snapshotAge) }
        beforeReply?()
        return sample
    }
}
// Start just before a period boundary, then vary the delay without changing the configured interval.
let timed = ProcessTrafficFixture(.network, history: true)
timed.setInterval(1)
check(timed.alignPeriod && timed.interval == 1, "Resident traffic missed period alignment")
check(!usage.alignPeriod, "A non-history reader inherited traffic alignment")
timed.counters = Bandwidth(upload: 1_000, download: 2_000)
timed.read()
check(timed.usage.historyValues.isEmpty)
timed.elapsed = 0.25
timed.counters = Bandwidth(upload: 1_250, download: 2_500)
timed.read()
check(timed.usage.historyValues == ["upload": 1_000, "download": 2_000], "Partial first interval distorted the rate")
check(timed.usage.total.upload == 250 && timed.usage.total.download == 500)
timed.elapsed = 2
timed.counters = Bandwidth(upload: 3_250, download: 6_500)
timed.read()
check(timed.usage.historyValues == ["upload": 1_000, "download": 2_000], "Long sample distorted the rate")
store.set(key: "Network_VPNMode", value: true)
timed.elapsed = 0.5
timed.counters = Bandwidth(upload: 3_750, download: 7_500)
timed.read()
check(timed.usage.historyValues == ["upload": 500, "download": 1_000])
check(timed.usage.total.upload == 2_750 && timed.usage.total.download == 5_500, "VPN changed the total bytes")
store.set(key: "Network_VPNMode", value: false)
timed.counters = Bandwidth(upload: 1, download: 7_500 + 6_250_000_001)
timed.read()
check(timed.usage.historyValues == ["upload": 0, "download": 0], "Counter reset or impossible burst at half a second")
check(timed.usage.total.upload == 2_750 && timed.usage.total.download == 5_500)
timed.elapsed = 0
timed.read()
check(timed.usage.historyValues.isEmpty, "Invalid time produced a rate")

let traffic = ProcessTrafficFixture(.network)
traffic.counters = Bandwidth(upload: 10, download: 20)
traffic.read()
check(traffic.usage.historyValues.isEmpty, "First snapshot has no delta")
traffic.read()
check(traffic.usage.historyValues == ["upload": 0, "download": 0])
traffic.counters = nil
traffic.read()
check(traffic.usage.historyValues.isEmpty)
traffic.counters = Bandwidth(upload: 100, download: 200)
traffic.read()
check(traffic.usage.historyValues.isEmpty, "Recovery crossed a gap")
traffic.counters = Bandwidth(upload: 103, download: 205)
traffic.read()
check(traffic.usage.historyValues == ["upload": 3, "download": 5])
guard let reachability = Mirror(reflecting: traffic).superclassMirror?.descendant("reachability") as? Reachability else {
    fail("Missing reachability callback")
}
traffic.active = true
reachability.unreachable()
check(traffic.usage.historyValues.isEmpty, "Offline reset entered history as zero")
traffic.read()
check(traffic.usage.historyValues.isEmpty, "Reconnect needs a baseline")
traffic.read()
check(traffic.usage.historyValues == ["upload": 0, "download": 0], "Lost the first valid zero after reconnect")
traffic.active = false
traffic.terminate()

// The first reply reuses a ranking scan from 40 ms ago. The scans are 65 ms apart.
let shared = ProcessTrafficFixture(.network)
shared.elapsed = 1.040
shared.snapshotAge = 0.040
shared.counters = Bandwidth(upload: 0, download: 0)
shared.read()
check(shared.usage.historyValues.isEmpty)
let initialTotal = shared.usage.total
shared.elapsed = 0.025
shared.snapshotAge = 0
shared.counters = Bandwidth(upload: 65_000, download: 130_000)
shared.read()
check(shared.usage.historyValues == ["upload": 1_000_000, "download": 2_000_000], "Rate used reply times instead of scan times")
check(shared.usage.total.upload - initialTotal.upload == 65_000 && shared.usage.total.download - initialTotal.download == 130_000)
// Changing sources while the service is still sampling resets the totals.
var lateCallbacks = 0
shared.callbackHandler = { _ in lateCallbacks += 1 }
shared.counters = Bandwidth(upload: 80_000, download: 150_000)
shared.beforeReply = {
    store.set(key: "Network_reader", value: "interface")
    shared.resetTotalNetworkUsage()
}
shared.read()
check(shared.usage.total.download == 0 && shared.usage.total.upload == 0, "Late sample restored old traffic totals")
check(lateCallbacks == 0, "Late sample reached history")
shared.beforeReply = nil
store.set(key: "Network_reader", value: "process")
shared.read()
check(shared.usage.historyValues.isEmpty && lateCallbacks == 1, "Missing fresh baseline after switching back")
shared.terminate()

store.set(key: "Network_reader", value: "interface")
replay?.resetBandwidth()
check(replay?.historyValues == ["upload": 0, "download": 0], "Interface inherited missing process traffic")
usage.read()
check(usage.usage.processBandwidthUnavailable == nil && usage.usage.bandwidth.download == 0)
check(usage.usage.historyValues == ["upload": 0, "download": 0], "Valid zero was dropped")
check(usage.usage.laddr.v4 == "127.0.0.1")

// Loopback has link, IPv4 and IPv6 rows. Retain both address families while
// querying the rate once, including when a valid rate is zero.
var linkReads = 0
usage.usage.interface = Network_interface(BSDName: "lo0")
for rate in [54.0, 0.0] {
    usage.usage.laddr = Network_addr()
    linkReads = 0
    check(usage.readInterfaceStatus("lo0") { id in
        check(id == "lo0")
        linkReads += 1
        return rate
    })
    check(linkReads == 1 && usage.usage.interface?.transmitRate == rate)
    check(usage.usage.laddr.v4 == "127.0.0.1" && usage.usage.laddr.v6 != nil)
}
check(usage.readInterfaceStatus("missing-interface") { _ in linkReads += 1; return nil })
check(linkReads == 1)

store.set(key: "Network_updateInterval", value: 5)
let ranking = StatsNet.ProcessReader(.network)
ranking.initStoreValues(title: "Network")
check(ranking.popup && ranking.preview && ranking.interval == 5 && !ranking.alignPeriod)
ranking.read()
check(ranking.value == nil)
ranking.unlock()
ranking.start()
waitFor("untrusted client receives no ranking") { ranking.value?.isEmpty == true }
ranking.pause()
check(!ranking.active && ranking.value == nil)

DB.shared.insert(key: "Network@ConnectivityReader", value: Network_Connectivity(status: false))
let reader = ConnectivityReader(.network)
check(!reader.alignPeriod, "Traffic alignment changed connectivity probes")
var samples = [Network_Connectivity]()
reader.callbackHandler = { if let sample = $0 { samples.append(sample) } }
for mode in ["icmp", "http"] {
    store.set(key: "Network_connectivityMode", value: mode)
    reader.start()
    reader.read()
    check(!reader.active && reader.value == nil && samples.isEmpty)
    check(ConnectivityReader.pendingStatus == localizedString("Disabled"))
}

ConnectivityReader.enabled = true
check(!ClockReader.ntpEnabled)
store.set(key: "Network_HTTPHost", value: "")
reader.start()
check(!reader.active && ConnectivityReader.pendingStatus == localizedString("Disabled"))
store.set(key: "Network_HTTPHost", value: httpHost)
reader.start()
check(reader.active && ConnectivityReader.pendingStatus == localizedString("Unknown"))
waitFor("HTTP HEAD on loopback") { receivedHead }
// Local TCP can bypass lo0 accounting. On macOS 27 the interface counters can
// advance in 1 KiB steps, so a single 512-byte datagram can report no change.
func sendLoopbackDatagram() -> Int64 {
    let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
    check(fd >= 0, "UDP socket")
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var size = socklen_t(address.sin_len)
    let payload = [UInt8](repeating: 1, count: 4096)
    withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { target in
            check(Darwin.bind(fd, target, size) == 0 && getsockname(fd, target, &size) == 0, "UDP bind")
            check(sendto(fd, payload, payload.count, 0, target, size) == payload.count, "UDP send")
        }
    }
    return Int64(payload.count)
}
usage.terminate()
// Change sources on the same reader. The first interface snapshot establishes a new baseline.
timed.elapsed = 0.5
timed.read()
check(timed.usage.historyValues == ["upload": 0, "download": 0])
let beforeDatagram = timed.usage.total
check(beforeDatagram.upload == 2_750 && beforeDatagram.download == 5_500)
let payloadBytes = sendLoopbackDatagram()
timed.read()
let sent = timed.usage.total.upload - beforeDatagram.upload
let received = timed.usage.total.download - beforeDatagram.download
check(sent >= payloadBytes && received >= payloadBytes, "Missing loopback bytes")
check(timed.usage.bandwidth.upload == sent * 2 && timed.usage.bandwidth.download == received * 2,
      "Half-second interface sample reported bytes instead of bytes per second")
timed.terminate()
ConnectivityReader.enabled = false
reader.stop()
waitFor("client closed the outstanding request") { clientClosed }
listener.cancel()
check(samples.isEmpty)
store.set(key: "Network_connectivityMode", value: "icmp")
ConnectivityReader.enabled = true
reader.start()
waitFor("ICMP sample") { !samples.isEmpty }
check(samples.first?.status == true, "Expected a real ICMP reply from 127.0.0.1")
ConnectivityReader.enabled = false
reader.stop()
let count = samples.count
reader.start()
RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.5))
check(!reader.active && reader.value == nil && samples.count == count)
check(store.string(key: "Network_ICMPHost", defaultValue: "") == "127.0.0.1")
check(store.string(key: "Network_HTTPHost", defaultValue: "") == httpHost)
check(store.string(key: "Clock_ntpServer", defaultValue: "") == "127.0.0.1")
print("PASS process access, ranking lifecycle, interface counters, defaults, ignored remote identity, legacy options, saved state, clock reset, loopback HTTP cancellation, ICMP, stop and restart")
