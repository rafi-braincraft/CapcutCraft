//
//  CIImage+Craft.swift
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  Small Core Image helpers shared by the renderers.
//

import CoreImage

extension CIImage {
    /// Shorthand for applyingFilter.
    func f(_ name: String, _ params: [String: Any] = [:]) -> CIImage {
        applyingFilter(name, parameters: params)
    }

    /// Moves the extent's origin to (0, 0).
    var atOrigin: CIImage {
        let e = extent
        guard e.origin != .zero, !e.isInfinite else { return self }
        return transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
    }

    /// Edge pixels repeated `pad` pixels outward, but finite (custom kernels misbehave on
    /// infinite inputs: Core Image then ignores later crops).
    func edgePadded(_ pad: CGFloat) -> CIImage {
        clampedToExtent().cropped(to: extent.insetBy(dx: -ceil(pad), dy: -ceil(pad)))
    }

    /// Gaussian blur with repeated edges, cropped back to the extent.
    func gaussian(_ radius: CGFloat) -> CIImage {
        guard radius > 0.05 else { return self }
        return clampedToExtent().f("CIGaussianBlur", [kCIInputRadiusKey: radius]).cropped(to: extent)
    }

    /// Scaled (Lanczos above 0.5×, affine below) to exactly `size`, origin 0.
    func resized(to size: CGSize) -> CIImage {
        let e = extent
        guard e.width > 0, e.height > 0 else { return self }
        let sx = size.width / e.width, sy = size.height / e.height
        return atOrigin.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    /// Scales and centres the image so it covers `rect` (cropped to it).
    func filling(_ rect: CGRect) -> CIImage {
        let e = extent
        let s = max(rect.width / e.width, rect.height / e.height)
        let scaled = atOrigin.transformed(by: CGAffineTransform(scaleX: s, y: s))
        let dx = rect.midX - scaled.extent.width / 2, dy = rect.midY - scaled.extent.height / 2
        return scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: rect)
    }

    /// `self` blended onto `base` by `amount` (dissolve).
    func mixed(onto base: CIImage, amount: CGFloat) -> CIImage {
        if amount >= 0.999 { return self }
        if amount <= 0.001 { return base }
        return CK.kMix.apply(extent: base.extent, arguments: [base, self, amount]) ?? self
    }
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
