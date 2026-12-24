//
//  AdjustTool.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//

import Foundation

/// Every adjustment the editor offers.
///
/// Slider values use Prequel's ranges: `0…1` for one-sided tools and `−1…1` for
/// two-sided ones (`isBipolar`). The UI shows them ×100.
public enum AdjustTool: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable, Identifiable {
    // Blur
    case mist, gaussianBlur, vignetteBlur, zoomBlur, radialBlur, directionalBlur
    // Light
    case pushPull, brilliance, cleanup
    // Color
    case skinTone, tint, hdr
    // Details
    case unsharp, clarity, midtoneDetails
    // Stylize
    case dust, vintage, pixelation
    // Depth
    case popAndFade, cinematicSplit, studioFocus, subjectGlow, flashGlow
    // Refocus
    case blurAmount, focusPoint, focusRange
    // Optical
    case rgb, aberration, fisheye

    /// Where the recipe comes from (see Adjustments-Research/README.md).
    public enum Provenance: String, Sendable {
        /// Filter chain, constants and slider maths copied from Prequel's shipped packages.
        case observed
        /// Prequel calls a private filter here; this is an equivalent built from its parameters.
        case rebuilt
        /// Not in the analysed app; an original design.
        case design
    }

    public var id: String { rawValue }

    public var group: AdjustGroup {
        switch self {
        case .mist, .gaussianBlur, .vignetteBlur, .zoomBlur, .radialBlur, .directionalBlur: .blur
        case .pushPull, .brilliance, .cleanup: .light
        case .skinTone, .tint, .hdr: .color
        case .unsharp, .clarity, .midtoneDetails: .details
        case .dust, .vintage, .pixelation: .stylize
        case .popAndFade, .cinematicSplit, .studioFocus, .subjectGlow, .flashGlow: .depth
        case .blurAmount, .focusPoint, .focusRange: .refocus
        case .rgb, .aberration, .fisheye: .optical
        }
    }

    public var title: String {
        switch self {
        case .mist: "Mist"
        case .gaussianBlur: "Gaussian"
        case .vignetteBlur: "Vignette"
        case .zoomBlur: "Zoom"
        case .radialBlur: "Radial"
        case .directionalBlur: "Directional"
        case .pushPull: "Push-pull"
        case .brilliance: "Brilliance"
        case .cleanup: "Clean up"
        case .skinTone: "Skin tone"
        case .tint: "Tint"
        case .hdr: "HDR"
        case .unsharp: "Unsharp"
        case .clarity: "Clarity"
        case .midtoneDetails: "Midtone details"
        case .dust: "Dust"
        case .vintage: "Vintage"
        case .pixelation: "Pixelation"
        case .popAndFade: "Pop & Fade"
        case .cinematicSplit: "Cinematic split"
        case .studioFocus: "Studio focus"
        case .subjectGlow: "Subject glow"
        case .flashGlow: "Flash glow"
        case .blurAmount: "Blur amount"
        case .focusPoint: "Focus point"
        case .focusRange: "Focus range"
        case .rgb: "RGB"
        case .aberration: "Aberration"
        case .fisheye: "Fisheye"
        }
    }

    /// SF Symbol shown on the tool button.
    public var symbol: String {
        switch self {
        case .mist: "cloud.fog"
        case .gaussianBlur: "drop.halffull"
        case .vignetteBlur: "circle.dashed"
        case .zoomBlur: "scope"
        case .radialBlur: "tornado"
        case .directionalBlur: "wind"
        case .pushPull: "arrow.left.arrow.right"
        case .brilliance: "sparkles"
        case .cleanup: "wand.and.stars"
        case .skinTone: "face.smiling"
        case .tint: "eyedropper.halffull"
        case .hdr: "sun.max"
        case .unsharp: "diamond"
        case .clarity: "circle.lefthalf.filled"
        case .midtoneDetails: "circle.grid.cross"
        case .dust: "aqi.low"
        case .vintage: "film"
        case .pixelation: "squareshape.split.3x3"
        case .popAndFade: "person.and.background.dotted"
        case .cinematicSplit: "theatermasks"
        case .studioFocus: "person.crop.rectangle"
        case .subjectGlow: "rays"
        case .flashGlow: "bolt"
        case .blurAmount: "camera.aperture"
        case .focusPoint: "viewfinder"
        case .focusRange: "square.stack.3d.down.right"
        case .rgb: "rectangle.split.3x1"
        case .aberration: "camera.metering.center.weighted"
        case .fisheye: "fish"
        }
    }

    /// Two-sided tools run −1…1 with zero in the middle.
    public var isBipolar: Bool {
        switch self {
        case .pushPull, .brilliance, .skinTone, .tint, .midtoneDetails, .dust, .fisheye: true
        default: false
        }
    }

    public var range: ClosedRange<Double> { isBipolar ? -1...1 : 0...1 }

    /// Refocus opens focused on the median depth with Prequel's range of 20.
    public var defaultValue: Double {
        switch self {
        case .focusPoint: 0.5
        case .focusRange: 0.2
        default: 0
        }
    }

    /// Needs the depth map from `AdjustAnalyzer`.
    public var needsDepth: Bool {
        switch self {
        case .popAndFade, .cinematicSplit, .studioFocus, .subjectGlow, .flashGlow,
             .blurAmount, .focusPoint, .focusRange: true
        default: false
        }
    }

    public var provenance: Provenance {
        switch self {
        case .mist, .gaussianBlur, .vignetteBlur, .zoomBlur, .directionalBlur,
             .pushPull, .brilliance, .cleanup, .skinTone, .tint, .hdr,
             .unsharp, .midtoneDetails, .vintage:
            .observed
        case .radialBlur, .clarity, .dust, .rgb, .aberration, .fisheye,
             .blurAmount, .focusPoint, .focusRange,
             .popAndFade, .cinematicSplit, .studioFocus, .subjectGlow, .flashGlow:
            .rebuilt
        case .pixelation:
            .design
        }
    }
}
