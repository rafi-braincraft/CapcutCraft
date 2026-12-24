//
//  StylizeEffects.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//
//  Stylize sheet: Dust, Vintage, Pixelation.
//

import CoreImage

enum StylizeEffects {
    /// Dust (adj-Dust), MEASURED from Prequel's exports at ±100 (white and black photos, 16:9 and
    /// 9:16) and screen recordings of the whole slider. x > 0 white specks, x < 0 black.
    /// The noise is Prequel's After Effects-style fractal noise rebuilt from its statistics:
    /// a lattice 10·m px wide anchored at the top-left corner, 3 finer octaves (0.57× size,
    /// 0.7× weight), soft-linear value noise. Prequel seeds it with the day of the month, so its
    /// specks move from day to day; here the photo's own seed keeps preview and export alike.
    /// adj-Dust's contrast 20·(1 − |x|/2) and brightness 10·(|x|/2 − 0.75) clip it to specks,
    /// so coverage grows about 300× from 1 to 100. Then a disc blur of m, 70 % opacity, and the
    /// white or black composited over sRGB-encoded values (the brightest speck is 0.7·255).
    static func dust(_ img: CIImage, _ x: CGFloat, _ s: RenderScale, seed: Int) -> CIImage {
        let a = abs(x)
        guard a > 0.0001 else { return img }
        let e = img.extent
        let mask = Kernels.dustNoise(photo: e, extent: e.insetBy(dx: -ceil(2 * s.m), dy: -ceil(2 * s.m)),
                                     cell: 10 * s.m, contrast: 20 * (1 - 0.5 * a),
                                     brightness: 10 * (-0.75 + 0.5 * a), seed: seed)
            .f("CIDiscBlur", [kCIInputRadiusKey: s.m]).cropped(to: e)
        let color = CIImage(color: x > 0 ? .white : .black).cropped(to: e)
        let specks = color.masked(by: mask).opacity(0.7)
        return Kernels.decodeSRGB(specks.over(Kernels.encodeSRGB(img)).cropped(to: e))
    }

    /// Vintage (adj-Vintage), OBSERVED and checked against Prequel's own exports at 50, 75 and
    /// 100 (mean error 0.5–0.7/255 on a photo, 1.0/255 on a colour checkerboard): soft focus +
    /// halation, on sRGB-encoded values (in linear light it was 2–10/255 off).
    /// 1) blur 2·x·m, re-sharpen (unsharp x, 5·x·m), keep the lighter of the two;
    /// 2) pixels whose encoded Rec.709 luma is at least 0.75, at 80 %·x, blurred 30·x·m
    ///    (not edge-extended), screened on twice. The threshold is exact: 0.72 or 0.78 is
    ///    several times further off on the photo.
    static func vintage(_ img: CIImage, _ x: CGFloat, _ s: RenderScale) -> CIImage {
        guard x > 0.0001 else { return img }
        let e = img.extent
        let encoded = Kernels.encodeSRGB(img)
        let blurred = encoded.gaussian(2 * x * s.m)
        let resharpened = blurred.unsharp(radius: 5 * x * s.m, intensity: x)
        let soft = blurred.f("CILightenBlendMode", [kCIInputBackgroundImageKey: resharpened]).cropped(to: e)
        let highlights = encoded.masked(by: Kernels.lumaThreshold(encoded, 0.75)).opacity(0.8 * x)
        let halation = highlights.f("CIGaussianBlur", [kCIInputRadiusKey: 30 * x * s.m]).cropped(to: e)
        return Kernels.decodeSRGB(halation.screen(over: halation.screen(over: soft)).cropped(to: e))
    }

    /// Pixelation, MEASURED from Prequel's exports at 50 and 100 and from screen recordings of
    /// the whole slider (the package itself is server-delivered, not in the app): square blocks
    /// of (5 + 63·x)·m px, so 8·m at 5 and 68·m at 100, growing in a straight line and not
    /// rounded to whole pixels; the grid has a block corner at the centre of the photo, and each
    /// block takes the colour of the pixel at its centre.
    static func pixelation(_ img: CIImage, _ x: CGFloat, _ s: RenderScale) -> CIImage {
        guard x > 0.0001 else { return img }
        return Kernels.blockPixellate(img, size: (5 + 63 * x) * s.m)
    }
}
