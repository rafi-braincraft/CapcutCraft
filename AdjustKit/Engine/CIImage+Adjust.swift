//
//  CIImage+Adjust.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//
//  Small building blocks that mirror Prequel's ACIFilter* helpers.
//

import CoreImage

extension CIImage {
    /// Shorthand for `applyingFilter`.
    func f(_ name: String, _ parameters: [String: Any] = [:]) -> CIImage {
        applyingFilter(name, parameters: parameters)
    }

    /// The same image with its extent starting at (0, 0).
    var normalizedToOrigin: CIImage {
        extent.origin == .zero ? self
            : transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
    }

    /// ACIFilterInset(−d) … ACIFilterInset(+d): grow the canvas with edge pixels before a
    /// blur or warp so borders don't fade to black.
    func edgePadded(_ d: CGFloat) -> CIImage {
        clampedToExtent().cropped(to: extent.insetBy(dx: -d, dy: -d))
    }

    /// ACIFilterMix: `mix(background, self, t)`. Prequel uses it as the amount of most tools.
    func mix(over background: CIImage, _ t: CGFloat) -> CIImage {
        let t = max(0, min(1, t))
        if t == 0 { return background }
        if t == 1 { return cropped(to: background.extent) }
        return background.f("CIDissolveTransition", [kCIInputTargetImageKey: self, kCIInputTimeKey: t])
            .cropped(to: background.extent)
    }

    /// ACIFilterOpacity.
    func opacity(_ a: CGFloat) -> CIImage {
        f("CIColorMatrix", ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: a)])
    }

    /// ACIFilterApplyMask: keep `self` where `mask` is white, transparent elsewhere.
    func masked(by mask: CIImage) -> CIImage {
        f("CIBlendWithMask", [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask])
    }

    /// `self` where the mask is white, `background` where it is black.
    func blended(with background: CIImage, mask: CIImage) -> CIImage {
        f("CIBlendWithMask", [kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask])
    }

    func over(_ background: CIImage) -> CIImage { composited(over: background) }

    func screen(over background: CIImage) -> CIImage {
        f("CIScreenBlendMode", [kCIInputBackgroundImageKey: background])
    }

    func added(to background: CIImage) -> CIImage {
        f("CIAdditionCompositing", [kCIInputBackgroundImageKey: background])
    }

    /// Stretch (or aspect-fill) an image such as a mask or depth map onto `rect`.
    func scaled(toFill rect: CGRect, keepAspect: Bool = false) -> CIImage {
        guard extent.width > 0, extent.height > 0 else { return self }
        let sx = rect.width / extent.width, sy = rect.height / extent.height
        let s = max(sx, sy)
        let scaled = transformed(by: keepAspect ? CGAffineTransform(scaleX: s, y: s)
                                                : CGAffineTransform(scaleX: sx, y: sy))
        return scaled
            .transformed(by: CGAffineTransform(translationX: rect.midX - scaled.extent.midX,
                                               y: rect.midY - scaled.extent.midY))
            .cropped(to: rect)
    }

    /// Edge-clamped Gaussian blur, cropped back to `extent`.
    func gaussian(_ radius: CGFloat) -> CIImage {
        guard radius > 0.05 else { return self }
        return clampedToExtent().f("CIGaussianBlur", [kCIInputRadiusKey: radius]).cropped(to: extent)
    }

    /// Edge-clamped disc (bokeh) blur.
    func discBlur(_ radius: CGFloat) -> CIImage {
        guard radius > 0.05 else { return self }
        return clampedToExtent().f("CIDiscBlur", [kCIInputRadiusKey: radius]).cropped(to: extent)
    }

    /// Edge-clamped unsharp mask (no dark halo along the borders).
    func unsharp(radius: CGFloat, intensity: CGFloat) -> CIImage {
        clampedToExtent()
            .f("CIUnsharpMask", [kCIInputRadiusKey: radius, kCIInputIntensityKey: intensity])
            .cropped(to: extent)
    }

    /// Multiply the colour channels by `k` (alpha unchanged).
    func scaledRGB(_ k: CGFloat) -> CIImage {
        f("CIColorMatrix", ["inputRVector": CIVector(x: k, y: 0, z: 0, w: 0),
                            "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
                            "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0)])
    }

    /// Turn any single-channel image (Vision masks, depth buffers) into grey RGB.
    var greyFromMaxComponent: CIImage { f("CIMaximumComponent") }
}
