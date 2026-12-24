//
//  AdjustPipeline.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//
//  Turns a photo plus `AdjustSettings` into a lazy Core Image graph. Building the graph
//  costs well under a millisecond; the GPU does the work when the graph is rendered,
//  either into the Metal preview or by `AdjustExporter`.
//

import CoreImage

public enum AdjustPipeline {
    /// Render order. Prequel stacks its adj-* packages in preset.json order, then sorts by
    /// `componentOrder`: Fisheye 390 first, unlisted packages in the middle, Mist/Aberration/RGB
    /// at 750 and Dust at 755, so grain and dust are never blurred or warped. The Depth,
    /// Refocus and Pixelation tools (not in that preset) slot in where they make sense.
    public static let order: [AdjustTool] = [
        .fisheye,                                                   // 390: geometry first
        .skinTone, .tint,
        .unsharp, .clarity, .midtoneDetails,
        .vintage,
        .popAndFade, .cinematicSplit, .studioFocus, .subjectGlow, .flashGlow,
        .blurAmount,                                                // Refocus
        .vignetteBlur, .gaussianBlur, .radialBlur, .zoomBlur, .directionalBlur,
        .pushPull, .brilliance, .hdr, .cleanup,
        .pixelation,
        .mist, .aberration, .rgb,                                   // 750
        .dust,                                                      // 755
    ]

    /// Apply `settings` to `image`.
    /// - Parameters:
    ///   - image: the photo, already oriented. Its extent is moved to start at (0, 0).
    ///   - analysis: depth map and subject depth. Depth and Refocus tools are skipped without it.
    ///   - luts: optional custom grades for the LUT-driven tools.
    public static func apply(_ settings: AdjustSettings, to image: CIImage,
                             analysis: AdjustAnalysis? = nil, luts: AdjustLUTSet = .builtIn) -> CIImage {
        let input = image.normalizedToOrigin
        guard !settings.isNeutral else { return input }

        let extent = input.extent
        let s = RenderScale(extent)
        var depth = analysis?.depthMap(fitting: extent)
        var refocusDepth = settings.isActive(.blurAmount) ? analysis?.refocusDepthMap(fitting: extent) : nil
        var img = input

        for tool in order where settings.isActive(tool) {
            let x = CGFloat(settings[tool])
            switch tool {
            case .fisheye:
                img = OpticalEffects.fisheye(img, x, s)
                // Keep the depth map registered with the warped photo.
                depth = depth.map { OpticalEffects.fisheye($0, x, s) }
                refocusDepth = refocusDepth.map { OpticalEffects.fisheye($0, x, s) }

            case .skinTone: img = ToneEffects.skinTone(img, x, luts: luts)
            case .tint: img = ToneEffects.tint(img, x, luts: luts)
            case .unsharp: img = DetailEffects.unsharp(img, x, s)
            case .clarity: img = DetailEffects.clarity(img, x, s)
            case .midtoneDetails: img = DetailEffects.midtoneDetails(img, x, s)
            case .vintage: img = StylizeEffects.vintage(img, x, s)

            case .popAndFade:
                if let depth { img = DepthEffects.look(img, x, .popAndFade, depth: depth) }
            case .cinematicSplit:
                if let depth { img = DepthEffects.look(img, x, .cinematicSplit, depth: depth) }
            case .studioFocus:
                if let depth { img = DepthEffects.look(img, x, .studioFocus, depth: depth) }
            case .subjectGlow:
                if let depth { img = DepthEffects.look(img, x, .subjectGlow, depth: depth) }
            case .flashGlow:
                if let depth { img = DepthEffects.look(img, x, .flashGlow, depth: depth) }

            case .blurAmount:
                if let refocusDepth, let analysis {
                    img = DepthEffects.refocus(img, blurAmount: x, focusPoint: CGFloat(settings[.focusPoint]),
                                               range: CGFloat(settings[.focusRange]), s,
                                               depth: .init(map: refocusDepth, analysis: analysis), shape: settings.lensShape)
                }

            case .vignetteBlur: img = BlurEffects.vignette(img, x, s)
            case .gaussianBlur: img = BlurEffects.gaussian(img, x, s)
            case .radialBlur: img = BlurEffects.radial(img, x, s)
            case .zoomBlur: img = BlurEffects.zoom(img, x, s)
            case .directionalBlur: img = BlurEffects.directional(img, x, s)
            case .pushPull: img = ToneEffects.pushPull(img, x, luts: luts)
            case .brilliance: img = ToneEffects.brilliance(img, x, s, luts: luts)
            case .hdr: img = ToneEffects.hdr(img, x, luts: luts)
            case .cleanup: img = ToneEffects.cleanup(img, x, luts: luts)
            case .pixelation: img = StylizeEffects.pixelation(img, x, s)
            case .mist: img = BlurEffects.mist(img, x, s)
            case .aberration: img = OpticalEffects.aberration(img, x, s)
            case .rgb: img = OpticalEffects.rgbSplit(img, x, s)
            case .dust: img = StylizeEffects.dust(img, x, s, seed: settings.seed)

            case .focusPoint, .focusRange:
                break                                               // inputs to Refocus
            }
            img = img.cropped(to: extent)
        }
        return img
    }

    /// Compile every Metal kernel ahead of time. Call once, off the main thread.
    public static func warmUp() { Kernels.warmUp() }
}
