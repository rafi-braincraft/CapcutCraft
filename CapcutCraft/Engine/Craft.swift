import AdjustKit
import CoreImage
import CraftKit
import Foundation
import Vision

/// AdjustKit and CraftKit, the engines shared with LumiCraft, inside our own renderer. No other file knows them.
nonisolated enum Craft {
    /// The kits work in linear light and from the origin; the scene holds sRGB values wherever the picture lies.
    private static func linear(_ i: CIImage, _ work: (CIImage) -> CIImage) -> CIImage {
        let e = i.extent
        guard !e.isInfinite, e.width >= 2, e.height >= 2 else { return i }
        return work(i.moved(-e.minX, -e.minY).apply("CISRGBToneCurveToLinear")).apply("CILinearToSRGBToneCurve").moved(e.minX, e.minY).cropped(to: e)
    }

    /// Compiles every kernel ahead of the first slider.
    static func warmUp() { AdjustPipeline.warmUp(); CraftPipeline.warmUp() }

    // MARK: Adjust

    /// Tint and clarity exist on both sides; ours stay.
    private static let tools: [String: AdjustTool] = Dictionary(uniqueKeysWithValues: AdjustKey.allCases.compactMap { k in
        k == .tint || k == .clarity ? nil : AdjustTool(rawValue: k.rawValue).map { (k.rawValue, $0) }
    })
    private static let tones: [String: TuneTool] = Dictionary(uniqueKeysWithValues: [
        (AdjustKey.exposure, TuneTool.exposure), (.brightness, .brightness), (.highlights, .highlights), (.shadows, .shadows), (.blackPoint, .blackPoint),
        (.colorDensity, .colorDensity), (.dehaze, .dehaze),
    ].map { ($0.0.rawValue, $0.1) })

    /// Light, in one pass and in linear light: more exposure bends towards white, and shadows open without greying the rest.
    static func tone(_ i: CIImage, _ a: Adjustments) -> CIImage {
        var doc = EditDocument()
        for (key, value) in a.values where value != 0 { if let t = tones[key] { doc.tune[t] = value } }
        guard !doc.tune.isNeutral else { return i }
        return linear(i) { CraftPipeline.develop(doc, image: $0, context: RenderContext()) }
    }

    /// The sliders ColorEngine doesn't draw itself. `depth` is only asked when one of them tells near from far.
    static func adjust(_ i: CIImage, _ a: Adjustments, time: Double, depth: (() -> Depth?)?) -> CIImage {
        var doc = EditDocument(), deep = false
        for (key, value) in a.values {
            // Dust shows its first specks at about three quarters of the kit's range.
            if key == AdjustKey.dust.rawValue, value != 0 { doc.adjust[.dust] = value < 0 ? value * 0.24 - 0.76 : value * 0.24 + 0.76 }
            else if key == AdjustKey.glow.rawValue { doc.tune[.glow] = value }
            else if let t = tools[key] {
                doc.adjust[t] = value
                deep = deep || t.needsDepth && t != .focusPoint && t != .focusRange
            }
        }
        guard !doc.adjust.isNeutral || !doc.tune.isNeutral else { return i }
        // Dust falls anew twelve times a second.
        doc.adjust.seed = 1 + Int(time * 12) % 499
        doc.adjust.lensShape = a.lens.flatMap { LensShape.allCases.firstIndex(of: $0) } ?? 0
        let scene = deep ? depth?()?.analysis : nil
        return linear(i) { CraftPipeline.develop(doc, image: $0, context: RenderContext(adjustAnalysis: scene, time: time)) }
    }

    // MARK: Looks

    static func look(_ i: CIImage, _ id: String, _ amount: Double, time: Double) -> CIImage {
        var doc = EditDocument()
        doc.look = LookSelection(id: id, amount: min(max(amount, 0), 1))
        return linear(i) { CraftPipeline.develop(doc, image: $0, context: RenderContext(time: time)) }
    }

    // MARK: Effects

    /// The kit's effects that ours didn't have, under our names.
    private static let effects: [String: (EffectKind, Int)] = [
        "Holo foil": (.holo, 0), "Prism edge": (.prism, 0),
        "Rosy leak": (.lightLeak, 1), "Sea leak": (.lightLeak, 2), "Curved TV": (.crt, 0), "Neon drawing": (.neon, 0), "Dot print": (.halftone, 0),
        "Colour dots": (.halftone, 1), "Sunset ink": (.duotone, 0), "Ocean ink": (.duotone, 1), "Mint ink": (.duotone, 2), "Night ink": (.duotone, 3),
        "Twist mirror": (.mirror, 4),
    ]
    /// The kit's glints and flakes are made for still pictures and hardly show in a video, so our own functions draw these.
    private static let drawn: [String: (function: String, variant: Double, color: String)] = [
        "Star sparkle": ("sparkle", 0, "ffffff"), "Gold sparkle": ("sparkle", 0, "ffcf5a"), "Rainbow sparkle": ("sparkle", 1, "ffffff"), "Soft snow": ("softSnow", 0, "ffffff"),
    ]
    static let effectNames = (Array(effects.keys) + Array(drawn.keys)).sorted()
    static func moves(_ name: String) -> Bool { drawn[name] != nil || effects[name]?.0.isAnimated == true }

    /// Nil when `name` isn't one of these.
    static func effect(_ name: String, to i: CIImage, time: Double, amount: Double) -> CIImage? {
        if let d = drawn[name] { return Kernels.draw(d.function, [i], in: i.extent, Kernels.Setting(time: time, amount: amount, variant: d.variant, a: RGBA(hex: d.color))) }
        guard let (kind, variant) = effects[name] else { return nil }
        return linear(i) { CraftPipeline.preview(effect: EffectInstance(kind: kind, amount: amount, variant: variant, seed: 7), on: $0, time: time) }
    }

    // MARK: Faces

    struct Faces: @unchecked Sendable {
        fileprivate let found: FaceAnalysis
        var isEmpty: Bool { found.isEmpty }
        var count: Int { found.faces.count }
        /// Looks for faces in a small copy. Takes a few milliseconds, so not on the main thread.
        static func find(in small: CIImage) -> Faces { Faces(found: .detect(in: small)) }
    }

    static func beauty(_ i: CIImage, _ b: Beauty, _ faces: Faces) -> CIImage {
        guard !b.isIdentity, !faces.isEmpty else { return i }
        var doc = EditDocument()
        for (key, value) in b.values { if let t = BeautyTool(rawValue: key) { doc.beauty[t] = value } }
        doc.beauty.eyeHue = b.eyeHue
        return linear(i) { CraftPipeline.develop(doc, image: $0, context: RenderContext(faces: faces.found)) }
    }

    // MARK: Depth

    struct Depth: @unchecked Sendable {
        fileprivate let analysis: AdjustAnalysis
        /// The photo itself says how far everything is, as Portrait photos do.
        var isMeasured: Bool { analysis.depthSource == .portrait }
        var hasSubject: Bool { analysis.subjectSource != .fallbackEllipse }

        /// A photo is read once: its own Portrait depth when it has one, otherwise from what stands out in it. Takes up to half a second.
        static func read(_ photo: CIImage, file: URL?) -> Depth {
            let a = AdjustAnalyzer.analyze(photo, source: file.flatMap { try? AdjustSource(contentsOf: $0) })
            // The maps are plain numbers in a linear picture; our scene would brighten them.
            func numbers(_ i: CIImage) -> CIImage { i.apply("CISRGBToneCurveToLinear") }
            return Depth(analysis: AdjustAnalysis(subject: numbers(a.subject), depth: numbers(a.depth), subjectSource: a.subjectSource, depthSource: a.depthSource,
                                                  // The stand-in puts the subject in the nearest plane. Its average is a little behind that, because of soft edges.
                                                  depthPercentiles: a.depthPercentiles, subjectDepth: a.depthSource == .estimated ? a.depthPercentiles[0] : a.subjectDepth,
                                                  refocusDepth: numbers(a.refocusDepth)))
        }

        /// For video, from the people alone: they are near, and the ground runs away from them.
        static func guess(_ people: CIImage, over e: CGRect) -> Depth { Depth(analysis: .estimated(subject: people.moved(-e.minX, -e.minY), size: e.size)) }

        /// The same maps after the picture was turned, cropped or flipped.
        func changed(_ f: (CIImage) -> CIImage) -> Depth {
            Depth(analysis: AdjustAnalysis(subject: f(analysis.subject), depth: f(analysis.depth), subjectSource: analysis.subjectSource, depthSource: analysis.depthSource,
                                           depthPercentiles: analysis.depthPercentiles, subjectDepth: analysis.subjectDepth, refocusDepth: f(analysis.refocusDepth)))
        }
        /// White where the subject is.
        var subject: CIImage { analysis.subject }
        /// Where the focus slider has to stand for this point of the map to be sharp.
        func focus(at p: CGPoint) -> Double {
            let spot = CGRect(x: p.x - 2, y: p.y - 2, width: 5, height: 5).intersection(analysis.depth.extent)
            guard !spot.isEmpty else { return 0.5 }
            var v = [Float](repeating: 0, count: 4)
            let mean = analysis.depth.apply("CIAreaAverage", ["inputExtent": CIVector(cgRect: spot)])
            SceneRenderer.context.render(mean, toBitmap: &v, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
            return analysis.focusPoint(for: v[0])
        }
    }
}

/// Finds faces and depth in what is being drawn. Photos are read once; of a video the frame on show is remembered, so sliders stay quick while it is paused.
nonisolated final class SceneReader: @unchecked Sendable {
    nonisolated(unsafe) private static let photos = NSCache<NSString, Box<Craft.Depth>>()
    nonisolated(unsafe) private static let faces = NSCache<NSString, Box<Craft.Faces>>()
    private var frame: (key: String, faces: Craft.Faces?, depth: Craft.Depth?) = ("", nil, nil)

    static func forget() { photos.removeAllObjects(); faces.removeAllObjects() }

    /// `key` names the picture, or the clip and its time. `still` keeps the answer for good.
    func faces(in picture: CIImage, key: String, still: Bool) -> Craft.Faces {
        if still, let hit = Self.faces.object(forKey: key as NSString) { return hit.value }
        if !still, frame.key == key, let f = frame.faces { return f }
        let found = PersonCutout.small(picture, side: still ? 1280 : 720).map { Craft.Faces.find(in: $0) } ?? Craft.Faces.find(in: picture)
        if still { Self.faces.countLimit = 40; Self.faces.setObject(Box(found), forKey: key as NSString) } else { remember(key) { $0.faces = found } }
        return found
    }

    func photo(_ picture: CIImage, key: String, file: URL?) -> Craft.Depth {
        if let hit = Self.photos.object(forKey: key as NSString) { return hit.value }
        let d = Craft.Depth.read(picture, file: file)
        Self.photos.countLimit = 12
        Self.photos.setObject(Box(d), forKey: key as NSString)
        return d
    }

    func video(_ picture: CIImage, key: String, people: (CIImage) -> CIImage?) -> Craft.Depth? {
        if frame.key == key, let d = frame.depth { return d }
        guard let p = people(picture) else { return nil }
        let d = Craft.Depth.guess(p, over: picture.extent)
        remember(key) { $0.depth = d }
        return d
    }

    private func remember(_ key: String, _ f: (inout (key: String, faces: Craft.Faces?, depth: Craft.Depth?)) -> Void) {
        if frame.key != key { frame = (key, nil, nil) }
        f(&frame)
    }
}
