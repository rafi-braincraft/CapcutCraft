//
//  ToneRenderers.swift
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  Tune (basic controls) and Looks (graded filters).
//

import AdjustKit
import CoreImage

enum TuneRenderer {
    static func apply(_ t: TuneSettings, to img: CIImage, time: Double) -> CIImage {
        guard !t.isNeutral else { return img }
        let e = img.extent
        let s = RenderScale(e)
        var out = img

        // Detail stage first (works on the original contrast).
        if t[.dehaze] != 0 { out = dehaze(out, t[.dehaze], s) }
        if t[.sharpen] > 0 {
            out = out.clampedToExtent()
                .f("CISharpenLuminance", [kCIInputSharpnessKey: 0.9 * t[.sharpen], kCIInputRadiusKey: 1.6 * s.m])
                .cropped(to: e)
        }

        func v4(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> CIVector { CIVector(x: a, y: b, z: c, w: d) }
        let h = t.hsl
        let args: [Any] = [out,
                           v4(t[.exposure] * 2, t[.brightness], t[.contrast], t[.saturation]),
                           v4(t[.highlights], t[.shadows], t[.blackPoint], t[.fade]),
                           v4(t[.vibrance], t[.temperature], t[.tint], t[.colorDensity]),
                           v4(t[.vignette], 0, 0, 0), CK.rect(e),
                           v4(h.hue[0], h.hue[1], h.hue[2], h.hue[3]), v4(h.hue[4], h.hue[5], h.hue[6], h.hue[7]),
                           v4(h.saturation[0], h.saturation[1], h.saturation[2], h.saturation[3]),
                           v4(h.saturation[4], h.saturation[5], h.saturation[6], h.saturation[7]),
                           v4(h.luminance[0], h.luminance[1], h.luminance[2], h.luminance[3]),
                           v4(h.luminance[4], h.luminance[5], h.luminance[6], h.luminance[7])]
        out = CK.kTune.apply(extent: e, arguments: args) ?? out

        if t[.glow] > 0 { out = glow(out, t[.glow], s) }
        if t[.grain] > 0 { out = grain(out, amount: t[.grain], s, time: time) }
        return out
    }

    /// Haze removal: subtract a blurred estimate of the veil, then restore contrast.
    static func dehaze(_ img: CIImage, _ x: Double, _ s: RenderScale) -> CIImage {
        let e = img.extent
        let veil = img.f("CIColorMatrix", [
            "inputRVector": CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0),
            "inputGVector": CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0),
            "inputBVector": CIVector(x: 0.33, y: 0.33, z: 0.33, w: 0)]).gaussian(40 * s.m)
        let k = (x > 0 ? 0.3 : 0.5) * x
        // out = (img − k·veil) / (1 − k·veil), then a saturation touch.
        let num = img.f("CISubtractBlendMode", [kCIInputBackgroundImageKey: img, kCIInputImageKey: veil.f("CIColorMatrix", [
            "inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0)])])
        let gain = 1 / max(1 - 0.35 * k, 0.4)
        return num.f("CIColorMatrix", ["inputRVector": CIVector(x: gain, y: 0, z: 0, w: 0),
                                       "inputGVector": CIVector(x: 0, y: gain, z: 0, w: 0),
                                       "inputBVector": CIVector(x: 0, y: 0, z: gain, w: 0)])
            .f("CIColorControls", [kCIInputSaturationKey: 1 + 0.1 * x])
            .cropped(to: e)
    }

    static func glow(_ img: CIImage, _ x: Double, _ s: RenderScale) -> CIImage {
        let highlights = CK.kHighlights.apply(extent: img.extent, arguments: [img, 0.72, 0.2, CIVector(x: 1, y: 0.97, z: 0.92, w: 1)]) ?? img
        let halo = highlights.gaussian(28 * s.m)
        return CK.kAddGlow.apply(extent: img.extent, arguments: [img, halo, 0.75 * x]) ?? img
    }

    /// Animated per frame (`time`) in video, fixed for photos.
    static func grain(_ img: CIImage, amount: Double, _ s: RenderScale, time: Double, chroma: Double = 0.15) -> CIImage {
        let seed = (floor(time * 24) * 13.37).truncatingRemainder(dividingBy: 997)
        return CK.kGrain.apply(extent: img.extent, arguments: [img, amount, 1.25 * s.m, seed, chroma]) ?? img
    }
}

enum LookRenderer {
    static func apply(_ look: Look, amount: Double, to img: CIImage, time: Double) -> CIImage {
        guard amount > 0.001 else { return img }
        let p = look.params
        let e = img.extent
        let s = RenderScale(e)
        func tint(_ t: TintColor) -> CIVector { CIVector(x: t.r, y: t.g, z: t.b, w: t.amount) }
        var out = CK.kLook.apply(extent: e, arguments: [
            img,
            CIVector(x: p.exposure, y: p.contrast, z: p.blackLift, w: p.whitePoint),
            CIVector(x: p.saturation, y: p.vibrance, z: p.temperature, w: p.tint),
            tint(p.shadowTint), tint(p.highlightTint), tint(p.mono),
            CIVector(x: amount, y: p.balance, z: p.hueShift, w: 0),
        ]) ?? img

        if p.halation > 0 {
            let red = CK.kHighlights.apply(extent: e, arguments: [out, 0.7, 0.2, CIVector(x: 1, y: 0.45, z: 0.25, w: 1)]) ?? out
            out = CK.kAddGlow.apply(extent: e, arguments: [out, red.gaussian(14 * s.m), 1.2 * p.halation * amount]) ?? out
        }
        if p.vignette > 0 {
            var v = TuneSettings()
            v[.vignette] = p.vignette * amount
            out = TuneRenderer.apply(v, to: out, time: time)
        }
        if p.grain > 0 {
            out = TuneRenderer.grain(out, amount: p.grain * amount, s, time: time, chroma: p.mono.amount > 0 ? 0 : 0.2)
        }
        return out
    }
}
