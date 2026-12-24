//
//  Beauty.swift
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  Face retouching: skin, teeth, eyes and face shape. Works on detected faces.
//

import Foundation

public enum BeautyTool: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable, Identifiable {
    case smooth, evenTone, matte, brighten, teeth, eyes, eyeColor, slim, enlargeEyes, nose

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .smooth: "Smooth"
        case .evenTone: "Even tone"
        case .matte: "Matte"
        case .brighten: "Brighten"
        case .teeth: "Teeth"
        case .eyes: "Eyes"
        case .eyeColor: "Eye color"
        case .slim: "Slim face"
        case .enlargeEyes: "Big eyes"
        case .nose: "Nose"
        }
    }

    public var symbol: String {
        switch self {
        case .smooth: "wand.and.stars"
        case .evenTone: "circle.lefthalf.filled.righthalf.striped.horizontal"
        case .matte: "circle.dashed"
        case .brighten: "sun.min"
        case .teeth: "mouth"
        case .eyes: "eye"
        case .eyeColor: "eye.circle"
        case .slim: "arrow.right.and.line.vertical.and.arrow.left"
        case .enlargeEyes: "plus.magnifyingglass"
        case .nose: "arrow.left.and.right.righttriangle.left.righttriangle.right"
        }
    }

    /// Shape tools can go both ways.
    public var isBipolar: Bool { self == .slim || self == .enlargeEyes || self == .nose }
    public var range: ClosedRange<Double> { isBipolar ? -1...1 : 0...1 }
    public var isShape: Bool { self == .slim || self == .enlargeEyes || self == .nose }
}

public struct BeautySettings: Hashable, Codable, Sendable {
    public private(set) var values: [BeautyTool: Double] = [:]
    /// Iris colour for Eye color, as a hue (0…1).
    public var eyeHue = 0.58

    public init() {}

    public subscript(tool: BeautyTool) -> Double {
        get { values[tool] ?? 0 }
        set {
            let v = min(max(newValue, tool.range.lowerBound), tool.range.upperBound)
            if abs(v) < 0.0005 { values[tool] = nil } else { values[tool] = v }
        }
    }

    public func isModified(_ tool: BeautyTool) -> Bool { values[tool] != nil }
    public var hasChanges: Bool { !values.isEmpty }
    public var hasShapeChanges: Bool { values.keys.contains { $0.isShape } }
    public mutating func reset(_ tool: BeautyTool) { values[tool] = nil }
    public mutating func resetAll() { values = [:] }
}
