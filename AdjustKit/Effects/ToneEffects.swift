//
//  ToneEffects.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//
//  Light sheet (Push-pull, Brilliance, Clean up) and Color sheet (Skin tone, Tint, HDR).
//  Prequel drives these with 512² LUT PNGs; AdjustKit evaluates fitted versions of those
//  grades directly in Metal (one pass, no cube to build) unless a custom LUT is supplied.
//

import CoreImage

enum ToneEffects {
    // MARK: Light

    /// Push-pull (adj-Push-pull), OBSERVED and checked against Prequel's own exports at −100,
    /// −50, 50 and 100 (mean error 0.9–1.4/255 on a photo, 6.3–11.8/255 on a vivid colour
    /// checkerboard). x > 0 "Push" (bright, airy, pastel), x < 0 "Pull" (flat, lifted blacks),
    /// mixed by |x|. Like Prequel, the grade and the mix run on sRGB-encoded values.
    static func pushPull(_ img: CIImage, _ x: CGFloat, luts: AdjustLUTSet) -> CIImage {
        if let lut = luts[x > 0 ? .push : .pull] {
            let encoded = Kernels.encodeSRGB(img)
            return Kernels.decodeSRGB(lut.applyToEncoded(encoded).mix(over: encoded, abs(x)))
        }
        return Kernels.pushPull(img, x)
    }

    /// Brilliance (adj-Brilliance), OBSERVED and checked against Prequel's own exports at
    /// −100, −50, 50 and 100 (mean error 0.9–2.2/255 on a photo, 2.4–5.1/255 on a vivid colour
    /// checkerboard). A tone mask (0 below ~0.25, 1 above ~0.56, disc-blurred 5·m) picks the
    /// mids and highlights.
    /// + : 1·m unsharp inside the mask, then a shadow-lifting, more saturated grade.
    /// − : 1·m disc blur inside the mask, then a shadow-deepening, less saturated grade.
    /// Like Prequel, the whole chain runs on sRGB-encoded values.
    static func brilliance(_ img: CIImage, _ x: CGFloat, _ s: RenderScale, luts: AdjustLUTSet) -> CIImage {
        // The whole chain runs on sRGB-encoded values, as Prequel's does.
        let encoded = Kernels.encodeSRGB(img)
        let mask = Kernels.toneWindow(img, lo0: 0.25, lo1: 0.56).discBlur(5 * s.m)
        let detail = x < 0 ? encoded.discBlur(1 * s.m) : encoded.unsharp(radius: 1 * s.m, intensity: 1)
        if let lut = luts[x > 0 ? .brilliancePlus : .brillianceMinus] {
            let graded = lut.applyToEncoded(detail.blended(with: encoded, mask: mask))
            return Kernels.decodeSRGB(graded.mix(over: encoded, abs(x)))
        }
        return Kernels.brilliance(detail: detail, original: encoded, mask: mask, x)
    }

    /// Clean up (adj-Cleanup), OBSERVED: one grade on sRGB-encoded values, mixed by x in
    /// the same encoding. The grade scales chroma about luma by a gain keyed on luma alone:
    /// midtones keep their colour, highlights lose casts (whites, skies, light skin) and deep
    /// saturated colours (pure blue) are tamed. Checked against Prequel's exports at
    /// 50/75/100: mean error 0.55–0.70/255 on a photo, 1.2–1.3/255 on a colour chart.
    static func cleanup(_ img: CIImage, _ x: CGFloat, luts: AdjustLUTSet) -> CIImage {
        if let lut = luts[.cleanup] {
            let encoded = Kernels.encodeSRGB(img)
            return Kernels.decodeSRGB(lut.applyToEncoded(encoded).mix(over: encoded, x))
        }
        return Kernels.cleanup(img, x)
    }

    // MARK: Color

    /// Skin tone (adj-Skintone), OBSERVED: x > 0 a warmer, richer grade, x < 0 a muted, pinker
    /// one, applied and mixed by |x| on sRGB-encoded values. Only reds through pinks (≈285°–30°)
    /// change, and the grade fades out on highly saturated colours; greys, greens and blues are
    /// untouched. The shipped grades are fitted tonal grades (see tonalGrade). Checked against
    /// Prequel's exports at ±50/±100: mean error 0.41–0.74/255 on a photo, 1.1–1.2/255 on a
    /// colour chart. Test your own grades on all skin tones.
    static func skinTone(_ img: CIImage, _ x: CGFloat, luts: AdjustLUTSet) -> CIImage {
        if let lut = luts[x > 0 ? .skinToneUp : .skinToneDown] {
            let encoded = Kernels.encodeSRGB(img)
            return Kernels.decodeSRGB(lut.applyToEncoded(encoded).mix(over: encoded, abs(x)))
        }
        return Kernels.skinTone(img, x)
    }

    /// Tint (adj-Tint), OBSERVED: x ≥ 0 a magenta grade, x < 0 a green grade, applied and
    /// mixed by |x| on sRGB-encoded values. Each grade shifts the channels (magenta lifts red
    /// and blue, green lifts green) and favours its own hues: magenta mutes greens and
    /// enriches pinks; green does the reverse. The shipped grades are fitted tonal grades
    /// (see tonalGrade). Checked against Prequel's exports at ±50/±100: mean error
    /// 0.67–0.91/255 on a photo, 1.0–1.1/255 on a colour chart.
    static func tint(_ img: CIImage, _ x: CGFloat, luts: AdjustLUTSet) -> CIImage {
        if let lut = luts[x >= 0 ? .tintMagenta : .tintGreen] {
            let encoded = Kernels.encodeSRGB(img)
            return Kernels.decodeSRGB(lut.applyToEncoded(encoded).mix(over: encoded, abs(x)))
        }
        return Kernels.tint(img, x)
    }

    /// HDR (adj-HDR), OBSERVED: one vivid global grade (contrast S-curve, cool cast, strong
    /// vibrance that boosts weak colour most, deeper blues and magentas), not tone mapping.
    /// Graded and mixed by x on sRGB-encoded values. The shipped grade is a fitted tonal HSL
    /// mixer between two sets of tone curves. Checked against Prequel's exports: mean error
    /// 0.9–1.3/255 on a photo (50/75/100), 1.0–1.2/255 on a colour chart, 1.6–1.8/255 on two
    /// more photos at 100.
    static func hdr(_ img: CIImage, _ x: CGFloat, luts: AdjustLUTSet) -> CIImage {
        if let lut = luts[.hdr] {
            let encoded = Kernels.encodeSRGB(img)
            return Kernels.decodeSRGB(lut.applyToEncoded(encoded).mix(over: encoded, x))
        }
        return Kernels.hdr(img, x)
    }
}
