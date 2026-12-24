//
//  BlurEffects.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//
//  Blur sheet: Mist, Gaussian, Vignette, Zoom, Radial, Directional.
//  `x` is the slider value (0…1), `s` the render scale of the current image.
//

import CoreImage

enum BlurEffects {
    /// Mist (adj-Mist), OBSERVED and checked against Prequel's own exports (mean error under
    /// 1.3/255 on a photo and a colour chart at full strength). A warm haze blooms out of the
    /// highlights. Three details matter: the chain runs on sRGB-encoded values, the highlight
    /// threshold is hard (Rec.709 luma > 0.6), and the blurs are not edge-extended, so the
    /// glow fades out toward the borders.
    static func mist(_ img: CIImage, _ x: CGFloat, _ s: RenderScale) -> CIImage {
        let e = img.extent
        let encoded = Kernels.encodeSRGB(img)
        let bloomImage = encoded.f("CIBloom", [kCIInputRadiusKey: 10 * s.w1080, kCIInputIntensityKey: 1])
            .cropped(to: e)
        // hazecolor.jpg is a flat colour: sRGB (216, 170, 127).
        let toneMask = Kernels.hazeMask(bloomImage, haze: CIVector(x: 216 / 255, y: 170 / 255, z: 127 / 255),
                                        threshold: 0.6)
        let maskGlow = toneMask.f("CIGaussianBlur", [kCIInputRadiusKey: 80 * s.m])
            .f("CIBloom", [kCIInputRadiusKey: 25 * s.m, kCIInputIntensityKey: 1.5])
            .cropped(to: e)
        let soft = maskGlow.screen(over: bloomImage)
        return Kernels.mistBlend(img, soft: soft, amount: 0.7 * x)
    }

    /// Gaussian blur (adj-GaussianBlur), OBSERVED and checked against Prequel's own exports at
    /// 25, 50 and 100 (mean error under 1.1/255 on a photo and a colour checkerboard): edge-extend,
    /// CIGaussianBlur(40·x·m), crop. The blur runs on sRGB-encoded values, as Prequel's does;
    /// blurring linear light makes edges between bright and dark areas far too bright
    /// (up to 33/255 off on the checkerboard).
    static func gaussian(_ img: CIImage, _ x: CGFloat, _ s: RenderScale) -> CIImage {
        let radius = 40 * x * s.m
        guard radius > 0.05 else { return img }
        return Kernels.decodeSRGB(Kernels.encodeSRGB(img).gaussian(radius))
    }

    /// Vignette blur (adj-Blur), OBSERVED and checked against Prequel's own exports at 25, 50
    /// and 100 (mean error 0.3–0.4/255 on a photo, 1.1–1.4/255 on a colour checkerboard).
    /// CIMaskedVariableBlur with radius 30·x·m, driven by a radial mask that is 0 in the middle
    /// and brightest in the corners. Three details matter: the blur runs on sRGB-encoded values,
    /// the mask values are used as is, and the image is edge-extended by exactly 50·m first
    /// (Prequel's ACIFilterInset pad). The pad size sets how the filter's internal pyramid
    /// lines up, so a larger or unbounded pad scores worse even in the unblurred middle.
    static func vignette(_ img: CIImage, _ x: CGFloat, _ s: RenderScale) -> CIImage {
        let radius = 30 * x * s.m
        guard radius > 0.05 else { return img }
        let e = img.extent
        let padded = Kernels.encodeSRGB(img).edgePadded(50 * s.m)
        let blurred = padded.f("CIMaskedVariableBlur", ["inputMask": Kernels.vignetteMask(e),
                                                       kCIInputRadiusKey: radius])
        return Kernels.decodeSRGB(blurred.cropped(to: e))
    }

    /// Zoom blur (adj-ZoomBlur), OBSERVED and checked against Prequel's own exports at 25, 50
    /// and 100 (mean error 0.4–0.45/255 on a photo, under 0.8/255 on a colour checkerboard):
    /// CIZoomBlur from the centre, amount 20·x, on sRGB-encoded values. CIZoomBlur's amount is
    /// relative to the image size, so it needs no `m` and the preview matches the export.
    static func zoom(_ img: CIImage, _ x: CGFloat, _ s: RenderScale) -> CIImage {
        guard x > 0.0001 else { return img }
        let blurred = Kernels.encodeSRGB(img)
            .f("CIZoomBlur", [kCIInputCenterKey: CIVector(cgPoint: s.center), "inputAmount": 20 * x])
            .cropped(to: img.extent)
        return Kernels.decodeSRGB(blurred)
    }

    /// Radial (spin) blur (adj-RadialBlur), FITTED to Prequel's own exports at 25, 50 and 100
    /// (mean error 0.4–0.8/255 on a photo, 1.0–2.3/255 on a colour checkerboard). Prequel runs
    /// its private ACIFilterRadialBlur (encrypted, not readable) twice around the centre: once
    /// sweeping forward and once back. Measured: each sweep averages evenly over an arc of
    /// θ = 0.2025·x³ radians (11.6° at full strength; 1.4° at half), circles stay round on
    /// non-square photos, edges are clamped, and the chain runs on sRGB-encoded values.
    /// Forward [0, θ] then back [−θ, 0] equals two centred sweeps of width θ, which is what
    /// runs here, each as a coarse pass plus a pass that fills its gaps.
    static func radial(_ img: CIImage, _ x: CGFloat, _ s: RenderScale) -> CIImage {
        let theta = 0.2025 * x * x * x
        let e = img.extent
        let farthest = 0.5 * hypot(e.width, e.height)
        // Sample positions about 1 px apart at the corners, at most 24 × 16 per sweep.
        let positions = Int((farthest * theta).rounded(.up))
        guard positions > 1 else { return img }
        let coarse = min(positions, 24)
        let fine = min(16, (positions + coarse - 1) / coarse)
        let step = theta / CGFloat(coarse)
        var out = Kernels.encodeSRGB(img)
        for _ in 0..<2 {
            out = Kernels.spinBlur(out, center: s.center, maxAngle: step * CGFloat(coarse - 1) / 2, samples: coarse)
            if fine > 1 {
                out = Kernels.spinBlur(out, center: s.center, maxAngle: step * CGFloat(fine - 1) / CGFloat(2 * fine),
                                       samples: fine)
            }
        }
        return Kernels.decodeSRGB(out)
    }

    /// Directional blur (adj-DirectionalBlur), OBSERVED and checked against Prequel's own
    /// exports at 25, 50 and 100 (mean error under 0.8/255 on a photo, about 1.8/255 on a colour
    /// checkerboard; a HEIC round trip alone costs 0.7 and 1.0). A motion blur that keeps the
    /// finest detail: a ~0.5 px high-pass is hard-light blended back over the motion-blurred
    /// copy, so the photo looks fast but stays crisp. The chain runs on sRGB-encoded values
    /// (in linear light it was 2–9/255 off), and the motion blur sees the photo edge-extended
    /// by Prequel's 100·m pad, so the borders don't fade.
    static func directional(_ img: CIImage, _ x: CGFloat, _ s: RenderScale, angle: CGFloat = 0) -> CIImage {
        let radius = 7 * s.w720 * x
        guard radius > 0.0001 else { return img }
        let e = img.extent
        let encoded = Kernels.encodeSRGB(img)
        // 0.5 + 0.5·(orig − blur(orig)) == (invert → α 0.5 → tiny blur) over orig
        let detail = encoded.f("CIColorInvert").opacity(0.5).gaussian(0.5 * s.w720).over(encoded).cropped(to: e)
        let motion = encoded.edgePadded(100 * s.m)
            .f("CIMotionBlur", [kCIInputRadiusKey: radius, kCIInputAngleKey: angle]).cropped(to: e)
        let sharpened = detail.f("CIHardLightBlendMode", [kCIInputBackgroundImageKey: motion])
        // Prequel feeds the radius in as the mix amount, which saturates at 1.
        return Kernels.decodeSRGB(sharpened.mix(over: encoded, radius))
    }

    /// Glow (adj-Glow), OBSERVED parameters, REBUILT ACIFilterBloom: soft-knee prefilter,
    /// blur 50·m, add back. Used by Flash glow.
    static func glow(_ img: CIImage, _ x: CGFloat, _ s: RenderScale, threshold: CGFloat = 1, knee: CGFloat = 1) -> CIImage {
        let halo = Kernels.bloomPrefilter(img, threshold: threshold, knee: knee).gaussian(50 * s.m)
        return Kernels.addHalo(img, halo: halo, amount: x)
    }
}
