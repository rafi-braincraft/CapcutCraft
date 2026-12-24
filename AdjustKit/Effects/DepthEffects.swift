//
//  DepthEffects.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//
//  Depth sheet (Pop & Fade, Cinematic split, Studio focus, Subject glow, Flash glow) and
//  Refocus, all REBUILT from Prequel's exports (its depth tools aren't in the analysed build;
//  they arrive from its server with an AI depth model).
//
//  `depth` runs 0 (near) … 1 (far) and is already in the image's geometry.
//

import CoreImage

enum DepthEffects {
    /// The five Depth looks, in `adjDepthLook` order.
    enum Look: Int {
        case popAndFade, cinematicSplit, studioFocus, subjectGlow, flashGlow
    }

    /// A Depth look, MEASURED from Prequel's exports of three photos at 100. Each look is two
    /// colour grades, one for near (depth 0) and one for far (depth 1), mixed by the depth map
    /// and then over the photo by `x`, on sRGB-encoded values. No blur, glow or relighting:
    /// - Pop & Fade washes the far background out (brighter, paler) and leaves the near alone.
    /// - Cinematic split turns far teal-blue and darker, near warmer and a little brighter.
    /// - Studio focus darkens far and pulls it blue, and brightens near.
    /// - Subject glow darkens far (neutral) and brightens near.
    /// - Flash glow tints far blue and darker, near slightly lifted.
    /// Recovered by fitting all five looks at once: they share one mask, which is Prequel's AI
    /// depth (a chair sits halfway between the person and the wall).
    static func look(_ img: CIImage, _ x: CGFloat, _ look: Look, depth: CIImage) -> CIImage {
        guard x > 0.0001 else { return img }
        return Kernels.depthLook(img, depth: depth, x: x, look: look.rawValue).cropped(to: img.extent)
    }

    /// A photo's depth as Refocus reads it.
    struct RefocusDepth {
        /// 0 = nearest … 1 = farthest, fitted to the image being rendered.
        var map: CIImage
        /// The map's 0th, 99th and 100th percentiles, and the subject's average depth.
        var nearest: CGFloat, far: CGFloat, farthest: CGFloat, subject: CGFloat
        /// The map is AdjustAnalyzer's stand-in (adjSyntheticDepth), not a measured depth.
        var synthetic: Bool

        init(map: CIImage, analysis: AdjustAnalysis) {
            self.map = map
            nearest = analysis.depth(atPercentile: 0)
            far = analysis.depth(atPercentile: 0.99)
            farthest = analysis.depth(atPercentile: 1)
            subject = CGFloat(analysis.subjectDepth)
            synthetic = analysis.depthSource == .estimated
        }
    }

    /// Refocus's depth curve ρ, px of radius per unit of depth (at m = 1, amount 1, range 0), the
    /// band of radii each pyramid level blurs (lo…2·lo of its texels), how much more highlights
    /// weigh in the blur (adjBokehExpand) and how far the stand-in subject leans back.
    private static let refocusCurve: CGFloat = 2.5
    private static let refocusPxPerDepth: CGFloat = 100
    private static let refocusBand: CGFloat = 2
    private static let refocusHighlights: CGFloat = 0.8
    // CapcutCraft: the subject lies in one plane, so all of it stays sharp. (LumiCraft's leans back by 0.18.)
    private static let refocusSubjectRise: CGFloat = 0

    /// Refocus, MEASURED from Prequel's exports (the selfie at five focus points and at five other
    /// slider combinations, the colour chart at seven) and a screen recording of its sliders.
    /// Prequel estimates a depth map with AI, then gives every pixel a lens blur whose radius grows
    /// in a straight line with its depth distance from the focus:
    ///   r = 100 · m · amount^1.32 · |d − focus| / (1 + 3.5 · range^0.9)
    /// - d is the photo's depth stretched to 0…1 (nearest…farthest), then curved by
    ///   2.5d / (1 + 1.5d): near depths get more room, as in Prequel's AI depth.
    /// - The focus point slider is a depth on the same scale (see `refocusFocus`); 50 is the subject.
    /// - The range doesn't carve out a sharp slab: it divides every radius (by 1.8 at 20, by 4.5
    ///   at 100).
    /// - The blur is a disc on linear light that weighs highlights up to 5× (a bright logo spreads
    ///   into a bright disc, as through a real lens), so bright areas spread over dark ones.
    ///   What's in front of the focus spreads over what's behind it, with soft see-through edges,
    ///   as through a real lens; what's behind stays behind, so the sharp subject doesn't smear a
    ///   halo into it. With the stand-in depth the subject's edge is feathered more for Refocus
    ///   (AdjustAnalysis.refocusDepth), so a big blur shows no cut-out outline.
    /// Rendered on a pyramid (see the Refocus section of AdjustKernels.metal): every level blurs
    /// only the radii it suits, 2–4 of its own texels, so the cost hardly grows with the blur.
    static func refocus(_ img: CIImage, blurAmount: CGFloat, focusPoint: CGFloat, range: CGFloat,
                        _ s: RenderScale, depth: RefocusDepth, shape: Int = 0) -> CIImage {
        guard blurAmount > 0.0001 else { return img }
        let e = img.extent
        let rho = refocusCurve
        let invRange = 1 / max(depth.farthest - depth.nearest, 1e-4)
        func curved(_ raw: CGFloat) -> CGFloat {
            let d = min(max((raw - depth.nearest) * invRange, 0), 1)
            return rho * d / (1 + (rho - 1) * d)
        }
        let farEnd = curved(depth.far)
        let focusDepth = refocusFocus(focusPoint, subject: min(curved(depth.subject), farEnd), far: farEnd)
        let pxPerDepth = refocusPxPerDepth * s.m * pow(blurAmount, 1.32) / (1 + 3.5 * pow(max(range, 0), 0.9))
        let maxRadius = pxPerDepth * max(focusDepth, 1 - focusDepth)
        guard maxRadius > 0.5 else { return img }

        let toOrigin = CGAffineTransform(translationX: -e.minX, y: -e.minY)
        let prep = Kernels.refocusPrep(img.transformed(by: toOrigin), depth: depth.map.transformed(by: toOrigin),
                                       nearest: depth.nearest, invRange: invRange, rho: rho, focus: focusDepth,
                                       pxPerDepth: pxPerDepth, synthetic: depth.synthetic, bokeh: refocusHighlights,
                                       subjectRise: refocusSubjectRise)
            .cropped(to: CGRect(origin: .zero, size: e.size))
        // Pyramid level L (2^L× smaller) handles radii of lo…hi of its own texels; full resolution
        // handles radii under lo0 px. Pixels at least lo0 px in front of the focus are near field.
        // Shapes other than a circle get more texels, so their corners show.
        let lo = shape == 0 ? refocusBand : refocusBand * 1.6, hi = 2 * lo, lo0 = 2 * lo
        let levels = maxRadius < lo0 ? 0 : Int(floor(log2(maxRadius / hi))) + 1
        let maxNear = pxPerDepth * focusDepth
        let nearLevels = levels == 0 || maxNear < 0.75 * lo0 ? 0 : Int(floor(log2(maxNear / hi))) + 1
        let nearRamp = nearLevels > 0 ? CGPoint(x: 0.75 * lo0, y: lo0) : CGPoint(x: 1e5, y: 2e5)

        var farField: CIImage?, nearField: CIImage?
        if levels > 0 {
            var far: [CIImage] = [], nearc: [CIImage] = [], radii: [CIImage] = []
            var size = e.size
            for level in 1...levels {
                size = CGSize(width: ceil(size.width / 2), height: ceil(size.height / 2))
                let rect = CGRect(origin: .zero, size: size)
                let ramp: CGPoint? = level == 1 ? nearRamp : nil
                far.append(Kernels.refocusDown(level == 1 ? prep : far[level - 2], which: 0, nearRamp: ramp, extent: rect))
                radii.append(Kernels.refocusDown(level == 1 ? prep : radii[level - 2], which: 2, nearRamp: ramp, extent: rect))
                nearc.append(nearLevels > 0
                    ? Kernels.refocusDown(level == 1 ? prep : nearc[level - 2], which: 1, nearRamp: ramp, extent: rect)
                    : CIImage(color: .clear).cropped(to: rect))
            }
            for level in stride(from: levels, through: 1, by: -1) {
                let scale = pow(2, -CGFloat(level)), i = level - 1
                farField = Kernels.refocusGather(far: far[i], near: nearc[i], radii: radii[i], coarse: farField,
                                                 scale: scale, lo: lo, hi: hi, blend: 0.5, shape: shape)
                if level <= nearLevels {
                    nearField = Kernels.refocusNear(near: nearc[i], radii: radii[i], coarse: nearField, scale: scale,
                                                    lo: lo, first: level == 1, top: level == nearLevels)
                }
            }
        }
        return Kernels.refocusFinal(prep: prep, far: farField, near: nearField, lo0: lo0, blend: 1, nearRamp: nearRamp,
                                    bokeh: refocusHighlights)
            .transformed(by: toOrigin.inverted()).cropped(to: e)
    }

    /// Refocus's focus point slider (0…1) as a curved depth (see `refocus`), MEASURED on the
    /// selfie's five focus-point exports: 0 is a little in front of the nearest part of the photo,
    /// so nothing is quite sharp; 50 is the subject; 100 the far end (the 99th percentile, so a
    /// few stray depth pixels can't move it). 25 is 60 % of the way from 0 to the subject and 75
    /// is 65 % of the way from the subject to the far end, straight lines in between.
    static func refocusFocus(_ point: CGFloat, subject: CGFloat, far: CGFloat) -> CGFloat {
        let stops = refocusStops(subject: subject, far: far)
        let t = min(max(point, 0), 1) * 4, i = min(Int(t), 3)
        return stops[i] + (stops[i + 1] - stops[i]) * (t - CGFloat(i))
    }
    private static func refocusStops(subject: CGFloat, far: CGFloat) -> [CGFloat] {
        let near: CGFloat = -0.1
        return [near, near + 0.6 * (subject - near), subject, subject + 0.65 * (far - subject), far]
    }

    /// CapcutCraft: where the focus point slider has to stand for `raw`, a depth read from the map, to be sharp.
    static func focusPoint(for raw: CGFloat, in a: AdjustAnalysis) -> CGFloat {
        let depth = RefocusDepth(map: a.depth, analysis: a), inv = 1 / max(depth.farthest - depth.nearest, 1e-4)
        func curved(_ v: CGFloat) -> CGFloat { let d = min(max((v - depth.nearest) * inv, 0), 1); return refocusCurve * d / (1 + (refocusCurve - 1) * d) }
        let far = curved(depth.far), stops = refocusStops(subject: min(curved(depth.subject), far), far: far), goal = min(max(curved(raw), stops[0]), stops[4])
        for i in 0..<4 where goal <= stops[i + 1] { return (CGFloat(i) + (goal - stops[i]) / max(stops[i + 1] - stops[i], 1e-5)) / 4 }
        return 1
    }
}
