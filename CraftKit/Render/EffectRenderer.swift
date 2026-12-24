//
//  EffectRenderer.swift
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  Renders each effect. Sizes scale with the image (RenderScale.m), so a preview and the
//  full-size export look the same.
//

import AdjustKit
import CoreImage

enum EffectRenderer {
    static func apply(_ fx: EffectInstance, to img: CIImage, time: Double) -> CIImage {
        let kind = fx.kind
        let amount = fx.amount
        guard amount > 0.001 || !kind.hasAmount(variant: fx.variant) else { return img }
        let e = img.extent
        let s = RenderScale(e)
        let m = s.m
        let seed = Double(fx.seed % 997) * 0.731
        let t = kind.isAnimated ? time : 0
        func p(_ a: Double) -> CIVector { CIVector(x: a, y: t, z: seed, w: m) }

        switch kind {
        case .glitch:
            return CK.applyGeneral(CK.kGlitch, img, reach: 140 * m, [p(amount), CK.rect(e)])
        case .vhs:
            return CK.applyGeneral(CK.kVHS, img, reach: 50 * m, [p(amount), CK.rect(e)])
        case .lightLeak:
            let palettes: [(CIVector, CIVector)] = [
                (CIVector(x: 1.0, y: 0.45, z: 0.12), CIVector(x: 1.0, y: 0.78, z: 0.3)),
                (CIVector(x: 1.0, y: 0.3, z: 0.45), CIVector(x: 1.0, y: 0.62, z: 0.55)),
                (CIVector(x: 0.2, y: 0.75, z: 0.85), CIVector(x: 1.0, y: 0.55, z: 0.3)),
            ]
            let pal = palettes[min(fx.variant, palettes.count - 1)]
            return CK.kLightLeak.apply(extent: e, arguments: [img, p(amount), CK.rect(e), pal.0, pal.1]) ?? img
        case .prism:
            return CK.applyGeneral(CK.kPrism, img, reach: 18 * m, [p(amount), CK.rect(e)])
        case .sparkle:
            return sparkle(img, amount, variant: fx.variant, time: t, seed: seed, s)
        case .dreamy:
            let glow = img.gaussian(22 * m)
            return CK.kScreenLift.apply(extent: e, arguments: [img, glow, 0.75 * amount, 0.05 * amount]) ?? img
        case .holo:
            return CK.kHolo.apply(extent: e, arguments: [img, p(amount), CK.rect(e)]) ?? img
        case .oldFilm:
            return CK.kOldFilm.apply(extent: e, arguments: [img, p(amount), CK.rect(e)]) ?? img
        case .crt:
            return CK.applyGeneral(CK.kCRT, img, reach: 0.12 * max(e.width, e.height), [p(amount), CK.rect(e)])
        case .halftone:
            let cell = max(6 * m, 3)
            return CK.applyGeneral(CK.kHalftone, img, reach: cell * 1.5,
                                   [CIVector(x: amount, y: cell, z: Double(fx.variant), w: 0), CK.rect(e)])
        case .duotone:
            let palettes: [(CIVector, CIVector)] = [
                (CIVector(x: 0.22, y: 0.05, z: 0.35), CIVector(x: 1.0, y: 0.72, z: 0.35)),
                (CIVector(x: 0.02, y: 0.12, z: 0.3), CIVector(x: 0.55, y: 0.95, z: 0.95)),
                (CIVector(x: 0.08, y: 0.2, z: 0.18), CIVector(x: 0.78, y: 1.0, z: 0.82)),
                (CIVector(x: 0.05, y: 0.05, z: 0.07), CIVector(x: 0.95, y: 0.92, z: 0.85)),
            ]
            let pal = palettes[min(fx.variant, palettes.count - 1)]
            return CK.kDuotone.apply(extent: e, arguments: [img, pal.0, pal.1, amount]) ?? img
        case .thermal:
            return CK.kThermal.apply(extent: e, arguments: [img, amount]) ?? img
        case .neon:
            let edges = CK.applyGeneral(CK.kEdges, img, reach: 2 * m, [p(amount), CK.rect(e)])
            let glow = edges.gaussian(7 * m)
            return CK.kNeonCombine.apply(extent: e, arguments: [img, edges, glow, amount]) ?? img
        case .mirror:
            let input = img.edgePadded(2)
            let twist = fx.variant == 4 ? amount : 0
            return CK.kMirror.apply(extent: e, roiCallback: { _, _ in e }, image: input,
                                    arguments: [CK.rect(e), Double(fx.variant), twist]) ?? img
        case .snow:
            return CK.kSnow.apply(extent: e, arguments: [img, p(amount), CK.rect(e)]) ?? img
        }
    }

    /// Star glints on sparse highlight points: seed dots → four motion-blurred streaks + glow.
    private static func sparkle(_ img: CIImage, _ amount: Double, variant: Int, time: Double, seed: Double,
                                _ s: RenderScale) -> CIImage {
        let e = img.extent
        let m = s.m
        let tint: CIVector = switch variant {
        case 1: CIVector(x: 1, y: 0.8, z: 0.4, w: 0)
        case 2: CIVector(x: 1, y: 1, z: 1, w: 1)
        default: CIVector(x: 1, y: 1, z: 1, w: 0)
        }
        let cell = 22 * m
        let local = img.gaussian(6 * m)
        let seeds = CK.kSparkleSeeds.apply(extent: e, arguments: [
            img, local, CIVector(x: 0.62, y: 0.05 + 0.12 * amount, z: time + seed, w: cell), tint, m]) ?? img
        let len = (18 + 26 * amount) * m
        func streak(_ angle: CGFloat, _ r: CGFloat) -> CIImage {
            seeds.f("CIMotionBlur", [kCIInputRadiusKey: r, kCIInputAngleKey: angle]).cropped(to: e)
        }
        let cross = streak(0, len).f("CIAdditionCompositing", [kCIInputBackgroundImageKey: streak(.pi / 2, len)])
        let diag = streak(.pi / 4, len * 0.5).f("CIAdditionCompositing", [kCIInputBackgroundImageKey: streak(3 * .pi / 4, len * 0.5)])
        let gain = len / (1.2 * m)
        let stars = cross.f("CIAdditionCompositing", [kCIInputBackgroundImageKey: diag.f("CIColorMatrix", [
            "inputRVector": CIVector(x: 0.6, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.6, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0.6, w: 0)])])
        let halo = seeds.gaussian(3 * m)
        let withStars = CK.kAddGlow.apply(extent: e, arguments: [img, stars, gain * 0.9 * amount]) ?? img
        return CK.kAddGlow.apply(extent: e, arguments: [withStars, halo, 18 * amount]) ?? withStars
    }
}
