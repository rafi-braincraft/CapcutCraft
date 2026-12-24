//
//  Canvas.swift
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  Crop, rotation, straighten, flip, aspect ratio and framing.
//

import CoreGraphics
import Foundation

public enum AspectPreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case original, free, square, portrait45, portrait34, story, landscape169, landscape43, photo32

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .original: "Original"
        case .free: "Free"
        case .square: "1:1"
        case .portrait45: "4:5"
        case .portrait34: "3:4"
        case .story: "9:16"
        case .landscape169: "16:9"
        case .landscape43: "4:3"
        case .photo32: "3:2"
        }
    }

    /// Width / height; nil for Original and Free (no fixed shape).
    public var ratio: CGFloat? {
        switch self {
        case .original, .free: nil
        case .square: 1
        case .portrait45: 4.0 / 5.0
        case .portrait34: 3.0 / 4.0
        case .story: 9.0 / 16.0
        case .landscape169: 16.0 / 9.0
        case .landscape43: 4.0 / 3.0
        case .photo32: 3.0 / 2.0
        }
    }
}

public enum CanvasMode: String, Codable, Sendable, CaseIterable {
    /// Crop the photo to the shape.
    case crop
    /// Keep the whole photo and frame it on a background of the chosen shape.
    case fit
}

public enum CanvasBackground: Hashable, Codable, Sendable {
    case blur, black, white
    case color(r: Double, g: Double, b: Double)
}

public struct CanvasSettings: Hashable, Codable, Sendable {
    public var aspect: AspectPreset = .original
    public var mode: CanvasMode = .crop
    /// Crop rectangle, normalized and top-left based, in the rotated/straightened image.
    public var crop = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// Clockwise quarter turns.
    public var quarterTurns = 0
    /// Straighten angle in degrees (−45…45); the image is zoomed to fill.
    public var straighten = 0.0
    public var flipH = false
    public var flipV = false
    public var background: CanvasBackground = .blur
    /// Frame padding as a fraction of the content's long side (Fit mode).
    public var padding = 0.06

    public init() {}

    public var isIdentity: Bool {
        aspect == .original && mode == .crop && crop == CGRect(x: 0, y: 0, width: 1, height: 1)
            && quarterTurns % 4 == 0 && abs(straighten) < 0.01 && !flipH && !flipV
    }

    /// The image after rotation, before crop, for a source of `size`.
    public func orientedSize(for size: CGSize) -> CGSize {
        quarterTurns % 2 == 0 ? size : CGSize(width: size.height, height: size.width)
    }

    /// Largest rectangle with the preset's ratio, centred, normalized to `orientedSize`.
    public static func centeredCrop(ratio: CGFloat?, in size: CGSize) -> CGRect {
        guard let ratio, size.width > 0, size.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let imageRatio = size.width / size.height
        if imageRatio > ratio {
            let w = ratio / imageRatio
            return CGRect(x: (1 - w) / 2, y: 0, width: w, height: 1)
        } else {
            let h = imageRatio / ratio
            return CGRect(x: 0, y: (1 - h) / 2, width: 1, height: h)
        }
    }
}
