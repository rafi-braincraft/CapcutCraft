import CoreImage
import Vision

/// Questions about a photo that take a moment. They are answered away from the interface.
nonisolated enum PhotoTools {
    /// A clip's box, small, with the photo in it as it came. Of a video it is the frame at `t` seconds of the source.
    private static func plain(_ c: Clip, _ folder: URL, side: Double, at t: Double = 0) async -> (picture: CIImage, fit: CGSize)? {
        guard let raw = c.isImage ? SceneRenderer.still(c.media.file, in: folder) : (try? await MediaKit.frame(c.media, at: t, in: folder)).map({ CIImage(cgImage: $0) }) else { return nil }
        let fit = SceneRenderer.fitSize(c, in: CGSize(width: side, height: side))
        return (SceneRenderer.shaped(raw, c, fit), fit)
    }

    /// Where the focus slider has to stand for one point of the photo to be sharp. `p` is a fraction of the clip's box, from its top left.
    @concurrent static func focus(_ c: Clip, at p: CGPoint, time t: Double = 0, in folder: URL) async -> Double? {
        if !c.isImage {
            guard let (picture, fit) = await plain(c, folder, side: 512, at: t), let people = PersonCutout().people(in: picture) else { return nil }
            return Craft.Depth.guess(people, over: picture.extent).focus(at: CGPoint(x: p.x * fit.width, y: (1 - p.y) * fit.height))
        }
        guard let raw = SceneRenderer.still(c.media.file, in: folder), let (_, fit) = await plain(c, folder, side: 512) else { return nil }
        let depth = SceneReader().photo(raw, key: c.media.file, file: folder.appendingPathComponent((c.original ?? c.media).file)).changed { SceneRenderer.shaped($0, c, fit) }
        return depth.focus(at: CGPoint(x: p.x * fit.width, y: (1 - p.y) * fit.height))
    }

    /// Whether anything stands out from the rest of the photo.
    @concurrent static func hasSubject(_ c: Clip, in folder: URL) async -> Bool {
        guard let raw = SceneRenderer.still(c.media.file, in: folder) else { return false }
        return SceneReader().photo(raw, key: c.media.file, file: folder.appendingPathComponent((c.original ?? c.media).file)).hasSubject
    }

    @concurrent static func faces(_ c: Clip, time t: Double = 0, in folder: URL) async -> Int { await plain(c, folder, side: 1280, at: t).map { Craft.Faces.find(in: $0.picture).count } ?? 0 }

    /// Temperature and tint that turn what lies under a finger into a grey.
    @concurrent static func neutral(_ c: Clip, at p: CGPoint, time t: Double = 0, in folder: URL) async -> (temperature: Double, tint: Double)? {
        guard let (picture, fit) = await plain(c, folder, side: 512, at: t) else { return nil }
        let spot = CGRect(x: p.x * fit.width - 3, y: (1 - p.y) * fit.height - 3, width: 7, height: 7).intersection(picture.extent)
        guard !spot.isEmpty else { return nil }
        let one = CGRect(x: 0, y: 0, width: 1, height: 1)
        func read(_ i: CIImage) -> [Float] {
            var v = [Float](repeating: 0, count: 4)
            SceneRenderer.context.render(i, toBitmap: &v, rowBytes: 16, bounds: one, format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return v
        }
        // The sliders before these two still count.
        let seen = read(Craft.tone(picture, c.adjust).cropped(to: picture.extent).apply("CIAreaAverage", ["inputExtent": CIVector(cgRect: spot)]))
        guard seen[0] + seen[1] + seen[2] > 0.06, min(seen[0], seen[1], seen[2]) < 0.985 else { return nil }
        let dot = CIImage(color: CIColor(red: Double(seen[0]), green: Double(seen[1]), blue: Double(seen[2]), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!).cropped(to: one)
        func miss(_ t: Double, _ n: Double) -> Double {
            var a = Adjustments()
            a[.temperature] = t; a[.tint] = n
            let v = read(ColorEngine.adjust(dot, a, time: 0)), mean = max((v[0] + v[1] + v[2]) / 3, 0.001)
            return Double((abs(v[0] - v[1]) + abs(v[2] - v[1]) + abs(v[0] - v[2])) / mean)
        }
        var best = (t: 0.0, n: 0.0, miss: miss(0, 0)), step = 0.25
        for round in 0..<4 {
            let from = (best.t, best.n), reach = round == 0 ? 4 : 2
            for i in -reach...reach { for j in -reach...reach where i != 0 || j != 0 {
                let t = from.0 + Double(i) * step, n = from.1 + Double(j) * step
                guard abs(t) <= 1, abs(n) <= 1 else { continue }
                let m = miss(t, n)
                if m < best.miss - 0.0005 { best = (t, n, m) }
            } }
            step /= 2.5
        }
        return (best.t, best.n)
    }

    /// Degrees clockwise that make the horizon level. Nil when there is none to see.
    @concurrent static func level(_ c: Clip, time t: Double = 0, in folder: URL) async -> Double? {
        var flat = c
        flat.straighten = nil; flat.crop = [0, 0, 1, 1]; flat.flipH = false; flat.flipV = false
        guard let (picture, fit) = await plain(flat, folder, side: 1024, at: t), let small = SceneRenderer.context.createCGImage(picture, from: CGRect(origin: .zero, size: fit).integral),
              let a = Tilt.measure(small), abs(a) > 0.1 else { return nil }
        return -a
    }

    /// Fills what was painted over with texture from the rest of the photo. The strokes are fractions of a canvas of `canvas`.
    @concurrent static func erase(_ strokes: [BrushStroke], from c: Clip, canvas: CGSize, in folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> CGImage {
        let photo = try await MediaKit.picture(c, at: 0, in: folder), source = CGSize(width: photo.width, height: photo.height)
        return try Inpaint.fill(photo, mask: try hole(strokes, c, source, canvas), progress: progress)
    }

    /// The strokes as they lie on the photo itself, whatever was turned, cropped, moved or enlarged since.
    static func hole(_ strokes: [BrushStroke], _ c: Clip, _ source: CGSize, _ canvas: CGSize) throws -> CGImage {
        let fit = SceneRenderer.fitSize(c, in: canvas), k = min(1, 2400 / max(source.width, source.height)), w = max(Int(source.width * k), 1), h = max(Int(source.height * k), 1)
        let there = SceneRenderer.mapping(c, source, fit).concatenating(CGAffineTransform(translationX: -fit.width / 2, y: -fit.height / 2)).concatenating(SceneRenderer.matrix(c.transform, Pose(), canvas))
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw EngineError("There isn't enough memory for this picture.") }
        g.scaleBy(x: Double(w) / source.width, y: Double(h) / source.height)
        g.concatenate(there.inverted())
        g.setLineCap(.round); g.setLineJoin(.round)
        for s in strokes {
            guard let first = s.points.first else { continue }
            func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * canvas.width, y: (1 - p.y) * canvas.height) }
            g.setStrokeColor(CGColor(gray: s.erase ? 0 : 1, alpha: 1))
            g.setLineWidth(s.width * min(canvas.width, canvas.height))
            g.move(to: at(first))
            if s.points.count == 1 { g.addLine(to: CGPoint(x: at(first).x + 0.1, y: at(first).y)) } else { for p in s.points.dropFirst() { g.addLine(to: at(p)) } }
            g.strokePath()
        }
        guard let made = g.makeImage() else { throw EngineError("There isn't enough memory for this picture.") }
        return made
    }
}
