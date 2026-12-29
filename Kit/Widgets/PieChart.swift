//
//  PieChart.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 30/11/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa

public class PieChart: WidgetWrapper {
    private var displayedSegments: [ColorValue]?
    private var labelState: Bool = false
    private var monochromeState: Bool = false
    
    private let chart = MenuPieView(
        frame: NSRect(
            x: Constants.Widget.margin.x,
            y: Constants.Widget.margin.y,
            width: Constants.Widget.height,
            height: Constants.Widget.height
        ),
        segments: [], filled: true, drawValue: false, animation: false, lineCap: .butt
    )
    private var labelView: NSView? = nil
    
    private let size: CGFloat = Constants.Widget.height - (Constants.Widget.margin.y*2) + (Constants.Widget.margin.x*2)
    
    public init(title: String, config: NSDictionary?, preview: Bool = false) {
        var widgetTitle: String = title
        if config != nil {
            if let titleFromConfig = config!["Title"] as? String {
                widgetTitle = titleFromConfig
            }
        }
        
        super.init(.pieChart, title: widgetTitle, frame: CGRect(
            x: Constants.Widget.margin.x,
            y: Constants.Widget.margin.y,
            width: self.size,
            height: Constants.Widget.height - (Constants.Widget.margin.y*2)
        ))
        
        self.canDrawConcurrently = true
        
        self.chart.styleOption = MenubarStyle(module: title, type: .pieChart, preview: preview, config: config)
        if preview {
            if self.title == "CPU" {
                self.chart.setSegments([
                    ColorValue(0.16, color: NSColor.systemRed),
                    ColorValue(0.28, color: NSColor.systemBlue)
                ])
            } else if self.title == "RAM" {
                self.chart.setSegments([
                    ColorValue(0.36, color: MetricPalette.appMemory.additional as? NSColor),
                    ColorValue(0.12, color: MetricPalette.wired.additional as? NSColor),
                    ColorValue(0.08, color: MetricPalette.compressed.additional as? NSColor)
                ])
            } else if self.title == "Disk" {
                self.chart.setSegments([
                    ColorValue(0.86, color: NSColor.systemBlue)
                ])
            }
        } else {
            self.labelState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_label", defaultValue: self.labelState)
            self.monochromeState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_monochrome", defaultValue: self.monochromeState)
        }
        
        self.draw()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func draw() {
        let x: CGFloat = self.labelState ? 8 + Constants.Widget.spacing : 0
        
        self.labelView = WidgetLabelView(self.title, height: self.frame.height)
        self.labelView!.isHidden = !self.labelState
        self.alignLabel()
        
        self.addSubview(self.labelView!)
        self.addSubview(self.chart)
        
        self.chart.frame = NSRect(x: x, y: 0, width: self.frame.size.height, height: self.frame.size.height)
        
        self.setFrameSize(NSSize(width: self.size + x, height: self.frame.size.height))
        self.setWidth(self.size + x)
    }
    
    private func alignLabel() {
        let y = self.chart.styleOption?.enabled == true ? MenuText.opticalInset : 0
        self.labelView?.setFrameOrigin(NSPoint(x: 0, y: y))
    }

    public func setValue(_ list: [ColorValue]) {
        var segments = list
        
        if self.monochromeState {
            for i in 0..<segments.count {
                if let color = segments[i].color {
                    segments[i].color = color.grayscaled()
                }
            }
        }
        
        DispatchQueue.main.async(execute: {
            // ColorValue equality only compares the number. A color-only change still redraws.
            if let last = self.displayedSegments, last.elementsEqual(segments, by: {
                $0.value == $1.value && $0.color == $1.color
            }) { return }
            self.displayedSegments = segments
            self.chart.setSegments(segments)
        })
    }
    
    // MARK: - Settings
    
    public override func settings() -> NSView {
        let view = SettingsContainerView()
        self.chart.styleOption?.addSwitch(to: view) { [weak self] in
            self?.alignLabel()
            self?.chart.styleChanged()
        }
        
        view.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Label"), component: self.switchView(
                action: #selector(self.toggleLabel),
                state: self.labelState
            )),
            PreferencesRow(localizedString("Monochrome accent"), component: self.switchView(
                action: #selector(self.toggleMonochrome),
                state: self.monochromeState
            ))
        ]))
        
        return view
    }
    
    @objc private func toggleLabel(_ sender: NSControl) {
        self.labelState = controlState(sender)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_label", value: self.labelState)
        
        let x = self.labelState ? 6 + Constants.Widget.spacing : 0
        self.labelView!.isHidden = !self.labelState
        self.chart.setFrameOrigin(NSPoint(x: x, y: 0))
        self.setWidth(self.labelState ? self.size+x : self.size)
    }
    
    @objc private func toggleMonochrome(_ sender: NSControl) {
        self.monochromeState = controlState(sender)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_monochrome", value: self.monochromeState)
    }
}
