//
//  OpticalEffects.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//
//  Optical sheet: RGB, Aberration, Fisheye.
//

import CoreImage

enum OpticalEffects {
    /// RGB split (adj-Rgb), OBSERVED: AFPCIChromaticAberration with radius 10·(w/720)·x and
    /// angle 0 on an edge-clamped copy of the photo. Each channel moves the full radius in its
    /// own direction, 120° apart: red at angle + 90° (up), green at angle − 30°, blue at
    /// angle + 210°. Every channel also moves a constant ≈ 0.3 px left and up, as measured.
    /// Checked against Prequel's exports at 50/75/100: mean error 1.3–1.45/255 on a photo,
    /// 1.2–1.4/255 on a colour chart, about what HEIC compression alone costs on this much
    /// colour fringing.
    static func rgbSplit(_ img: CIImage, _ x: CGFloat, _ s: RenderScale, angle: CGFloat = 0) -> CIImage {
        let r = 10 * s.w720 * x
        guard r > 0.01 else { return img }
        let offset: CGFloat = 0.3
        let source = img.edgePadded(r + 4)
        func shifted(_ a: CGFloat) -> CIImage {
            source.transformed(by: CGAffineTransform(translationX: r * cos(a) - offset, y: r * sin(a) + offset))
        }
        return Kernels.rgbMerge(red: shifted(angle + .pi / 2), green: shifted(angle - .pi / 6),
                                blue: shifted(angle + 7 * .pi / 6), extent: img.extent)
    }

    /// Aberration (adj-Aberration), OBSERVED parameters (blur 10·(w/720)·x px, 20 samples, centre
    /// 0.5/0.5, falloff 0), REBUILT AFPCITransverseChromaticAberrationEx from Prequel's exports:
    /// radial colour fringes that grow toward the edges, blue reaching furthest (see
    /// adjTransverseCA). Three details matter. Prequel pads the photo by 50·m before the filter,
    /// which moves the effect's centre 50·m px right and up. The filter runs on sRGB-encoded
    /// values. The radius-0 AFPCIChromaticAberration after it still moves the photo ≈ 0.3 px left
    /// and up, as in RGB. Checked against Prequel's exports at 50/75/100: mean error
    /// 0.68–0.71/255 on a photo, 0.85–0.89/255 on a colour chart.
    static func aberration(_ img: CIImage, _ x: CGFloat, _ s: RenderScale) -> CIImage {
        let blur = 10 * s.w720 * x
        guard blur > 0.01 else { return img }
        let inset = 50 * s.m, e = img.extent
        let fringed = Kernels.transverseCA(Kernels.encodeSRGB(img),
                                           center: CGPoint(x: e.midX + inset, y: e.midY + inset),
                                           size: CGSize(width: e.width + 2 * inset, height: e.height + 2 * inset),
                                           blur: blur, samples: 20)
        let offset: CGFloat = 0.3
        let shifted = fringed.edgePadded(2).transformed(by: CGAffineTransform(translationX: -offset, y: offset))
        return Kernels.decodeSRGB(shifted.cropped(to: e))
    }

    /// Fisheye (adj-Fisheye), OBSERVED: ACIFilterOpticalCompensation(intensity x), x −1…1, REBUILT
    /// from Prequel's exports. x > 0 is a barrel bulge (the centre magnified up to 2× at 100,
    /// the corners fixed), x < 0 a pincushion (the centre shrunk to 0.75× at −100, the edge
    /// midpoints fixed); see adjLensWarp. Checked against Prequel's exports at ±50/±100: mean
    /// error 0.27–0.32/255 on a photo, 0.88–1.01/255 on a colour chart.
    /// The warp is about the photo's frame (`s.extent`), so masks warped with it stay registered.
    static func fisheye(_ img: CIImage, _ x: CGFloat, _ s: RenderScale) -> CIImage {
        guard abs(x) > 0.001 else { return img }
        return Kernels.lensWarp(img, k: x, frame: s.extent)
    }
}
