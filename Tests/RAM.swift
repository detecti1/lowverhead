//
//  RAM.swift
//  Tests
//
//  Created by Serhiy Mytrovtsiy on 16/04/2022.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2022 Serhiy Mytrovtsiy. All rights reserved.
//

import XCTest
import RAM

class RAM: XCTestCase {
    func testProcessReader_parseProcess() throws {
        // A live PID lets NSRunningApplication replace the fixture name with a host app's name.
        let pid = Int(Int32.max)
        var process = ProcessReader.parseProcess("\(pid)  lldb-rpc-server  611M")
        XCTAssertEqual(process.pid, pid)
        XCTAssertEqual(process.name, "lldb-rpc-server")
        XCTAssertEqual(process.usage, 611 * Double(1024 * 1024))
        
        process = ProcessReader.parseProcess("\(pid)   WindowServer     210M")
        XCTAssertEqual(process.pid, pid)
        XCTAssertEqual(process.name, "WindowServer")
        XCTAssertEqual(process.usage, 210 * Double(1024 * 1024))
        
        process = ProcessReader.parseProcess("\(pid)  phpstorm         1819M")
        XCTAssertEqual(process.pid, pid)
        XCTAssertEqual(process.name, "phpstorm")
        XCTAssertEqual(process.usage, 1819 * Double(1024 * 1024))
        
        process = ProcessReader.parseProcess("\(pid)   NotificationCent 62M")
        XCTAssertEqual(process.pid, pid)
        XCTAssertEqual(process.name, "NotificationCent")
        XCTAssertEqual(process.usage, 62 * Double(1024 * 1024))
        
        process = ProcessReader.parseProcess("\(pid)    SafariCloudHisto 1608K")
        XCTAssertEqual(process.pid, pid)
        XCTAssertEqual(process.name, "SafariCloudHisto")
        XCTAssertEqual(process.usage, 1608 * Double(1024))
        
        process = ProcessReader.parseProcess("\(pid)    WindowServer     1442M+ ")
        XCTAssertEqual(process.pid, pid)
        XCTAssertEqual(process.name, "WindowServer")
        XCTAssertEqual(process.usage, 1442 * Double(1024 * 1024))
        
        process = ProcessReader.parseProcess("\(pid)    Finder           488M+ ")
        XCTAssertEqual(process.pid, pid)
        XCTAssertEqual(process.name, "Finder")
        XCTAssertEqual(process.usage, 488 * Double(1024 * 1024))
        
        process = ProcessReader.parseProcess("\(pid)* AutoCAD LT 2023  11G  ")
        XCTAssertEqual(process.pid, pid)
        XCTAssertEqual(process.name, "AutoCAD LT 2023")
        XCTAssertEqual(process.usage, 11 * Double(1024 * 1024 * 1024))
    }
    
    func testKernelTask() throws {
        var process = ProcessReader.parseProcess("0      kernel_task      270M ")
        XCTAssertEqual(process.pid, 0)
        XCTAssertEqual(process.name, "kernel_task")
        XCTAssertEqual(process.usage, 270 * Double(1024 * 1024))
        
        process = ProcessReader.parseProcess("0     kernel_task      280M")
        XCTAssertEqual(process.pid, 0)
        XCTAssertEqual(process.name, "kernel_task")
        XCTAssertEqual(process.usage, 280 * Double(1024 * 1024))
    }
    
    func testSizes() throws {
        var process = ProcessReader.parseProcess("0  com.apple.Virtua 8463M")
        XCTAssertEqual(process.pid, 0)
        XCTAssertEqual(process.name, "com.apple.Virtua")
        XCTAssertEqual(process.usage, 8463 * Double(1024 * 1024))
        
        process = ProcessReader.parseProcess("0  Safari           658M")
        XCTAssertEqual(process.pid, 0)
        XCTAssertEqual(process.name, "Safari")
        XCTAssertEqual(process.usage, 658 * Double(1024 * 1024))
    }
    
    func testBinaryUnitsAndSuffixes() throws {
        XCTAssertEqual(ProcessReader.parseProcess("0  kernel_task  512B").usage, 512)
        XCTAssertEqual(ProcessReader.parseProcess("0  kernel_task  2K-").usage, 2048)
        XCTAssertEqual(ProcessReader.parseProcess("0  kernel_task  4099M").usage, 4_298_113_024)
        XCTAssertEqual(ProcessReader.parseProcess("0  kernel_task  4099M+").usage, 4_298_113_024)
        XCTAssertEqual(ProcessReader.parseProcess("0  kernel_task  4G+").usage, 4_294_967_296)
        XCTAssertEqual(ProcessReader.parseProcess("0  kernel_task  2T").usage, 2_199_023_255_552)
    }
}
