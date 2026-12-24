//
//  CraftKernels.swift
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  Loads CraftKit's Metal kernels and wraps each one with typed arguments and ROI.
//

import CoreImage
import Foundation

final class CraftKitBundleToken {}

enum CK {
    private static let library: Data = {
        guard let url = Bundle(for: CraftKitBundleToken.self).url(forResource: "default", withExtension: "metallib"),
              let data = try? Data(contentsOf: url)
        else { fatalError("CraftKit: default.metallib is missing from the framework bundle") }
        return data
    }()

    private static func color(_ name: String) -> CIColorKernel {
        do { return try CIColorKernel(functionName: name, fromMetalLibraryData: library) }
        catch { fatalError("CraftKit: kernel \(name) failed to load: \(error)") }
    }
    private static func general(_ name: String) -> CIKernel {
        do { return try CIKernel(functionName: name, fromMetalLibraryData: library) }
        catch { fatalError("CraftKit: kernel \(name) failed to load: \(error)") }
    }
    private static func warp(_ name: String) -> CIWarpKernel {
        do { return try CIWarpKernel(functionName: name, fromMetalLibraryData: library) }
        catch { fatalError("CraftKit: kernel \(name) failed to load: \(error)") }
    }

    static let kTune = color("craftTune")
    static let kGrain = color("craftGrain")
    static let kLook = color("craftLook")
    static let kHighlights = color("craftHighlights")
    static let kAddGlow = color("craftAddGlow")
    static let kScreenLift = color("craftScreenLift")
    static let kMix = color("craftMix")
    static let kMaskMix = color("craftMaskMix")
    static let kGlitch = general("craftGlitch")
    static let kVHS = general("craftVHS")
    static let kLightLeak = color("craftLightLeak")
    static let kPrism = general("craftPrism")
    static let kSparkleSeeds = color("craftSparkleSeeds")
    static let kOldFilm = color("craftOldFilm")
    static let kHalftone = general("craftHalftone")
    static let kDuotone = color("craftDuotone")
    static let kThermal = color("craftThermal")
    static let kHolo = color("craftHolo")
    static let kMirror = warp("craftMirror")
    static let kCRT = general("craftCRT")
    static let kEdges = general("craftEdges")
    static let kNeonCombine = color("craftNeonCombine")
    static let kSnow = color("craftSnow")
    static let kSkinQualifier = color("craftSkinQualifier")
    static let kSurfaceBlur = general("craftSurfaceBlur")
    static let kSkinFinish = color("craftSkinFinish")
    static let kTeeth = color("craftTeeth")
    static let kEyes = color("craftEyes")
    static let kFaceWarp = warp("craftFaceWarp")
    static let kDim = color("craftDim")

    /// Compile every kernel up front (first use otherwise stalls a frame).
    static func warmUp() {
        _ = [kTune, kGrain, kLook, kHighlights, kAddGlow, kScreenLift, kMix, kMaskMix, kLightLeak, kSparkleSeeds,
             kOldFilm, kDuotone, kThermal, kHolo, kNeonCombine, kSnow, kSkinQualifier, kSkinFinish, kTeeth, kEyes, kDim]
        _ = [kGlitch, kVHS, kPrism, kHalftone, kCRT, kEdges, kSurfaceBlur]
        _ = [kMirror, kFaceWarp]
    }

    // MARK: Helpers

    static func rect(_ r: CGRect) -> CIVector { CIVector(cgRect: r) }

    /// A general kernel over `extent` whose taps reach `reach` pixels in any direction.
    static func applyGeneral(_ k: CIKernel, _ img: CIImage, reach: CGFloat, extent: CGRect? = nil,
                             _ args: [Any]) -> CIImage {
        let ext = extent ?? img.extent
        let input = img.edgePadded(reach + 2)
        return k.apply(extent: ext, roiCallback: { _, r in r.insetBy(dx: -reach - 2, dy: -reach - 2) },
                       arguments: [input] + args) ?? img
    }
}
