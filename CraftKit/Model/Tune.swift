//
//  Tune.swift
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  The basic photo controls (light, colour, detail) and per-colour HSL.
//

import Foundation

public enum TuneTool: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable, Identifiable {
    case exposure, brightness, contrast, highlights, shadows, blackPoint, fade
    case saturation, vibrance, colorDensity, temperature, tint, hsl
    case sharpen, dehaze, glow, grain, vignette

    public var id: String { rawValue }

    public enum Section: String, CaseIterable, Sendable, Identifiable {
        case light, color, detail
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .light: "Light"
            case .color: "Color"
            case .detail: "Detail"
            }
        }
        public var tools: [TuneTool] { TuneTool.allCases.filter { $0.section == self } }
    }

    public var section: Section {
        switch self {
        case .exposure, .brightness, .contrast, .highlights, .shadows, .blackPoint, .fade: .light
        case .saturation, .vibrance, .colorDensity, .temperature, .tint, .hsl: .color
        case .sharpen, .dehaze, .glow, .grain, .vignette: .detail
        }
    }

    public var title: String {
        switch self {
        case .exposure: "Exposure"
        case .brightness: "Brightness"
        case .contrast: "Contrast"
        case .highlights: "Highlights"
        case .shadows: "Shadows"
        case .blackPoint: "Black point"
        case .fade: "Fade"
        case .saturation: "Saturation"
        case .vibrance: "Vibrance"
        case .colorDensity: "Density"
        case .temperature: "Warmth"
        case .tint: "Tint"
        case .hsl: "HSL"
        case .sharpen: "Sharpen"
        case .dehaze: "Dehaze"
        case .glow: "Glow"
        case .grain: "Grain"
        case .vignette: "Vignette"
        }
    }

    public var symbol: String {
        switch self {
        case .exposure: "plusminus.circle"
        case .brightness: "sun.max"
        case .contrast: "circle.righthalf.filled"
        case .highlights: "circle.lefthalf.striped.horizontal"
        case .shadows: "circle.lefthalf.striped.horizontal.inverse"
        case .blackPoint: "circle.fill"
        case .fade: "circle.dotted"
        case .saturation: "drop.halffull"
        case .vibrance: "triangle.lefthalf.filled"
        case .colorDensity: "drop.fill"
        case .temperature: "thermometer.medium"
        case .tint: "eyedropper.halffull"
        case .hsl: "paintpalette"
        case .sharpen: "triangle"
        case .dehaze: "aqi.medium"
        case .glow: "sparkle"
        case .grain: "circle.grid.3x3"
        case .vignette: "smallcircle.filled.circle"
        }
    }

    /// −1…1 when true, 0…1 otherwise.
    public var isBipolar: Bool {
        switch self {
        case .fade, .colorDensity, .sharpen, .glow, .grain, .hsl: false
        default: true
        }
    }

    public var range: ClosedRange<Double> { isBipolar ? -1...1 : 0...1 }
}

/// The eight HSL colour bands.
public enum HSLBand: Int, CaseIterable, Codable, Sendable, Identifiable {
    case red, orange, yellow, green, aqua, blue, purple, magenta
    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .red: "Red"
        case .orange: "Orange"
        case .yellow: "Yellow"
        case .green: "Green"
        case .aqua: "Aqua"
        case .blue: "Blue"
        case .purple: "Purple"
        case .magenta: "Magenta"
        }
    }
    /// Display colour (sRGB).
    public var rgb: (Double, Double, Double) {
        switch self {
        case .red: (0.94, 0.26, 0.26)
        case .orange: (0.98, 0.58, 0.2)
        case .yellow: (0.98, 0.86, 0.22)
        case .green: (0.3, 0.8, 0.35)
        case .aqua: (0.2, 0.82, 0.85)
        case .blue: (0.25, 0.45, 0.95)
        case .purple: (0.6, 0.35, 0.95)
        case .magenta: (0.92, 0.3, 0.75)
        }
    }
}

public struct HSLSettings: Hashable, Codable, Sendable {
    public var hue = [Double](repeating: 0, count: 8)
    public var saturation = [Double](repeating: 0, count: 8)
    public var luminance = [Double](repeating: 0, count: 8)
    public init() {}

    public var isNeutral: Bool {
        (hue + saturation + luminance).allSatisfy { abs($0) < 0.0005 }
    }
    public func isModified(_ band: HSLBand) -> Bool {
        abs(hue[band.rawValue]) + abs(saturation[band.rawValue]) + abs(luminance[band.rawValue]) > 0.0005
    }
}

public struct TuneSettings: Hashable, Codable, Sendable {
    public private(set) var values: [TuneTool: Double] = [:]
    public var hsl = HSLSettings()

    public init() {}

    public subscript(tool: TuneTool) -> Double {
        get { values[tool] ?? 0 }
        set {
            let v = min(max(newValue, tool.range.lowerBound), tool.range.upperBound)
            if abs(v) < 0.0005 { values[tool] = nil } else { values[tool] = v }
        }
    }

    public func isModified(_ tool: TuneTool) -> Bool {
        tool == .hsl ? !hsl.isNeutral : values[tool] != nil
    }
    public var isNeutral: Bool { values.isEmpty && hsl.isNeutral }

    public mutating func reset(_ tool: TuneTool) {
        if tool == .hsl { hsl = HSLSettings() } else { values[tool] = nil }
    }
    public mutating func resetAll() { values = [:]; hsl = HSLSettings() }
}
