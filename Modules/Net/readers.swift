//
//  readers.swift
//  Net
//
//  Created by Serhiy Mytrovtsiy on 24/05/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit
import SystemConfiguration
import CoreWLAN
import CoreLocation

// swiftlint:disable control_statement
extension CWPHYMode: @retroactive CustomStringConvertible {
    public var description: String {
        switch(self) {
        case .mode11a:  return "802.11a"
        case .mode11ac: return "802.11ac"
        case .mode11b:  return "802.11b"
        case .mode11g:  return "802.11g"
        case .mode11n:  return "802.11n"
        case .mode11ax: return "802.11ax"
        case .mode11be: return "802.11be"
        case .modeNone: return "none"
        @unknown default: return "unknown"
        }
    }
}

extension CWInterfaceMode: @retroactive CustomStringConvertible {
    public var description: String {
        switch(self) {
        case .hostAP:       return "AP"
        case .IBSS:         return "Adhoc"
        case .station:      return "Station"
        case .none:         return "none"
        @unknown default:   return "unknown"
        }
    }
}

extension CWSecurity: @retroactive CustomStringConvertible {
    public var description: String {
        switch(self) {
        case .none:               return "none"
        case .WEP:                return "WEP"
        case .wpaPersonal:        return "WPA Personal"
        case .wpaPersonalMixed:   return "WPA Personal Mixed"
        case .wpa2Personal:       return "WPA2 Personal"
        case .personal:           return "Personal"
        case .dynamicWEP:         return "Dynamic WEP"
        case .wpaEnterprise:      return "WPA Enterprise"
        case .wpaEnterpriseMixed: return "WPA Enterprise Mixed"
        case .wpa2Enterprise:     return "WPA2 Enterprise"
        case .enterprise:         return "Enterprise"
        case .unknown:            return "unknown"
        case .wpa3Personal:       return "WPA3 Personal"
        case .wpa3Enterprise:     return "WPA3 Enterprise"
        case .wpa3Transition:     return "WPA3 Transition"
        default:                  return "unknown"
        }
    }
}

extension CWChannelBand: @retroactive CustomStringConvertible {
    public var description: String {
        switch(self) {
        case .band2GHz:     return "2 GHz"
        case .band5GHz:     return "5 GHz"
        case .band6GHz:     return "6 GHz"
        case .bandUnknown:  return "unknown"
        @unknown default:   return "unknown"
        }
    }
}

extension CWChannelWidth: @retroactive CustomStringConvertible {
    public var description: String {
        switch(self) {
        case .width20MHz:   return "20 MHz"
        case .width40MHz:   return "40 MHz"
        case .width80MHz:   return "80 MHz"
        case .width160MHz:  return "160 MHz"
        case .widthUnknown: return "unknown"
        @unknown default:   return "unknown"
        }
    }
}
// swiftlint:enable control_statement

extension CWChannel {
    override public var description: String {
        return "\(self.channelNumber) (\(self.channelBand), \(self.channelWidth))"
    }
}

internal class UsageReader: Reader<Network_Usage>, CWEventDelegate, CLLocationManagerDelegate {
    private var reachability: Reachability = Reachability(start: true)
    private let variablesQueue = DispatchQueue(label: "eu.exelban.NetworkUsageReader")
    private var _usage: Network_Usage = Network_Usage()
    public var usage: Network_Usage {
        get { self.variablesQueue.sync { self._usage } }
        set { self.variablesQueue.sync { self._usage = newValue } }
    }
    
    private let virtualInterfacePrefixes = ["utun", "ipsec", "ppp", "tun", "tap", "gif", "stf", "wg"]
    
    private var primaryInterface: String {
        get {
            guard let global = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString), let name = global["PrimaryInterface"] as? String else {
                return ""
            }
            if self.isVirtualInterface(name), let physical = self.physicalInterface() {
                return physical
            }
            return name
        }
    }
    
    private var interfaceID: String {
        let selection = Store.shared.string(key: "Network_interface", defaultValue: "")
        return selection.isEmpty ? self.primaryInterface : selection
    }
    private let readLock = NSLock()
    private var lastInterfaceID: String = ""
    private var lastReader: String?
    typealias CounterSample = (bytes: Bandwidth, uptime: TimeInterval)
    private var previousCounters: CounterSample?
    private var counterGeneration: UInt = 0
    var sampleUptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // Called on variablesQueue. An outstanding service request belongs to the old baseline.
    private func invalidateCounters() {
        counterGeneration &+= 1
        previousCounters = nil
    }
    
    private func isVirtualInterface(_ name: String) -> Bool {
        return self.virtualInterfacePrefixes.contains(where: { name.hasPrefix($0) })
    }
    
    private func physicalInterface() -> String? {
        if let setup = SCDynamicStoreCopyValue(nil, "Setup:/Network/Global/IPv4" as CFString), let order = setup["ServiceOrder"] as? [String] {
            for serviceID in order {
                guard let service = SCDynamicStoreCopyValue(nil, "State:/Network/Service/\(serviceID)/IPv4" as CFString) as? [String: Any],
                      service["Router"] != nil, let name = service["InterfaceName"] as? String, !self.isVirtualInterface(name) else {
                    continue
                }
                return name
            }
        }
        
        var interfaceAddresses: UnsafeMutablePointer<ifaddrs>? = nil
        guard getifaddrs(&interfaceAddresses) == 0 else { return nil }
        defer { freeifaddrs(interfaceAddresses) }
        
        var pointer = interfaceAddresses
        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0, flags & IFF_POINTOPOINT == 0,
                  let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }
            let name = String(cString: current.pointee.ifa_name)
            if !self.isVirtualInterface(name) {
                return name
            }
        }
        
        return nil
    }
    
    static var reader: String {
        get { Store.shared.string(key: "Network_reader", defaultValue: "interface") }
    }
    
    var vpnConnection: Bool {
        if let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any], let scopes = settings["__SCOPED__"] as? [String: Any] {
            return scopes.keys.contains(where: { $0.contains("tap") || $0.contains("tun") || $0.contains("ppp") || $0.contains("ipsec") })
        }
        return false
    }
    
    private var VPNMode: Bool {
        get { Store.shared.bool(key: "Network_VPNMode", defaultValue: false) }
    }
    
    private var usageResetInterval: AppUpdateInterval? {
        AppUpdateInterval(rawValue: Store.shared.string(key: "Network_usageReset", defaultValue: AppUpdateInterval.never.rawValue))
    }
    private var nextUsageResetDate: Date? {
        get {
            let ts = Store.shared.int(key: "Network_usageReset_next", defaultValue: 0)
            return ts == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(ts))
        }
        set {
            if let newValue {
                Store.shared.set(key: "Network_usageReset_next", value: Int(newValue.timeIntervalSince1970))
            } else {
                Store.shared.remove("Network_usageReset_next")
            }
        }
    }
    
    private let wifiClient = CWWiFiClient.shared()
    private var listeningForWifiEvents: Bool = false
    
    private var locationManager: CLLocationManager?
    
    private var lastDetailsReadTS: Date = .distantPast
    
    private let detailsQueue = DispatchQueue(label: "eu.exelban.NetworkDetailsReader")
    private var _detailsInProgress: Bool = false
    private var detailsInProgress: Bool {
        get { self.variablesQueue.sync { self._detailsInProgress } }
        set { self.variablesQueue.sync { self._detailsInProgress = newValue } }
    }
    
    public override func setup() {
        self.reachability.reachable = { [weak self] in
            guard let self else { return }
            if self.active {
                let interfaceID = self.interfaceID
                self.getDetails(interfaceID)
                self.getWiFiDetails(interfaceID)
            }
        }
        self.reachability.unreachable = { [weak self] in
            guard let self else { return }
            if self.active {
                self.resetWiFiDetails()
                let usage = self.variablesQueue.sync {
                    self.invalidateCounters()
                    self._usage.reset()
                    return self._usage
                }
                self.callback(usage)
            }
        }
        
        NotificationCenter.default.addObserver(self, selector: #selector(self.resetTotalNetworkUsage), name: .resetTotalNetworkUsage, object: nil)
        
        DispatchQueue.global(qos: .background).asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            if self.active {
                self.getDetails()
            }
        }
        
        if var usage = self.value {
            usage.raddr = Network_addr()
            usage.resetBandwidth(cached: true)
            self.value = usage
            self.usage = usage
        }
        
        self.checkUsageReset()
    }
    
    public override func terminate() {
        self.variablesQueue.sync { self.invalidateCounters() }
        self.resetWiFiDetails()
        self.reachability.stop()
        self.reachability.reachable = {}
        self.reachability.unreachable = {}
        self.stopListeningForWifiEvents()
        self.wifiClient.delegate = nil
    }
    
    public override func start() {
        let restarting = !self.active
        self.variablesQueue.sync {
            if restarting {
                self.invalidateCounters()
                self._usage.resetBandwidth()
            }
            self._usage.wifiLocationAuthorization = nil
        }
        super.start()
        self.wifiClient.delegate = self
        self.startListeningForWifiEvents()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.active else { return }
            self.observeWiFiLocationAuthorization()
        }
    }
    
    public override func stop() {
        super.stop()
        self.variablesQueue.sync { self.invalidateCounters() }
        self.resetWiFiDetails()
        self.stopListeningForWifiEvents()
        self.wifiClient.delegate = nil
    }
    
    public override func read() {
        guard self.readLock.try() else { return }
        defer { self.readLock.unlock() }
        self.checkUsageReset()
        
        let generation = self.variablesQueue.sync { self.counterGeneration }
        let interfaceID = self.interfaceID
        let reader = Self.reader
        let sourceChanged = interfaceID != self.lastInterfaceID || reader != self.lastReader
        self.lastReader = reader
        if interfaceID != self.lastInterfaceID {
            self.lastInterfaceID = interfaceID
            self.resetWiFiDetails()
            self.lastDetailsReadTS = .distantPast
        }
        
        self.requestDetails(interfaceID)
        
        let hasAddresses = self.readInterfaceStatus(interfaceID)
        let current: CounterSample?
        if reader == "interface" {
            current = hasAddresses ? self.getBytesInfo(interfaceID).map { ($0, self.sampleUptime) } : nil
        } else {
            current = self.readProcessBandwidth()
        }
        
        let adjustForVPN = self.VPNMode && self.vpnConnection
        let reachable = self.reachability.isReachable
        let usage = self.variablesQueue.sync { () -> Network_Usage? in
            guard generation == self.counterGeneration else { return nil }
            // A ranking may have sampled the counters before our request reached the service.
            let previous = self.previousCounters
            self.previousCounters = current
            // A new source or the first snapshot after an outage only establishes a baseline.
            var missing = true
            var delta = Bandwidth()
            if !sourceChanged, let previous, let current, current.uptime > previous.uptime {
                missing = false
                let elapsed = current.uptime - previous.uptime
                let maxDelta = 12_500_000_000 * elapsed // 100 Gbps
                delta.upload = max(0, current.bytes.upload - previous.bytes.upload)
                delta.download = max(0, current.bytes.download - previous.bytes.download)
                if Double(delta.upload) > maxDelta { delta.upload = 0 }
                if Double(delta.download) > maxDelta { delta.download = 0 }
                self._usage.total.upload += delta.upload
                self._usage.total.download += delta.download
                // Only rates use the VPN correction. Totals remain in bytes.
                let divisor = adjustForVPN ? elapsed * 2 : elapsed
                delta.upload = Int64((Double(delta.upload) / divisor).rounded())
                delta.download = Int64((Double(delta.download) / divisor).rounded())
            }
            self._usage.processBandwidthUnavailable = reader != "interface" && missing ? true : nil
            self._usage.bandwidth = delta
            self._usage.status = reachable
            return self._usage
        }
        if let usage { self.callback(usage) }
    }
    
    func readInterfaceStatus(_ interfaceID: String, wifiRate: (String) -> Double? = {
        CWWiFiClient.shared().interface(withName: $0)?.transmitRate()
    }) -> Bool {
        var interfaceAddresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaceAddresses) == 0 else { return false }
        defer { freeifaddrs(interfaceAddresses) }

        // getifaddrs returns a row per address. Keep every IP but query the link once.
        var link: UnsafeMutablePointer<ifaddrs>?
        var pointer = interfaceAddresses
        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }
            guard String(cString: current.pointee.ifa_name) == interfaceID else { continue }
            self.getLocalIP(current)
            if link == nil || current.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK) {
                link = current
            }
        }
        if let link {
            self.updateInterfaceInfo(link, interfaceID: interfaceID, wifiRate: wifiRate(interfaceID))
        }
        return true
    }

    private func updateInterfaceInfo(_ pointer: UnsafeMutablePointer<ifaddrs>, interfaceID: String, wifiRate: Double?) {
        let status = (pointer.pointee.ifa_flags & UInt32(IFF_UP)) != 0
        var transmitRate = wifiRate
        if transmitRate == nil, let address = pointer.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK) {
            transmitRate = 0
            if let raw = pointer.pointee.ifa_data {
                let dataPtr = raw.assumingMemoryBound(to: if_data.self)
                let ifData = dataPtr.pointee
                let baud = UInt64(ifData.ifi_baudrate)
                if baud > 0 && baud < UInt32.max {
                    transmitRate = Double(baud) / 1_000_000.0
                }
            }
            if transmitRate == 0 {
                transmitRate = self.readEthernetTransmitRate(interfaceID) ?? 0
            }
        }
        
        self.variablesQueue.sync {
            guard self._usage.interface?.BSDName == interfaceID else { return }
            self._usage.interface?.status = status
            if let transmitRate {
                self._usage.interface?.transmitRate = transmitRate
            }
        }
    }
    
    private func readEthernetTransmitRate(_ interfaceID: String) -> Double? {
        for interface in SCNetworkInterfaceCopyAll() as NSArray {
            let interface = interface as! SCNetworkInterface
            guard let name = SCNetworkInterfaceGetBSDName(interface), name as String == interfaceID,
                  SCNetworkInterfaceGetInterfaceType(interface) == kSCNetworkInterfaceTypeEthernet else {
                continue
            }
            
            var active: Unmanaged<CFDictionary>?
            guard SCNetworkInterfaceCopyMediaOptions(interface, nil, &active, nil, false),
                  let media = active?.takeRetainedValue() as? [String: Any],
                  let subType = media[kSCPropNetEthernetMediaSubType as String] as? String else {
                return nil
            }
            
            return self.ethernetTransmitRate(from: subType)
        }
        
        return nil
    }
    
    func readProcessBandwidth() -> CounterSample? {
        #if STATS_UPSTREAM
        guard let output = nettop() else { return nil }
        
        var totalUpload: Int64 = 0
        var totalDownload: Int64 = 0
        var foundCounters = false
        var firstLine = false
        output.enumerateLines { (line, _) in
            if !firstLine {
                firstLine = true
                return
            }
            
            let parsedLine = line.split(separator: ",")
            guard parsedLine.count >= 3,
                  let download = Int64(parsedLine[1]),
                  let upload = Int64(parsedLine[2]) else { return }
            foundCounters = true
            totalDownload += download
            totalUpload += upload
        }
        
        return foundCounters ? (Bandwidth(upload: totalUpload, download: totalDownload), self.sampleUptime) : nil
        #else
        guard let sample = try? RankingService.networkSample(), sample.count > 0 else { return nil }
        return (Bandwidth(upload: sample.upload, download: sample.download), sample.uptime)
        #endif
    }
    
    private func requestDetails(_ interfaceID: String) {
        guard !interfaceID.isEmpty, !self.detailsInProgress else { return }
        if Date().timeIntervalSince(self.lastDetailsReadTS) < 15 { return }
        
        self.detailsInProgress = true
        self.detailsQueue.async { [weak self] in
            guard let self else { return }
            self.getDetails(interfaceID)
            self.detailsInProgress = false
        }
    }
    
    public func getDetails() {
        self.getDetails(self.interfaceID)
    }

    private func getDetails(_ interfaceID: String) {
        guard !interfaceID.isEmpty else { return }
        
        let now = Date()
        if now.timeIntervalSince(self.lastDetailsReadTS) < 15 { return }
        
        var found = false
        for interface in SCNetworkInterfaceCopyAll() as NSArray {
            if let bsdName = SCNetworkInterfaceGetBSDName(interface as! SCNetworkInterface), bsdName as String == interfaceID,
               let type = SCNetworkInterfaceGetInterfaceType(interface as! SCNetworkInterface),
               let displayName = SCNetworkInterfaceGetLocalizedDisplayName(interface as! SCNetworkInterface),
               let address = SCNetworkInterfaceGetHardwareAddressString(interface as! SCNetworkInterface) {
                self.variablesQueue.sync {
                    if self._usage.interface?.BSDName != interfaceID {
                        self._usage.interface = Network_interface(BSDName: interfaceID)
                    }
                    self._usage.interface?.displayName = displayName as String
                    self._usage.interface?.address = address as String
                }
                found = true
                
                switch type {
                case kSCNetworkInterfaceTypeEthernet:
                    self.usage.connectionType = .ethernet
                case kSCNetworkInterfaceTypeIEEE80211, kSCNetworkInterfaceTypeWWAN:
                    self.usage.connectionType = .wifi
                case kSCNetworkInterfaceTypeBluetooth:
                    self.usage.connectionType = .bluetooth
                default:
                    self.usage.connectionType = .other
                }
            }
        }
        
        if let prefs = SCPreferencesCreate(nil, "Stats" as CFString, nil), let services = SCNetworkServiceCopyAll(prefs) as? [SCNetworkService] {
            for service in services {
                if let interface = SCNetworkServiceGetInterface(service), let name = SCNetworkInterfaceGetBSDName(interface), name as String == interfaceID,
                   let serviceID = SCNetworkServiceGetServiceID(service) {
                    let key = "State:/Network/Service/\(serviceID)/DNS" as CFString
                    if let settings = SCDynamicStoreCopyValue(nil, key) as? [String: Any] {
                        self.usage.dns = settings["ServerAddresses"] as? [String] ?? []
                    }
                }
            }
        }
        
        guard found else {
            self.usage.interface = nil
            self.usage.connectionType = nil
            self.usage.wifiDetails.reset()
            self.lastDetailsReadTS = Date()
            return
        }
        
        if self.usage.connectionType != .wifi {
            self.usage.wifiDetails.reset()
        }
        
        if !self.isUsableSSID(self.usage.wifiDetails.ssid) {
            self.usage.wifiDetails.ssid = nil
        }
        
        if self.usage.connectionType == .wifi && self.usage.wifiDetails.ssid == nil || self.usage.wifiDetails.ssid?.isEmpty == true {
            self.getWiFiDetails(interfaceID)
        }
        
        self.lastDetailsReadTS = Date()
    }
    
    private func getWiFiDetails(_ interfaceID: String) {
        guard self.usage.connectionType == .wifi else { return }
        
        if let interface = CWWiFiClient.shared().interface(withName: interfaceID) {
            if self.usage.wifiLocationAuthorization == .authorized {
                if let ssid = interface.ssid(), self.isUsableSSID(ssid) {
                    if ssid != self.usage.wifiDetails.ssid {
                        self.resetWiFiDetails()
                    }
                    self.usage.wifiDetails.ssid = ssid
                }
                if let bssid = interface.bssid() {
                    self.usage.wifiDetails.bssid = bssid
                }
            } else {
                self.usage.wifiDetails.ssid = nil
                self.usage.wifiDetails.bssid = nil
            }
            if let cc = interface.countryCode() {
                self.usage.wifiDetails.countryCode = cc
            }
            
            self.usage.wifiDetails.RSSI = interface.rssiValue()
            self.usage.wifiDetails.noise = interface.noiseMeasurement()
            
            self.usage.wifiDetails.standard = interface.activePHYMode().description
            self.usage.wifiDetails.mode = interface.interfaceMode().description
            self.usage.wifiDetails.security = interface.security().description
            
            if let ch = interface.wlanChannel() {
                self.usage.wifiDetails.channel = ch.description
                
                self.usage.wifiDetails.channelBand = ch.channelBand.description
                self.usage.wifiDetails.channelWidth = ch.channelWidth.description
                self.usage.wifiDetails.channelNumber = ch.channelNumber.description
            }
        }
    }
    
    private func observeWiFiLocationAuthorization() {
        if self.locationManager == nil {
            let manager = CLLocationManager()
            self.locationManager = manager
            manager.delegate = self
        }
        if let manager = self.locationManager {
            self.locationManagerDidChangeAuthorization(manager)
        }
    }
    
    public func requestWiFiLocationAuthorization() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.active else { return }
            let interfaceID = self.interfaceID
            guard self.wifiClient.interfaces()?.contains(where: { $0.interfaceName == interfaceID }) == true else { return }
            self.observeWiFiLocationAuthorization()
            guard let manager = self.locationManager else { return }
            switch manager.authorizationStatus {
            case .notDetermined:
                manager.requestWhenInUseAuthorization()
            case .denied, .restricted:
                self.openWiFiLocationSettings()
            default:
                break
            }
        }
    }
    
    private func openWiFiLocationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }
    
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let authorization: WiFiLocationAuthorization
        switch manager.authorizationStatus {
        case .notDetermined: authorization = .notDetermined
        case .authorizedAlways, .authorizedWhenInUse: authorization = .authorized
        default: authorization = .denied
        }
        self.detailsQueue.async { [weak self] in
            guard let self, self.active else { return }
            let changed = self.variablesQueue.sync { () -> Bool in
                guard self._usage.wifiLocationAuthorization != authorization else { return false }
                self._usage.wifiLocationAuthorization = authorization
                return true
            }
            guard changed else { return }
            self.resetWiFiDetails()
            self.getWiFiDetails(self.interfaceID)
            self.callback(self.usage)
        }
    }
    
    private func resetWiFiDetails() {
        self.variablesQueue.sync {
            self._usage.wifiDetails.reset()
        }
    }
    
    private func getLocalIP(_ pointer: UnsafeMutablePointer<ifaddrs>) {
        guard let ifaAddr = pointer.pointee.ifa_addr else { return }
        let family = ifaAddr.pointee.sa_family
        guard family == UInt8(AF_INET) || family == UInt8(AF_INET6) else { return }
        
        var ip = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(ifaAddr, socklen_t(ifaAddr.pointee.sa_len), &ip, socklen_t(ip.count), nil, socklen_t(0), NI_NUMERICHOST) == 0 else { return }
        
        let ipStr = String(cString: ip)
        guard !ipStr.isEmpty else { return }
        if family == UInt8(AF_INET) {
            self.usage.laddr.v4 = ipStr
        } else {
            self.usage.laddr.v6 = ipStr
        }
    }
    
    private func getBytesInfo(_ interfaceID: String) -> Bandwidth? {
        let index = if_nametoindex(interfaceID)
        guard index != 0 else { return nil }
        
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, Int32(index)]
        var size: size_t = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, u_int(mib.count), &buffer, &size, nil, 0) == 0 else { return nil }
        
        var offset = 0
        while offset + MemoryLayout<if_msghdr>.size <= size {
            var header = if_msghdr()
            buffer.withUnsafeBytes { src in
                _ = memcpy(&header, src.baseAddress?.advanced(by: offset), MemoryLayout<if_msghdr>.size)
            }
            guard header.ifm_msglen > 0 else { return nil }
            
            if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= size {
                var header2 = if_msghdr2()
                buffer.withUnsafeBytes { src in
                    _ = memcpy(&header2, src.baseAddress?.advanced(by: offset), MemoryLayout<if_msghdr2>.size)
                }
                if UInt32(header2.ifm_index) == index {
                    return Bandwidth(
                        upload: Int64(clamping: header2.ifm_data.ifi_obytes),
                        download: Int64(clamping: header2.ifm_data.ifi_ibytes)
                    )
                }
            }
            
            offset += Int(header.ifm_msglen)
        }
        
        return nil
    }
    
    private func nextUsageReset(after date: Date) -> Date? {
        let cal = Calendar.current
        switch self.usageResetInterval {
        case .oncePerDay:
            return cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: date))
        case .oncePerWeek:
            guard let start = cal.dateInterval(of: .weekOfYear, for: date)?.start else { return nil }
            return cal.date(byAdding: .weekOfYear, value: 1, to: start)
        case .oncePerMonth:
            guard let start = cal.dateInterval(of: .month, for: date)?.start else { return nil }
            return cal.date(byAdding: .month, value: 1, to: start)
        default:
            return nil
        }
    }
    
    private func checkUsageReset() {
        switch self.usageResetInterval {
        case .oncePerDay, .oncePerWeek, .oncePerMonth: break
        default: return
        }
        
        guard let next = self.nextUsageResetDate else {
            self.nextUsageResetDate = self.nextUsageReset(after: Date())
            return
        }
        
        if Date().timeIntervalSinceReferenceDate >= next.timeIntervalSinceReferenceDate {
            self.resetTotalNetworkUsage()
        }
    }
    
    @objc func resetTotalNetworkUsage() {
        let date = Date()
        let usage = self.variablesQueue.sync {
            self.invalidateCounters()
            self._usage.total = Bandwidth()
            self._usage.lastReset = date
            return self._usage
        }
        self.save(usage)
        self.nextUsageResetDate = self.nextUsageReset(after: date)
    }
    
    private func startListeningForWifiEvents() {
        guard !self.listeningForWifiEvents else { return }
        do {
            try self.wifiClient.startMonitoringEvent(with: .ssidDidChange)
            self.listeningForWifiEvents = true
        } catch let err as NSError {
            error("failed to start monitoring Wi-Fi events: \(err.localizedDescription)")
        }
    }
    
    private func stopListeningForWifiEvents() {
        guard self.listeningForWifiEvents else { return }
        do {
            try self.wifiClient.stopMonitoringEvent(with: .ssidDidChange)
            self.listeningForWifiEvents = false
        } catch let err as NSError {
            error("failed to stop monitoring Wi-Fi events: \(err.localizedDescription)")
        }
    }
    
    public func ssidDidChangeForWiFiInterface(withName interfaceName: String) {
        guard interfaceName == self.interfaceID else { return }
        self.resetWiFiDetails()
        self.getWiFiDetails(interfaceName)
    }
    
    private func isUsableSSID(_ ssid: String?) -> Bool {
        guard let ssid else { return false }
        return !ssid.isEmpty && ssid != "<redacted>"
    }
    
    private func ethernetTransmitRate(from mediaSubType: String) -> Double? {
        let components = mediaSubType.lowercased().components(separatedBy: "base")
        guard components.count == 2, !components[1].isEmpty else { return nil }
        
        let gigabits = components[0].hasSuffix("g")
        let value = gigabits ? String(components[0].dropLast()) : components[0]
        guard let rate = Double(value), rate.isFinite, rate > 0 else { return nil }
        
        return rate * (gigabits ? 1_000 : 1)
    }
}

#if STATS_UPSTREAM
private func nettop() -> String? {
    return processList(
        path: "/usr/bin/nettop",
        arguments: ["-P", "-L", "1", "-n", "-k", "time,interface,state,rx_dupe,rx_ooo,re-tx,rtt_avg,rcvsize,tx_win,tc_class,tc_mgt,cc_algo,P,C,R,W,arch"],
        environment: [
            "NSUnbufferedIO": "YES",
            "LC_ALL": "en_US.UTF-8"
        ],
        timeout: 5
    )
}

public class ProcessReader: Reader<[Network_Process]> {
    private let title: String = "Network"
    private let readLock = NSLock()
    private var previous: (uptime: TimeInterval, processes: [Network_Process])?
    
    private var numberOfProcesses: Int {
        get {
            return Store.shared.int(key: "\(self.title)_processes", defaultValue: 8)
        }
    }
    
    public override func setup() {
        self.popup = true
        self.preview = true
    }
    
    public override func read() {
        guard self.readLock.try() else { return }
        defer { self.readLock.unlock() }
        guard self.numberOfProcesses != 0 else {
            self.previous = nil
            return
        }
        
        guard let output = nettop() else {
            self.previous = nil
            return
        }
        
        let uptime = ProcessInfo.processInfo.systemUptime
        let date = Date()
        var list: [Network_Process] = []
        var firstLine = false
        output.enumerateLines { (line, _) in
            if !firstLine {
                firstLine = true
                return
            }
            
            let parsedLine = line.split(separator: ",")
            guard parsedLine.count >= 3,
                  let download = Int(parsedLine[1]), download >= 0,
                  let upload = Int(parsedLine[2]), upload >= 0 else { return }
            
            var process = Network_Process(time: date, download: download, upload: upload)
            
            let nameArray = parsedLine[0].split(separator: ".")
            if let pid = nameArray.last {
                process.pid = Int(pid) ?? 0
            }
            if let app = NSRunningApplication(processIdentifier: pid_t(process.pid) ) {
                process.name = app.localizedName ?? nameArray.dropLast().joined(separator: ".")
            } else {
                process.name = nameArray.dropLast().joined(separator: ".")
            }
            
            if process.name.isEmpty {
                process.name = "\(process.pid)"
            }
            
            list.append(process)
        }
        
        let interval = self.interval ?? Double(self.defaultInterval)
        let elapsed = self.previous.map { uptime - $0.uptime } ?? 0
        guard let previous = self.previous, elapsed > 0, elapsed <= interval * 3 else {
            self.previous = (uptime, list)
            self.callback([])
            return
        }
        
        var processes: [Network_Process] = []
        previous.processes.forEach { (pp: Network_Process) in
            guard let i = list.firstIndex(where: { $0.pid == pp.pid }) else { return }
            let p = list[i]
            
            let download = max(0, p.download - pp.download)
            let upload = max(0, p.upload - pp.upload)
            let time = download == 0 && upload == 0 ? pp.time : date
            list[i].time = time
            
            processes.append(Network_Process(
                pid: p.pid,
                name: p.name,
                time: time,
                download: self.rate(download, elapsed: elapsed),
                upload: self.rate(upload, elapsed: elapsed)
            ))
        }
        self.previous = (uptime, list)
        
        processes.sort {
            let firstMax = max($0.download, $0.upload)
            let secondMax = max($1.download, $1.upload)
            let firstMin = min($0.download, $0.upload)
            let secondMin = min($1.download, $1.upload)
            
            if firstMax == secondMax && firstMin == secondMin { // download and upload values are the same, sort by time
                return $0.time < $1.time
            } else if firstMax == secondMax && firstMin != secondMin { // max values are the same, min not. Sort by min values
                return firstMin < secondMin
            }
            return firstMax < secondMax // max values are not the same, sort by max value
        }
        
        self.callback(processes.suffix(self.numberOfProcesses).reversed())
    }
    
    private func rate(_ bytes: Int, elapsed: TimeInterval) -> Int {
        let rate = Double(bytes) / elapsed
        return rate >= Double(Int.max) ? Int.max : Int(rate)
    }
}

#else
public class ProcessReader: NativeProcessReader<Network_Process> {
    public init(_ module: ModuleType, callback: @escaping ([Network_Process]?) -> Void = { _ in }) {
        super.init(module, convert: {
            Network_Process(pid: $0.pid, name: $0.name, download: $0.read, upload: $0.write)
        }, callback: callback)
    }
}
#endif

internal class ConnectivityReaderWrapper {
    weak var reader: ConnectivityReader?
    
    init(_ reader: ConnectivityReader) {
        self.reader = reader
    }
}

// inspired by https://github.com/samiyr/SwiftyPing
internal class ConnectivityReader: Reader<Network_Connectivity> {
    private let variablesQueue = DispatchQueue(label: "eu.exelban.ConnectivityReaderQueue")
    
    private var httpTask: URLSessionDataTask?
    private var generation: UInt = 0
    
    private let identifier = UInt16.random(in: 0..<UInt16.max)
    private var fingerprint: UUID = UUID()
    
    static var enabled: Bool {
        get { Store.shared.bool(key: "Network_connectivityEnabled", defaultValue: false) }
        set { Store.shared.set(key: "Network_connectivityEnabled", value: newValue) }
    }
    static var configured: Bool {
        Self.enabled && !(Self.connectivityMode == .http ? Self.HTTPHost : Self.ICMPHost).isEmpty
    }
    static var pendingStatus: String {
        localizedString(Self.configured ? "Unknown" : "Disabled")
    }
    private static var ICMPHost: String {
        Store.shared.string(key: "Network_ICMPHost", defaultValue: "1.1.1.1")
    }
    private static var HTTPHost: String {
        Store.shared.string(key: "Network_HTTPHost", defaultValue: "https://captive.apple.com")
    }
    
    private var lastHost: String = ""
    private var addr: Data? = nil
    private let timeout: TimeInterval = 5
    
    public enum ConnectivityMode: String {
        case icmp
        case http
    }
    
    private static var connectivityMode: ConnectivityMode {
        ConnectivityMode(rawValue: Store.shared.string(key: "Network_connectivityMode", defaultValue: "http")) ?? .http
    }
    
    private var socket: CFSocket?
    private var socketSource: CFRunLoopSource?
    private var socketInfo: Unmanaged<ConnectivityReaderWrapper>?
    
    private var wrapper: Network_Connectivity = Network_Connectivity(status: false)
    
    private var _status: Bool? = nil
    private var status: Bool? {
        get { self.variablesQueue.sync { self._status } }
        set { self.variablesQueue.sync { self._status = newValue } }
    }
    
    private var _timeoutTimer: Timer?
    private var timeoutTimer: Timer? {
        get { self.variablesQueue.sync { self._timeoutTimer } }
        set { self.variablesQueue.sync { self._timeoutTimer = newValue } }
    }
    
    private var _isPinging: Bool = false
    private var isPinging: Bool {
        get { self.variablesQueue.sync { self._isPinging } }
        set { self.variablesQueue.sync { self._isPinging = newValue } }
    }
    
    private var resolvingHost: CFHost?
    
    private var _latency: Double? = nil
    private var latency: Double? {
        get { self.variablesQueue.sync { self._latency } }
        set { self.variablesQueue.sync { self._latency = newValue } }
    }
    
    private var _previousLatency: Double? = nil
    private var previousLatency: Double? {
        get { self.variablesQueue.sync { self._previousLatency } }
        set { self.variablesQueue.sync { self._previousLatency = newValue } }
    }
    
    private var _jitter: Double? = nil
    private var jitter: Double? {
        get { self.variablesQueue.sync { self._jitter } }
        set { self.variablesQueue.sync { self._jitter = newValue } }
    }
    
    private var pingStart: DispatchTime? = nil
    
    private struct ICMPHeader {
        public var type: UInt8
        public var code: UInt8
        public var checksum: UInt16
        public var identifier: UInt16
        public var sequenceNumber: UInt16
        public var payload: uuid_t
    }
    
    private struct IPHeader {
        public var versionAndHeaderLength: UInt8
        public var differentiatedServices: UInt8
        public var totalLength: UInt16
        public var identification: UInt16
        public var flagsAndFragmentOffset: UInt16
        public var timeToLive: UInt8
        public var `protocol`: UInt8
        public var headerChecksum: UInt16
        public var sourceAddress: (UInt8, UInt8, UInt8, UInt8)
        public var destinationAddress: (UInt8, UInt8, UInt8, UInt8)
    }
    
    override func setup() {
        self.value = nil
        self.setInterval(Store.shared.int(key: "Network_updateICMPInterval", defaultValue: ReaderIntervalDefaults.connectivity))
    }

    override func start() {
        guard Self.configured else { return }
        super.start()
    }
    
    deinit {
        self.closeConn()
    }
    
    override func pause() {
        super.pause()
        self.closeConn()
    }
    
    override func stop() {
        super.stop()
        self.closeConn()
    }
    
    private func prepare() {
        guard self.resolvingHost == nil else { return }
        let host = Self.ICMPHost
        let resolver = CFHostCreateWithName(nil, host as CFString).takeRetainedValue()
        self.resolvingHost = resolver
        let generation = self.generation
        
        DispatchQueue.global(qos: .background).async {
            guard self.active, Self.enabled, Self.connectivityMode == .icmp, Self.ICMPHost == host else { return }
            let addr = self.resolve(resolver)
            DispatchQueue.main.async {
                guard self.generation == generation else { return }
                self.resolvingHost = nil
                guard self.active, Self.enabled, Self.connectivityMode == .icmp, Self.ICMPHost == host, let addr else { return }
                self.lastHost = host
                self.addr = addr
                self.icmpCheck()
            }
        }
    }
    
    override func read() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.read() }
            return
        }
        guard self.active, Self.enabled else { return }
        if Self.connectivityMode == .http {
            if self.socket != nil { self.closeConn() }
            let host = Self.HTTPHost
            guard !host.isEmpty else { return }
            self.httpCheck(host)
        } else {
            guard !Self.ICMPHost.isEmpty else {
                if self.socket != nil {
                    self.closeConn()
                }
                return
            }
            
            self.icmpCheck()
        }
        
        if let v = self.status {
            self.wrapper.status = v
            if let l = self.latency {
                self.wrapper.latency = l
            }
            if let j = self.jitter {
                self.wrapper.jitter = j
            }
            self.callback(self.wrapper)
        }
    }
    
    private func httpCheck(_ host: String) {
        guard !self.isPinging else { return }
        self.isPinging = true
        
        let urlString = host.hasPrefix("http://") || host.hasPrefix("https://") ? host : "https://\(host)"
        guard let url = URL(string: urlString) else {
            self.status = false
            self.isPinging = false
            return
        }
        
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: self.timeout)
        request.httpMethod = "HEAD"
        
        let startTime = DispatchTime.now()
        let generation = self.generation
        func complete(_ response: URLResponse?, _ error: Error?) {
            guard self.generation == generation else { return }
            self.httpTask = nil
            defer { self.isPinging = false }
            guard let http = response as? HTTPURLResponse, (200...399).contains(http.statusCode), error == nil else {
                self.status = false
                return
            }
            // Only successful replies participate in the rolling jitter estimate.
            let endTime = DispatchTime.now()
            let elapsed = Double(endTime.uptimeNanoseconds - startTime.uptimeNanoseconds) / 1_000_000
            
            self.latency = elapsed
            if let prev = self.previousLatency {
                let d = abs(elapsed - prev)
                if self.jitter == nil {
                    self.jitter = d
                } else {
                    self.jitter! += (d - self.jitter!) / 16.0
                }
            }
            self.previousLatency = elapsed
            self.status = true
        }
        self.httpTask = URLSession.shared.dataTask(with: request) { _, response, error in
            DispatchQueue.main.async { complete(response, error) }
        }
        self.httpTask?.resume()
    }
    
    private func icmpCheck() {
        if self.addr == nil || self.lastHost != Self.ICMPHost {
            self.prepare()
            return
        }
        
        if self.socket == nil { self.openConn() }
        guard !self.isPinging && self.active, let socket = self.socket, let addr = self.addr, let data = self.request() else { return }
        self.isPinging = true
        
        let timer = Timer(timeInterval: self.timeout, target: self, selector: #selector(self.timeoutCallback), userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        self.timeoutTimer = timer
        self.pingStart = DispatchTime.now()
        
        DispatchQueue.global(qos: .background).async { [timeout] in
            guard Self.enabled, CFSocketIsValid(socket) else { return }
            CFSocketSendData(socket, addr as CFData, data as CFData, timeout)
        }
    }
    
    @objc private func timeoutCallback() {
        self.status = false
        self.isPinging = false
    }
    
    private func socketCallback(data: Data? = nil, error: CFSocketError? = nil) {
        guard let data = data, self.validateResponse(data) else { return }
        let end = DispatchTime.now()
        
        self.latency = Double(end.uptimeNanoseconds - (self.pingStart?.uptimeNanoseconds ?? 0)) / 1_000_000
        
        if let prev = self.previousLatency {
            let d = abs((self.latency ?? 0) - prev)
            if self.jitter == nil {
                self.jitter = d
            } else {
                self.jitter! += (d - self.jitter!) / 16.0
            }
        }
        self.previousLatency = self.latency
        
        self.status = error == nil
        self.isPinging = false
        self.timeoutTimer?.invalidate()
        self.timeoutTimer = nil
    }
    
    // MARK: - helpers
    
    private func validateResponse(_ data: Data) -> Bool {
        guard data.count >= MemoryLayout<ICMPHeader>.size + MemoryLayout<IPHeader>.size,
              let headerOffset = self.icmpHeaderOffset(of: data) else { return false }
        
        let payloadSize = data.count - headerOffset - MemoryLayout<ICMPHeader>.size
        let icmpHeader = data.withUnsafeBytes({ $0.load(fromByteOffset: headerOffset, as: ICMPHeader.self) })
        let payload = data.subdata(in: (data.count - payloadSize)..<data.count)
        let uuid = UUID(uuid: icmpHeader.payload)
        
        guard uuid == self.fingerprint else { return false }
        guard icmpHeader.checksum == self.computeChecksum(header: icmpHeader, additionalPayload: [UInt8](payload)) else { return false }
        guard icmpHeader.type == 0 else { return false }
        guard icmpHeader.code == 0 else { return false }
        
        return true
    }
    
    private func request() -> Data? {
        var header = ICMPHeader(
            type: 8,
            code: 0,
            checksum: 0,
            identifier: CFSwapInt16HostToBig(self.identifier),
            sequenceNumber: CFSwapInt16HostToBig(0),
            payload: self.fingerprint.uuid
        )
        
        let delta = MemoryLayout<uuid_t>.size - MemoryLayout<uuid_t>.size
        var additional = [UInt8]()
        if delta > 0 {
            additional = (0..<delta).map { _ in UInt8.random(in: UInt8.min...UInt8.max) }
        }
        
        guard let checksum = self.computeChecksum(header: header, additionalPayload: additional) else { return nil }
        header.checksum = checksum
        
        return Data(bytes: &header, count: MemoryLayout<ICMPHeader>.size) + Data(additional)
    }
    
    private func computeChecksum(header: ICMPHeader, additionalPayload: [UInt8]) -> UInt16? {
        let typecode = Data([header.type, header.code]).withUnsafeBytes { $0.load(as: UInt16.self) }
        var sum = UInt64(typecode) + UInt64(header.identifier) + UInt64(header.sequenceNumber)
        let payload = self.convert(payload: header.payload) + additionalPayload
        guard payload.count % 2 == 0 else { return nil }
        
        var i = 0
        while i < payload.count {
            guard payload.indices.contains(i + 1) else { return nil }
            sum += Data([payload[i], payload[i + 1]]).withUnsafeBytes { UInt64($0.load(as: UInt16.self)) }
            i += 2
        }
        while sum >> 16 != 0 {
            sum = (sum & 0xffff) + (sum >> 16)
        }
        guard sum < UInt16.max else { return nil }
        
        return ~UInt16(sum)
    }
    
    private func convert(payload: uuid_t) -> [UInt8] {
        let p = payload
        return [p.0, p.1, p.2, p.3, p.4, p.5, p.6, p.7, p.8, p.9, p.10, p.11, p.12, p.13, p.14, p.15].map { UInt8($0) }
    }
    
    private func icmpHeaderOffset(of packet: Data) -> Int? {
        if packet.count >= MemoryLayout<IPHeader>.size + MemoryLayout<ICMPHeader>.size {
            let ipHeader = packet.withUnsafeBytes({ $0.load(as: IPHeader.self) })
            if ipHeader.versionAndHeaderLength & 0xF0 == 0x40 && ipHeader.protocol == IPPROTO_ICMP {
                let headerLength = Int(ipHeader.versionAndHeaderLength) & 0x0F * MemoryLayout<UInt32>.size
                if packet.count >= headerLength + MemoryLayout<ICMPHeader>.size {
                    return headerLength
                }
            }
        }
        return nil
    }
    
    private func openConn() {
        let info = ConnectivityReaderWrapper(self)
        let unmanagedSocketInfo = Unmanaged.passRetained(info)
        self.socketInfo = unmanagedSocketInfo
        var context = CFSocketContext(version: 0, info: unmanagedSocketInfo.toOpaque(), retain: nil, release: nil, copyDescription: nil)
        guard let socket = CFSocketCreate(kCFAllocatorDefault, AF_INET, SOCK_DGRAM, IPPROTO_ICMP, CFSocketCallBackType.dataCallBack.rawValue, { _, callBackType, _, data, info in
            guard let info = info, let data = data else { return }
            if (callBackType as CFSocketCallBackType) == CFSocketCallBackType.dataCallBack {
                let cfdata = Unmanaged<CFData>.fromOpaque(data).takeUnretainedValue()
                let wrapper = Unmanaged<ConnectivityReaderWrapper>.fromOpaque(info).takeUnretainedValue()
                wrapper.reader?.socketCallback(data: cfdata as Data)
            }
        }, &context) else {
            unmanagedSocketInfo.release()
            self.socketInfo = nil
            return
        }
        self.socket = socket
        let handle = CFSocketGetNative(socket)
        var value: Int32 = 1
        let err = setsockopt(handle, SOL_SOCKET, SO_NOSIGPIPE, &value, socklen_t(MemoryLayout.size(ofValue: value)))
        guard err == 0 else {
            self.closeConn()
            return
        }
        self.socketSource = CFSocketCreateRunLoopSource(nil, socket, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), self.socketSource, .commonModes)
    }
    
    func closeConn() {
        guard Thread.isMainThread else {
            DispatchQueue.main.sync { self.closeConn() }
            return
        }
        if let source = self.socketSource {
            CFRunLoopSourceInvalidate(source)
            self.socketSource = nil
        }
        if let socket = self.socket {
            CFSocketInvalidate(socket)
            self.socket = nil
        }
        self.value = nil
        self.status = nil
        self.previousLatency = nil
        self.latency = nil
        self.jitter = nil
        self.wrapper = Network_Connectivity()
        self.addr = nil
        self.generation &+= 1
        if let resolver = self.resolvingHost {
            CFHostCancelInfoResolution(resolver, .addresses)
            self.resolvingHost = nil
        }
        self.isPinging = false
        self.httpTask?.cancel()
        self.httpTask = nil
        self.socketInfo?.release()
        self.socketInfo = nil
        self.timeoutTimer?.invalidate()
        self.timeoutTimer = nil
    }
    
    private func resolve(_ cfhost: CFHost) -> Data? {
        var streamError = CFStreamError()
        let status = CFHostStartInfoResolution(cfhost, .addresses, &streamError)
        guard status else { return nil }
        var success: DarwinBoolean = false
        guard let addresses = CFHostGetAddressing(cfhost, &success)?.takeUnretainedValue() as? [Data] else {
            return nil
        }
        var data: Data?
        for address in addresses {
            let addrin = address.socketAddress
            if address.count >= MemoryLayout<sockaddr>.size && addrin.sa_family == UInt8(AF_INET) {
                data = address
                break
            }
        }
        guard let data = data, !data.isEmpty else { return nil }
        return data
    }
}
