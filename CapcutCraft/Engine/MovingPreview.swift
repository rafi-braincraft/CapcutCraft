import AVFoundation
import CoreImage
import VideoToolbox

/// Moving pictures for the effect and transition lists. The export renderer draws them from the project's own
/// clips, so a tile shows what an effect really does.
nonisolated enum MovingPreview {
    /// One round of an effect is this many pictures, kept side by side in one image.
    static let count = 24, columns = 4, seconds = 3.0, cutSeconds = 2.0
    static let cell = CGSize(width: 168, height: 136)
    private static let box = CGRect(origin: .zero, size: cell)
    private static let store: NSCache<NSString, Box<CGImage>> = { let c = NSCache<NSString, Box<CGImage>>(); c.totalCostLimit = 80_000_000; return c }()

    /// What the tiles are drawn from: three seconds of a clip, or one photo.
    final class Source: @unchecked Sendable {
        let key: String, frames: [CIImage]
        private let lock = NSLock()
        private var maps: [CIImage?]?

        init(key: String, frames: [CIImage], maps: [CIImage?]? = nil) { self.key = key; self.frames = frames; self.maps = maps }

        subscript(_ n: Int) -> CIImage { frames[n % frames.count] }
        /// Where people are in each picture, worked out when the first body effect asks.
        func people(_ n: Int) -> CIImage? {
            lock.lock()
            defer { lock.unlock() }
            if maps == nil { let finder = PersonCutout(); maps = frames.map { finder.map($0, still: nil) } }
            return maps![n % maps!.count]
        }
        /// Whether body effects have someone to work with here.
        private(set) lazy var hasPeople: Bool = {
            let seen = frames.indices.filter { n in
                guard let m = people(n) else { return false }
                var mean = [Float](repeating: 0, count: 4)
                SceneRenderer.context.render(m.apply("CIAreaAverage", ["inputExtent": CIVector(cgRect: m.extent)]), toBitmap: &mean, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
                return mean[0] > 0.02
            }
            return seen.count * 3 > frames.count
        }()
    }

    /// Drawn hills and a dancer, for lists without a clip and for body effects when a clip shows nobody.
    static let sample: Source = {
        let times = (0..<count).map { Double($0) / Double(count) * seconds }
        return Source(key: "sample", frames: times.map { keep(SampleScene.picture(cell, at: $0)) }, maps: times.map { keep(BodyMap.make(SampleScene.mask(cell, at: $0), box)) })
    }()
    /// The same place without the dancer moving on, for the other side of a cut.
    static let sampleNext: Source = Source(key: "sample2", frames: (0..<count).map {
        keep(sample[$0].turned(sx: -1, about: box.mid).apply("CIHueAdjust", ["inputAngle": 2.2]).apply("CIColorControls", ["inputBrightness": 0.04, "inputSaturation": 1.1]).cropped(to: box))
    })

    /// Pictures from one stretch of a clip. `from` and `length` are seconds on the timeline, counted from where the clip starts.
    @concurrent static func load(_ clip: Clip, from: Double, length: Double, folder: URL) async -> Source? {
        let url = folder.appendingPathComponent(clip.media.file), key = "\(clip.media.file)|\(clip.sourceOffset(at: from))|\(length)|\(clip.flipH)\(clip.flipV)"
        func fit(_ cg: CGImage) -> CIImage {
            var i = CIImage(cgImage: cg)
            if clip.flipH || clip.flipV { i = i.turned(sx: clip.flipH ? -1 : 1, sy: clip.flipV ? -1 : 1, about: i.extent.mid) }
            let k = max(cell.width / i.extent.width, cell.height / i.extent.height), w = i.extent.width * k, h = i.extent.height * k
            // Upright pictures are cut a little above the middle, where faces usually are.
            return keep(i.transformed(by: .init(scaleX: k, y: k), highQualityDownsample: true).moved((cell.width - w) / 2, (cell.height - h) * (h > cell.height * 1.2 ? 0.66 : 0.5)).cropped(to: box))
        }
        if clip.isImage {
            guard let s = CGImageSourceCreateWithURL(url as CFURL, nil), let cg = CGImageSourceCreateThumbnailAtIndex(s, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 480] as CFDictionary) else { return nil }
            return Source(key: key, frames: [fit(cg)])
        }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 480, height: 480)
        g.requestedTimeToleranceBefore = cm(0.05)
        g.requestedTimeToleranceAfter = cm(0.05)
        // Short clips go back and forth, so nothing jumps.
        let room = max(clip.duration - max(from, 0) - 0.05, 0.05)
        let at = (0..<count).map { n -> Double in
            let t = Double(n) / Double(count) * length, back = t.truncatingRemainder(dividingBy: room * 2)
            return clip.sourceStart + clip.sourceOffset(at: max(from, 0) + (back > room ? room * 2 - back : back))
        }
        var found: [Int: CIImage] = [:]
        let wanted = Dictionary(grouping: at.indices, by: { Int(at[$0] * 600) })
        for await r in g.images(for: wanted.keys.sorted().map { CMTime(value: Int64($0), timescale: 600) }) {
            guard let cg = try? r.image, let slots = wanted[Int(r.requestedTime.value * 600 / Int64(max(r.requestedTime.timescale, 1)))] else { continue }
            let picture = fit(cg)
            for s in slots { found[s] = picture }
        }
        guard let first = found.min(by: { $0.key < $1.key })?.value else { return nil }
        var last = first
        return Source(key: key, frames: (0..<count).map { if let f = found[$0] { last = f }; return last })
    }

    /// Draws once, into memory the graphics chip can read again without another copy.
    private static func keep(_ i: CIImage) -> CIImage {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(cell.width), Int(cell.height), kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &made)
        guard let b = made else { return i }
        SceneRenderer.context.render(i, to: b, bounds: box, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return CIImage(cvPixelBuffer: b, options: [.colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
    }

    // MARK: Drawing

    static func cached(_ key: String) -> CGImage? { store.object(forKey: key as NSString)?.value }
    static func forget() { store.removeAllObjects() }

    static func key(effect name: String, _ layers: [EffectLayer]?, _ s: Source) -> String { "e\(name)|\(layers.map { "\($0)" } ?? "")|\(s.key)" }
    /// One round of an effect. Photos get a single picture.
    static func effect(_ name: String, layers: [EffectLayer]? = nil, moving: Bool = true, from s: Source) -> CGImage? {
        let steps = EffectTemplates.steps(name, mix: layers), tuning = layers.map { EffectTuning(layers: $0) }
        let body = steps.contains { $0.name != "parallax" && EffectTemplates.uses($0.name).contains("m") }, from = body && !s.hasPeople ? sample : s
        return sheet(key(effect: name, layers, s), moving ? count : 1) { n in
            Effects.apply(name, to: from[n], time: moving ? Double(n) / Double(count) * seconds : Effects.bestMoment, amount: 0.7, length: seconds, tuning: tuning) { _ in body ? from.people(n) : nil }
        }
    }

    static func key(cut r: TransitionRef, _ a: Source, _ b: Source) -> String { "t\(r.name)|\(r.layers.map { "\($0)" } ?? "")|\(a.key)|\(b.key)" }
    static func cut(_ r: TransitionRef, from a: Source, to b: Source) -> CGImage? {
        sheet(key(cut: r, a, b), count) { n in
            Transitions.apply(r, from: a[n], to: b[n], progress: (Double(n) / Double(count) * cutSeconds - 0.4) / 1.2, rect: box)
        }
    }

    private static func sheet(_ key: String, _ pictures: Int, _ draw: (Int) -> CIImage) -> CGImage? {
        let across = pictures == 1 ? 1 : columns, down = (pictures + across - 1) / across, w = Int(cell.width), h = Int(cell.height)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w * across, h * down, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &made)
        guard let b = made else { return nil }
        let target = CIRenderDestination(pixelBuffer: b)
        target.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        var last: CIRenderTask?
        for n in 0..<pictures {
            let at = CGPoint(x: n % across * w, y: (down - 1 - n / across) * h)
            last = (try? SceneRenderer.context.startTask(toRender: draw(n).composited(over: RGBA.black.image(box)), from: box, to: target, at: at)) ?? last
        }
        guard last != nil, (try? last?.waitUntilCompleted()) != nil else { return nil }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(b, options: nil, imageOut: &image)
        if let image { store.setObject(Box(image), forKey: key as NSString, cost: w * across * h * down * 4) }
        return image
    }
}
