//
//  Overlay.swift
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  Text and sticker layers placed on the canvas.
//

import CoreGraphics
import Foundation

public enum OverlayKind: String, Codable, Sendable {
    case text, sticker
}

public enum OverlayFont: String, CaseIterable, Codable, Sendable, Identifiable {
    case classic, rounded, serif, mono, heavy, condensed, script, marker, typewriter, didot, futura, avenir

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .classic: "Classic"
        case .rounded: "Rounded"
        case .serif: "Serif"
        case .mono: "Mono"
        case .heavy: "Heavy"
        case .condensed: "Condensed"
        case .script: "Script"
        case .marker: "Marker"
        case .typewriter: "Typewriter"
        case .didot: "Fashion"
        case .futura: "Geometric"
        case .avenir: "Clean"
        }
    }

    /// PostScript name of an iOS system font, nil for the SF families.
    public var fontName: String? {
        switch self {
        case .script: "SnellRoundhand-Bold"
        case .marker: "MarkerFelt-Wide"
        case .typewriter: "AmericanTypewriter-Semibold"
        case .didot: "Didot-Bold"
        case .futura: "Futura-Bold"
        case .avenir: "AvenirNext-DemiBold"
        default: nil
        }
    }
}

public enum OverlayStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case plain, shadow, label, neon, outline
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .plain: "Plain"
        case .shadow: "Shadow"
        case .label: "Label"
        case .neon: "Neon"
        case .outline: "Outline"
        }
    }
}

public enum OverlayAlignment: String, CaseIterable, Codable, Sendable {
    case leading, center, trailing
}

/// sRGB colour with alpha.
public struct RGBAColor: Hashable, Codable, Sendable {
    public var r: Double, g: Double, b: Double, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }
    public static let white = RGBAColor(1, 1, 1)
    public static let black = RGBAColor(0, 0, 0)
}

public struct OverlayItem: Hashable, Codable, Sendable, Identifiable {
    public var id = UUID()
    public var kind: OverlayKind
    /// Text, or the sticker's emoji.
    public var text: String
    public var font: OverlayFont = .classic
    public var color: RGBAColor = .white
    public var style: OverlayStyle = .shadow
    public var alignment: OverlayAlignment = .center
    /// Centre, normalized and top-left based, on the canvas.
    public var center = CGPoint(x: 0.5, y: 0.5)
    /// Size relative to the canvas width (1 = default).
    public var scale: Double = 1
    /// Clockwise rotation in radians.
    public var rotation: Double = 0
    public var opacity: Double = 1

    public init(kind: OverlayKind, text: String) {
        self.kind = kind
        self.text = text
        if kind == .sticker { style = .plain; scale = 1.6 }
    }

    /// Base point size at a canvas `width` points wide.
    public func pointSize(forCanvasWidth width: CGFloat) -> CGFloat {
        width * (kind == .sticker ? 0.12 : 0.075) * CGFloat(scale)
    }
}
