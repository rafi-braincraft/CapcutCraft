//
//  DetailEffects.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//
//  Details sheet: Unsharp, Clarity, Midtone details.
//

import CoreImage

enum DetailEffects {
    /// Ultrasharp (adj-Ultrasharp, parameter SSVAR_adj_tt_unsharp), OBSERVED: two unsharp masks,
    /// wide then fine, on an ease-out curve, blended over the photo at a fixed 30 %. Two
    /// details matter, both measured from Prequel's exports: the chain runs on sRGB-encoded
    /// values, and the wide pass is clipped to 0…1 before the fine pass (its intensity of up
    /// to 6 overshoots a lot); the fine pass is not clipped before the blend. Checked against
    /// Prequel's exports at 50/75/100: mean error 1.6–2.1/255 on a photo, 1.4–1.5/255 on a
    /// colour chart, about what HEIC compression alone costs on this much fine detail.
    static func unsharp(_ img: CIImage, _ x: CGFloat, _ s: RenderScale) -> CIImage {
        let ease = 1 - pow(1 - x, 2)
        guard ease > 0.0001 else { return img }
        let encoded = Kernels.encodeSRGB(img)
        let wide = encoded.unsharp(radius: (0.4 + 0.4 * x) * 20 * s.m, intensity: ease * 6).f("CIColorClamp")
        let fine = wide.unsharp(radius: 0.8 * s.m, intensity: ease * 2.5)
        return Kernels.decodeSRGB(fine.mix(over: encoded, 0.3))
    }

    /// Clarity (adj-Clarity), FITTED: Prequel's ACIFilterClarity is private, but its exports
    /// match an unsharp mask on sRGB-encoded values whose radius grows with the slider:
    /// radius 10·x·m, intensity 0.5 + 0.266·x. Checked at 50/75/100: mean error
    /// 0.6–0.7/255 on a photo, 1.1/255 on a colour chart.
    static func clarity(_ img: CIImage, _ x: CGFloat, _ s: RenderScale) -> CIImage {
        let radius = 10 * x * s.m
        guard radius > 0.05 else { return img }
        return Kernels.decodeSRGB(Kernels.encodeSRGB(img).unsharp(radius: radius, intensity: 0.5 + 0.266 * x))
    }

    /// Midtone details (adj-MidtoneDetails), OBSERVED. x −1…1, inside a midtone mask:
    /// − : disc blur |x|·10·m, blended at 60 %.  + : 15·m unsharp, blended at 80 %, whose
    /// intensity eases from 2 at x = 0.5 to 1.2 at x = 1. The result is mixed in by |x|. Like
    /// Prequel's, the chain runs on sRGB-encoded values. The mask is fitted to Prequel's
    /// mask_1.png (see adjMidtoneMask). Checked against Prequel's exports at ±50/±100: mean
    /// error 0.27–0.62/255 on a photo, 1.0–1.2/255 on a colour chart.
    static func midtoneDetails(_ img: CIImage, _ x: CGFloat, _ s: RenderScale) -> CIImage {
        let encoded = Kernels.encodeSRGB(img)
        let mask = Kernels.midtoneMask(encoded)
        let branch: CIImage
        if x < 0 {
            let soft = encoded.discBlur(abs(x) * 10 * s.m)
            branch = soft.blended(with: encoded, mask: mask).mix(over: encoded, 0.6)
        } else {
            // getIntensity(): 0.05 − 0.02·reverseHalf, reverseHalf = |1 − 2x| for x ≥ 0.5
            let reverseHalf: CGFloat = x >= 0.5 ? abs(1 - 2 * x) : 0
            let detail = encoded.unsharp(radius: 15 * s.m, intensity: (0.05 - 0.02 * reverseHalf) * 40)
            branch = detail.blended(with: encoded, mask: mask).mix(over: encoded, 0.8)
        }
        return Kernels.decodeSRGB(branch.mix(over: encoded, abs(x)))
    }
}
