//
//  Repeater.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 27/06/2022.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2022 Serhiy Mytrovtsiy. All rights reserved.
//

import Foundation

private enum RepeaterState {
    case paused
    case running
}

internal class Repeater {
    private let callback: () -> Void
    private let alignPeriod: Bool
    private var state: RepeaterState = .paused
    
    private let queue = DispatchQueue(label: "eu.exelban.Stats.Repeater", qos: .default)
    private let timer: DispatchSourceTimer
    
    internal init(seconds: Int, alignPeriod: Bool = false, callback: @escaping () -> Void) {
        self.timer = DispatchSource.makeTimerSource(queue: self.queue)
        self.alignPeriod = alignPeriod
        self.callback = callback
        self.setupTimer(seconds)
    }
    
    deinit {
        self.timer.setEventHandler {}
        self.timer.cancel()
        if self.state == .paused {
            self.timer.resume()
            self.state = .running
        }
    }
    
    private func setupTimer(_ interval: Int) {
        let now = DispatchTime.now()
        let uptime = Double(now.uptimeNanoseconds) / 1e9
        let phase = alignPeriod && interval > 0 ? uptime.truncatingRemainder(dividingBy: Double(interval)) : 0
        self.timer.schedule(
            deadline: now + (Double(interval) - phase),
            repeating: .seconds(interval),
            leeway: .milliseconds(200)
        )
        self.timer.setEventHandler { [weak self] in
            self?.callback()
        }
    }
    
    internal func start(immediate: Bool = false) {
        guard self.state == .paused else { return }
        // A period boundary can be imminent. Serialize the initial sample
        // with the timer so it cannot race the next sample on the same reader.
        if immediate {
            self.queue.async { [callback] in callback() }
        }
        self.timer.resume()
        self.state = .running
    }
    
    internal func pause() {
        guard self.state == .running else { return }
        
        self.timer.suspend()
        self.state = .paused
    }
    
    internal func reset(seconds: Int, restart: Bool = false) {
        if self.state == .running {
            self.pause()
        }
        
        self.setupTimer(seconds)
        
        if restart {
            if !self.alignPeriod { self.callback() }
            self.start(immediate: self.alignPeriod)
        }
    }
}
