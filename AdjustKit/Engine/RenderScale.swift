//
//  RenderScale.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//

import CoreGraphics

/// Resolution independence, as in Prequel's `init.js`: every pixel-sized constant is
/// multiplied by `m` (short side / 1080), so a 1600 px preview and a 4K export look the same.
public struct RenderScale: Sendable {
    public let extent: CGRect

    public init(_ extent: CGRect) { self.extent = extent }

    /// `aCore.multiplier`: short side / 1080.
    public var m: CGFloat { min(extent.width, extent.height) / 1080 }
    /// Some packages scale by `outputSize.width / 720` instead.
    public var w720: CGFloat { extent.width / 720 }
    public var w1080: CGFloat { extent.width / 1080 }
    public var center: CGPoint { CGPoint(x: extent.midX, y: extent.midY) }
    /// Half the diagonal: the distance from the centre to a corner.
    public var halfDiagonal: CGFloat { 0.5 * hypot(extent.width, extent.height) }
}
