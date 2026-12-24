//
//  CanvasRenderer.swift
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  Geometry: quarter turns, flips, straighten (zoomed to fill), crop, and framing on a
//  background in Fit mode.
//

import CoreImage

public enum CanvasRenderer {
    /// The image turned, flipped and straightened, before the crop. Origin (0, 0).
    public static func oriented(_ img: CIImage, _ c: CanvasSettings) -> CIImage {
        var out = img.atOrigin
        let turns = ((c.quarterTurns % 4) + 4) % 4
        if turns != 0 {
            // Clockwise on screen = negative angle in Core Image's y-up space.
            out = out.transformed(by: CGAffineTransform(rotationAngle: -CGFloat(turns) * .pi / 2)).atOrigin
        }
        if c.flipH || c.flipV {
            let w = out.extent.width, h = out.extent.height
            out = out.transformed(by: CGAffineTransform(a: c.flipH ? -1 : 1, b: 0, c: 0, d: c.flipV ? -1 : 1,
                                                       tx: c.flipH ? w : 0, ty: c.flipV ? h : 0))
        }
        if abs(c.straighten) > 0.01 {
            let e = out.extent
            let a = CGFloat(c.straighten) * .pi / 180
            let scale = straightenZoom(angle: a, size: e.size)
            let t = CGAffineTransform(translationX: e.midX, y: e.midY)
                .rotated(by: -a)
                .scaledBy(x: scale, y: scale)
                .translatedBy(x: -e.midX, y: -e.midY)
            out = out.clampedToExtent().transformed(by: t).cropped(to: e)
        }
        return out
    }

    /// Zoom that keeps a rotated image covering its own frame.
    static func straightenZoom(angle a: CGFloat, size: CGSize) -> CGFloat {
        let c = abs(cos(a)), s = abs(sin(a))
        return max((size.width * c + size.height * s) / size.width, (size.width * s + size.height * c) / size.height)
    }

    /// Crop rectangle in pixels (Core Image space) for an oriented image of `size`.
    public static func cropRect(_ c: CanvasSettings, orientedSize size: CGSize) -> CGRect {
        let n = c.crop
        let r = CGRect(x: n.minX * size.width, y: (1 - n.maxY) * size.height,
                       width: n.width * size.width, height: n.height * size.height)
        return r.integral.intersection(CGRect(origin: .zero, size: size))
    }

    /// Final canvas size for a source of `size` (before any export scaling).
    public static func outputSize(_ c: CanvasSettings, sourceSize size: CGSize) -> CGSize {
        let oriented = c.orientedSize(for: size)
        let crop = cropRect(c, orientedSize: oriented).size
        guard c.mode == .fit else { return crop }
        return frameSize(content: crop, ratio: c.aspect.ratio, padding: c.padding)
    }

    static func frameSize(content: CGSize, ratio: CGFloat?, padding: Double) -> CGSize {
        let p = CGFloat(padding)
        let r = ratio ?? content.width / max(content.height, 1)
        let paddedW = content.width * (1 + 2 * p), paddedH = content.height * (1 + 2 * p)
        if paddedW / paddedH > r {
            return CGSize(width: paddedW.rounded(), height: (paddedW / r).rounded())
        }
        return CGSize(width: (paddedH * r).rounded(), height: paddedH.rounded())
    }

    /// Applies the whole canvas step. The result's origin is (0, 0).
    public static func apply(_ c: CanvasSettings, to img: CIImage) -> CIImage {
        guard !c.isIdentity else { return img.atOrigin }
        let o = oriented(img, c)
        let crop = cropRect(c, orientedSize: o.extent.size)
        let content = o.cropped(to: crop).atOrigin
        guard c.mode == .fit else { return content }

        // The frame already holds the content plus padding on its tight axis: centre it.
        let size = frameSize(content: content.extent.size, ratio: c.aspect.ratio, padding: c.padding)
        let canvas = CGRect(origin: .zero, size: size)
        let placed = content.transformed(by: CGAffineTransform(
            translationX: ((size.width - content.extent.width) / 2).rounded(),
            y: ((size.height - content.extent.height) / 2).rounded()))
        return placed.composited(over: background(c.background, content: content, canvas: canvas))
    }

    static func background(_ bg: CanvasBackground, content: CIImage, canvas: CGRect) -> CIImage {
        func solid(_ r: Double, _ g: Double, _ b: Double) -> CIImage {
            let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            let color = CIColor(red: r, green: g, blue: b, alpha: 1, colorSpace: space) ?? CIColor(red: r, green: g, blue: b)
            return CIImage(color: color).cropped(to: canvas)
        }
        switch bg {
        case .black: return solid(0, 0, 0)
        case .white: return solid(1, 1, 1)
        case .color(let r, let g, let b): return solid(r, g, b)
        case .blur:
            let filled = content.filling(canvas)
            let blurred = filled.gaussian(max(canvas.width, canvas.height) * 0.07)
            return (CK.kDim.apply(extent: canvas, arguments: [blurred, 0.25]) ?? blurred).cropped(to: canvas)
        }
    }
}
