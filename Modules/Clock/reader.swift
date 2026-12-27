//
//  reader.swift
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 05/03/2026
//  Using Swift 6.0
//  Running on macOS 26.3
//
//  Copyright © 2026 Serhiy Mytrovtsiy. All rights reserved.
//  

import Foundation
import Kit
import Network

internal class ClockReader: Reader<Date> {
    static var ntpEnabled: Bool {
        get { Store.shared.bool(key: "Clock_ntpEnabled", defaultValue: false) }
        set { Store.shared.set(key: "Clock_ntpEnabled", value: newValue) }
    }

    private let queue = DispatchQueue(label: "eu.exelban.Stats.Clock.ntp.sync", qos: .utility)
    private var connection: NWConnection?
    private var offset: TimeInterval = 0

    public override func setup() {
        self.alignToSecondBoundary = true
    }

    public override func start() {
        let wasActive = self.active
        super.start()
        if !wasActive && self.active { self.syncWithNTP() }
    }

    public override func pause() {
        super.pause()
        self.cancelSync()
    }

    public override func stop() {
        super.stop()
        self.cancelSync()
    }

    private func cancelSync() {
        self.queue.sync {
            self.connection?.cancel()
            self.connection = nil
            self.offset = 0
            self.alignOffset = 0
        }
    }

    public override func read() {
        let date = Self.ntpEnabled ? Date().addingTimeInterval(self.queue.sync { self.offset }) : Date()
        self.callback(date)

        if Calendar.current.component(.second, from: date) == 0 {
            self.syncWithNTP()
        }
    }

    private func syncWithNTP() {
        guard Self.ntpEnabled else { return }
        self.queue.sync {
            guard self.active, self.connection == nil, Self.ntpEnabled else { return }
            let server = Store.shared.string(key: "Clock_ntpServer", defaultValue: "pool.ntp.org")
            guard !server.isEmpty else { return }

            // Keep DNS resolution and UDP I/O cancellable throughout the request.
            let request = NWConnection(host: NWEndpoint.Host(server), port: 123, using: .udp)
            self.connection = request
            request.start(queue: self.queue)
            var packet = Data(count: 48)
            packet[0] = 0x1B
            request.send(content: packet, completion: .idempotent)
            request.receiveMessage { [weak self, weak request] data, _, _, error in
                guard let self, let request, self.connection === request else { return }
                request.cancel()
                self.connection = nil
                guard self.active, Self.ntpEnabled, error == nil, let data, data.count >= 48 else { return }
                let seconds1900 = data[40..<44].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                let serverDate = Date(timeIntervalSince1970: TimeInterval(seconds1900) - 2_208_988_800)
                self.offset = serverDate.timeIntervalSinceNow
                self.alignOffset = self.offset
            }
            self.queue.asyncAfter(deadline: .now() + 2) { [weak self, weak request] in
                guard let self, let request, self.connection === request else { return }
                request.cancel()
                self.connection = nil
            }
        }
    }
}
