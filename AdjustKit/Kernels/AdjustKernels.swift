//
//  AdjustKernels.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//
//  Loads the Metal kernels in AdjustKernels.metal (compiled into the framework's
//  default.metallib) and wraps each one in a typed Swift call.
//

import CoreImage
import Foundation

private final class AdjustKitBundleToken {}

enum Kernels {
    /// default.metallib from the AdjustKit bundle. Loaded once, on first use.
    static let library: Data = {
        let bundle = Bundle(for: AdjustKitBundleToken.self)
        guard let url = bundle.url(forResource: "default", withExtension: "metallib"),
              let data = try? Data(contentsOf: url) else {
            fatalError("AdjustKit: default.metallib is missing from \(bundle.bundlePath). "
                       + "Check that AdjustKernels.metal is in the AdjustKit target and "
                       + "MTLLINKER_FLAGS contains -framework CoreImage.")
        }
        return data
    }()

    private static func color(_ name: String) -> CIColorKernel {
        do { return try CIColorKernel(functionName: name, fromMetalLibraryData: library) }
        catch { fatalError("AdjustKit: cannot load colour kernel \(name): \(error)") }
    }

    private static func general(_ name: String) -> CIKernel {
        do { return try CIKernel(functionName: name, fromMetalLibraryData: library) }
        catch { fatalError("AdjustKit: cannot load kernel \(name): \(error)") }
    }

    private static func warp(_ name: String) -> CIWarpKernel {
        do { return try CIWarpKernel(functionName: name, fromMetalLibraryData: library) }
        catch { fatalError("AdjustKit: cannot load warp kernel \(name): \(error)") }
    }

    private static let kPushPull = color("adjPushPull")
    private static let kBrilliance = color("adjBrilliance")
    private static let kCleanup = color("adjCleanup")
    private static let kSkinTone = color("adjSkinTone")
    private static let kTint = color("adjTint")
    private static let kMidtoneMask = color("adjMidtoneMask")
    private static let kHDR = color("adjHDR")
    private static let kToneWindow = color("adjToneWindow")
    private static let kLumaThreshold = color("adjLumaThreshold")
    private static let kEncodeSRGB = color("adjEncodeSRGB")
    private static let kDecodeSRGB = color("adjDecodeSRGB")
    private static let kHazeMask = color("adjHazeMask")
    private static let kMistBlend = color("adjMistBlend")
    private static let kVignetteMask = color("adjVignetteMask")
    private static let kEllipseMask = color("adjEllipseMask")
    private static let kSyntheticDepth = color("adjSyntheticDepth")
    private static let kBloomPrefilter = color("adjBloomPrefilter")
    private static let kDustNoise = color("adjDustNoise")
    private static let kRefocusPrep = color("adjRefocusPrep")
    private static let kRefocusNearBand = color("adjRefocusNearBand")
    private static let kAddHalo = color("adjAddHalo")
    private static let kRGBMerge = color("adjRGBMerge")
    private static let kDepthLook = color("adjDepthLook")
    private static let kSpinBlur = general("adjSpinBlur")
    private static let kTransverseCA = general("adjTransverseCA")
    private static let kBlockPixellate = general("adjBlockPixellate")
    private static let kRefocusDown0 = general("adjRefocusDown0")
    private static let kRefocusDown = general("adjRefocusDown")
    private static let kRefocusGather = general("adjRefocusGather")
    private static let kRefocusNearAdd = general("adjRefocusNearAdd")
    private static let kRefocusFinal = general("adjRefocusFinal")
    private static let kLensWarp = warp("adjLensWarp")

    /// Compile every kernel now (call off the main thread at launch) so the first edit
    /// doesn't pay for it.
    static func warmUp() {
        _ = [kPushPull, kBrilliance, kCleanup, kSkinTone, kTint, kHDR, kToneWindow, kMidtoneMask, kLumaThreshold,
             kVignetteMask, kEllipseMask, kSyntheticDepth, kBloomPrefilter, kDustNoise, kRefocusPrep, kRefocusNearBand, kDepthLook, kAddHalo, kRGBMerge,
             kEncodeSRGB, kDecodeSRGB, kHazeMask, kMistBlend]
        _ = [kSpinBlur, kTransverseCA, kBlockPixellate, kRefocusDown0, kRefocusDown, kRefocusGather, kRefocusNearAdd,
             kRefocusFinal]
        _ = kLensWarp
    }

    // MARK: Grades

    static func pushPull(_ img: CIImage, _ x: CGFloat) -> CIImage {
        kPushPull.apply(extent: img.extent, arguments: [img, x]) ?? img
    }

    static func brilliance(detail: CIImage, original: CIImage, mask: CIImage, _ x: CGFloat) -> CIImage {
        kBrilliance.apply(extent: original.extent, arguments: [detail, original, mask, x]) ?? original
    }

    static func cleanup(_ img: CIImage, _ x: CGFloat) -> CIImage {
        kCleanup.apply(extent: img.extent, arguments: [img, x]) ?? img
    }

    static func skinTone(_ img: CIImage, _ x: CGFloat) -> CIImage {
        kSkinTone.apply(extent: img.extent, arguments: [img, x]) ?? img
    }

    static func tint(_ img: CIImage, _ x: CGFloat) -> CIImage {
        kTint.apply(extent: img.extent, arguments: [img, x]) ?? img
    }

    static func hdr(_ img: CIImage, _ x: CGFloat) -> CIImage {
        kHDR.apply(extent: img.extent, arguments: [img, x]) ?? img
    }

    // MARK: Masks

    /// Luma window on sRGB-encoded values: rises lo0→lo1, falls hi0→hi1.
    static func toneWindow(_ img: CIImage, lo0: CGFloat, lo1: CGFloat, hi0: CGFloat = 2, hi1: CGFloat = 3) -> CIImage {
        kToneWindow.apply(extent: img.extent, arguments: [img, CIVector(x: lo0, y: lo1, z: hi0, w: hi1)]) ?? img
    }

    /// Midtone details' mask on sRGB-encoded values (see adjMidtoneMask).
    static func midtoneMask(_ encoded: CIImage) -> CIImage {
        kMidtoneMask.apply(extent: encoded.extent,
                           arguments: [encoded, CIVector(x: 0.2162, y: 0.7184, z: 0.0495),
                                       CIVector(x: 0.2591, y: 0.4109, z: 0.7050, w: 0.8366)]) ?? encoded
    }

    /// Linear → sRGB-encoded values (for recipes Prequel runs in that encoding).
    static func encodeSRGB(_ img: CIImage) -> CIImage {
        kEncodeSRGB.apply(extent: img.extent, arguments: [img]) ?? img
    }

    /// sRGB-encoded → linear values: the inverse of `encodeSRGB`.
    static func decodeSRGB(_ img: CIImage) -> CIImage {
        kDecodeSRGB.apply(extent: img.extent, arguments: [img]) ?? img
    }

    /// `haze` where the encoded luma of `img` is above `threshold`, black elsewhere.
    static func hazeMask(_ img: CIImage, haze: CIVector, threshold: CGFloat) -> CIImage {
        kHazeMask.apply(extent: img.extent, arguments: [img, haze, threshold]) ?? img
    }

    /// Encoded `soft` over the linear `photo` at opacity `amount`; returns linear.
    static func mistBlend(_ photo: CIImage, soft: CIImage, amount: CGFloat) -> CIImage {
        kMistBlend.apply(extent: photo.extent, arguments: [photo, soft, amount]) ?? photo
    }

    /// White where the luma of `encoded` (sRGB-encoded values) is at least `t`.
    static func lumaThreshold(_ encoded: CIImage, _ t: CGFloat) -> CIImage {
        kLumaThreshold.apply(extent: encoded.extent, arguments: [encoded, t]) ?? encoded
    }

    /// Vignette blur's radius mask over `extent` (see adjVignetteMask): 0 in the middle,
    /// 0.36 at the edge midpoints, 0.73 in the corners.
    static func vignetteMask(_ extent: CGRect) -> CIImage {
        kVignetteMask.apply(extent: extent, arguments: [CIVector(cgRect: extent)]) ?? CIImage.empty()
    }

    static func ellipseMask(_ extent: CGRect) -> CIImage {
        kEllipseMask.apply(extent: extent, arguments: [CIVector(cgRect: extent)]) ?? CIImage.empty()
    }

    /// Stand-in depth: the subject runs from 0.05 at the bottom of the frame to 0.30 at the top,
    /// the scene from 0.55 to 0.95. Fitted to the depth Prequel's Depth looks were mixed by (its
    /// AI depth: a wall behind a person is evenly far) while keeping Refocus's scores.
    /// adjSyntheticDepth's p: scene 0.55 (bottom) → 0.95 (top), subject 0.05 + 0.25 · height.
    // CapcutCraft: the subject lies in one plane, so all of it stays sharp. (LumiCraft's leans back by 0.25.)
    static let syntheticDepthParameters = CIVector(x: 0.55, y: 0.95, z: 0.05, w: 0)

    static func syntheticDepth(subject: CIImage, extent: CGRect) -> CIImage {
        kSyntheticDepth.apply(extent: extent, arguments: [subject, CIVector(cgRect: extent),
                                                          syntheticDepthParameters]) ?? CIImage.empty()
    }

    static func bloomPrefilter(_ img: CIImage, threshold: CGFloat, knee: CGFloat) -> CIImage {
        kBloomPrefilter.apply(extent: img.extent, arguments: [img, threshold, knee]) ?? img
    }

    /// Dust's speck mask (see adjDustNoise), anchored to `photo`'s top-left corner and
    /// generated over `extent`.
    static func dustNoise(photo: CGRect, extent: CGRect, cell: CGFloat, contrast: CGFloat,
                          brightness: CGFloat, seed: Int) -> CIImage {
        kDustNoise.apply(extent: extent, arguments: [CIVector(cgRect: photo), cell, contrast, brightness,
                                                     CGFloat(seed)]) ?? CIImage.empty()
    }

    static func addHalo(_ img: CIImage, halo: CIImage, amount: CGFloat) -> CIImage {
        kAddHalo.apply(extent: img.extent, arguments: [img, halo, amount]) ?? img
    }

    /// Red from `red`, green from `green`, blue from `blue`, over `extent`.
    static func rgbMerge(red: CIImage, green: CIImage, blue: CIImage, extent: CGRect) -> CIImage {
        kRGBMerge.apply(extent: extent, arguments: [red, green, blue, CIVector(cgRect: extent)]) ?? green
    }

    /// A Depth look's near and far grades mixed by `depth`, then over `img` by `x` (see adjDepthLook).
    static func depthLook(_ img: CIImage, depth: CIImage, x: CGFloat, look: Int) -> CIImage {
        kDepthLook.apply(extent: img.extent, arguments: [img, depth, x, CGFloat(look)]) ?? img
    }

    /// Refocus prep: colour, plus each pixel's signed blur radius in px in alpha (see adjRefocusPrep).
    static func refocusPrep(_ img: CIImage, depth: CIImage, nearest: CGFloat, invRange: CGFloat, rho: CGFloat,
                            focus: CGFloat, pxPerDepth: CGFloat, synthetic: Bool, bokeh: CGFloat,
                            subjectRise: CGFloat) -> CIImage {
        kRefocusPrep.apply(extent: img.extent, arguments: [
            img, depth, CIVector(x: nearest, y: invRange, z: rho, w: focus), pxPerDepth,
            synthetic ? syntheticDepthParameters : CIVector(x: -1, y: 0, z: 0, w: 0), img.extent.height, bokeh, subjectRise,
        ]) ?? img
    }

    // MARK: Sampling
    //
    // Kernels that read neighbouring pixels get an edge-padded input that is *finite*
    // (Prequel's ACIFilterInset). Feeding a custom kernel an infinite clampedToExtent()
    // image makes Core Image ignore later crops when a whole frame is rendered, and the
    // smeared edge pixels leak outside the photo.

    /// Spin blur over ±maxAngle radians around `center`.
    static func spinBlur(_ img: CIImage, center: CGPoint, maxAngle: CGFloat, samples: Int) -> CIImage {
        let extent = img.extent
        // A point at distance r moves at most 2·r·sin(angle/2) when rotated by ≤ angle.
        let roi: CIKernelROICallback = { _, rect in
            let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                           CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)]
            let r = corners.map { hypot($0.x - center.x, $0.y - center.y) }.max() ?? 0
            let d = 2 * r * sin(min(abs(maxAngle), .pi) / 2) + 2
            return rect.insetBy(dx: -d, dy: -d)
        }
        let farthest = [CGPoint(x: extent.minX, y: extent.minY), CGPoint(x: extent.maxX, y: extent.minY),
                        CGPoint(x: extent.minX, y: extent.maxY), CGPoint(x: extent.maxX, y: extent.maxY)]
            .map { hypot($0.x - center.x, $0.y - center.y) }.max() ?? 0
        let pad = 2 * farthest * sin(min(abs(maxAngle), .pi) / 2) + 2
        return kSpinBlur.apply(extent: extent, roiCallback: roi,
                               arguments: [img.edgePadded(pad), CIVector(cgPoint: center), maxAngle, samples,
                                           CIVector(cgRect: extent)])
            ?? img
    }

    // MARK: Refocus pyramid (see the Refocus section of AdjustKernels.metal)

    /// One level down Refocus's pyramid (2×2 texels → 1) into `extent`. `which`: 0 far colour,
    /// 1 near colour, 2 radii. Level 1 reads the prep and needs `nearRamp`; deeper levels read
    /// the level above.
    static func refocusDown(_ img: CIImage, which: Int, nearRamp: CGPoint?, extent: CGRect) -> CIImage {
        let roi: CIKernelROICallback = { _, r in
            CGRect(x: 2 * r.minX - 1, y: 2 * r.minY - 1, width: 2 * r.width + 2, height: 2 * r.height + 2)
        }
        let source = img.clampedToExtent()
        if let nearRamp {
            return kRefocusDown0.apply(extent: extent, roiCallback: roi,
                                       arguments: [source, CGFloat(which), CIVector(x: nearRamp.x, y: nearRamp.y)]) ?? img
        }
        return kRefocusDown.apply(extent: extent, roiCallback: roi, arguments: [source, CGFloat(which)]) ?? img
    }

    /// Region of a half-size input needed for `rect`.
    private static func refocusHalf(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX / 2 - 2, y: r.minY / 2 - 2, width: r.width / 2 + 4, height: r.height / 2 + 4)
    }

    private static func refocusOptional(_ img: CIImage?) -> CIImage {
        img?.clampedToExtent() ?? CIImage(color: .clear)
    }

    /// Refocus's far field at one level (see adjRefocusGather). `coarse` is the next level's.
    static func refocusGather(far: CIImage, near: CIImage, radii: CIImage, coarse: CIImage?, scale: CGFloat,
                              lo: CGFloat, hi: CGFloat, blend: CGFloat, shape: Int = 0) -> CIImage {
        let extent = far.extent, pad = ceil(hi + 0.5) + 2
        let roi: CIKernelROICallback = { i, r in i == 3 ? refocusHalf(r) : r.insetBy(dx: -pad, dy: -pad) }
        return kRefocusGather.apply(extent: extent, roiCallback: roi, arguments: [
            far.clampedToExtent(), near.clampedToExtent(), radii.clampedToExtent(), refocusOptional(coarse), scale,
            CIVector(x: lo, y: hi, z: coarse == nil ? 0 : 1, w: blend), CGFloat(shape),
        ]) ?? far
    }

    /// Refocus's near field at one level, added to the coarser levels' (`coarse`): two bands of
    /// radii (lo and √2·lo texels), each a disc blur (see adjRefocusNearBand).
    static func refocusNear(near: CIImage, radii: CIImage, coarse: CIImage?, scale: CGFloat, lo: CGFloat,
                            first: Bool, top: Bool) -> CIImage {
        let extent = near.extent
        let bands = (0..<2).map { k -> CIImage in
            let radius = lo * pow(2, CGFloat(k) / 2)
            let banded = kRefocusNearBand.apply(extent: extent, arguments: [
                near, radii, scale, CIVector(x: lo, y: CGFloat(k), z: first ? 1 : 0, w: top ? 1 : 0),
            ]) ?? near
            return banded.clampedToExtent().f("CIDiscBlur", [kCIInputRadiusKey: radius]).cropped(to: extent)
        }
        let roi: CIKernelROICallback = { i, r in i == 2 ? refocusHalf(r) : r }
        return kRefocusNearAdd.apply(extent: extent, roiCallback: roi, arguments: [
            bands[0], bands[1], refocusOptional(coarse), coarse == nil ? 0 : 1,
        ]) ?? near
    }

    /// Refocus at full resolution from the prep and pyramid level 1's far and near fields
    /// (see adjRefocusFinal). `lo0`: radii under this many px are gathered here.
    static func refocusFinal(prep: CIImage, far: CIImage?, near: CIImage?, lo0: CGFloat, blend: CGFloat,
                             nearRamp: CGPoint, bokeh: CGFloat) -> CIImage {
        let extent = prep.extent, pad = ceil(lo0 + 0.5) + 2
        let roi: CIKernelROICallback = { i, r in i == 0 ? r.insetBy(dx: -pad, dy: -pad) : refocusHalf(r) }
        return kRefocusFinal.apply(extent: extent, roiCallback: roi, arguments: [
            prep.clampedToExtent(), refocusOptional(far), refocusOptional(near),
            CIVector(x: lo0, y: far == nil ? 0 : 1, z: blend, w: near == nil ? 0 : 1), CIVector(x: nearRamp.x, y: nearRamp.y),
            bokeh,
        ]) ?? prep
    }

    static func transverseCA(_ img: CIImage, center: CGPoint, size: CGSize, blur: CGFloat, samples: Int) -> CIImage {
        let reach = 3 * blur + 2
        return kTransverseCA.apply(extent: img.extent, roiCallback: { _, rect in rect.insetBy(dx: -reach, dy: -reach) },
                                   arguments: [img.edgePadded(reach), CIVector(cgPoint: center),
                                               CIVector(x: size.width, y: size.height), blur, samples,
                                               CIVector(cgRect: img.extent)]) ?? img
    }

    /// Blocks of `size` px on a grid with a block corner at the centre of the image.
    static func blockPixellate(_ img: CIImage, size: CGFloat) -> CIImage {
        let origin = CGPoint(x: img.extent.midX, y: img.extent.midY)
        return kBlockPixellate.apply(extent: img.extent, roiCallback: { _, rect in rect.insetBy(dx: -size, dy: -size) },
                                     arguments: [img.edgePadded(size), CIVector(cgPoint: origin), size,
                                                 CIVector(cgRect: img.extent)]) ?? img
    }

    // MARK: Warps

    static func lensWarp(_ img: CIImage, k: CGFloat, frame e: CGRect) -> CIImage {
        let center = CGPoint(x: e.midX, y: e.midY)
        // Each pixel samples center + offset·s with s between these bounds (see adjLensWarp).
        let (sMin, sMax) = k >= 0 ? (1 - k / 2, CGFloat(1)) : (1 / (1 - k / 4), 1 / (1 + k / 4))
        func scaled(_ r: CGRect, _ f: CGFloat) -> CGRect {
            CGRect(x: center.x + (r.minX - center.x) * f, y: center.y + (r.minY - center.y) * f,
                   width: r.width * f, height: r.height * f)
        }
        return kLensWarp.apply(extent: e, roiCallback: { _, rect in
                                   scaled(rect, sMin).union(scaled(rect, sMax)).insetBy(dx: -2, dy: -2)
                               },
                               image: img.edgePadded(2),
                               arguments: [CIVector(cgPoint: center), CIVector(x: e.width / 2, y: e.height / 2), k,
                                           CIVector(cgRect: e)]) ?? img
    }
}
