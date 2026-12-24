import AVFoundation
import CoreImage
import UIKit
import Vision

/// Everything the renderer needs, frozen. Safe to hand to the compositor's queue.
nonisolated struct RenderScene: Sendable {
    var project: Project
    var placed: [PlacedClip]
    var tracks: [UUID: CMPersistentTrackID]
    var folder: URL
    /// The local adjustment whose area is tinted, while it is being chosen.
    var reveal: UUID?
    /// An upright picture that takes the place of a video's frames, while one moment of it is cropped.
    var stand: CIImage?
    /// Set for finished videos and pictures: enlarged clips keep all the detail their files have.
    var fine = false

    init(project: Project, tracks: [UUID: CMPersistentTrackID] = [:], folder: URL) {
        self.project = project
        self.placed = project.placed
        self.tracks = tracks
        self.folder = folder
    }
}

nonisolated final class SceneRenderer: @unchecked Sendable {
    typealias FrameSource = (CMPersistentTrackID) -> CIImage?

    static let context = drawer()
    /// For the small copies in which people are looked for. On a queue of its own, one of them doesn't have to wait for a whole picture to be drawn.
    static let side = drawer()
    private static func drawer() -> CIContext {
        let options: [CIContextOption: Any] = [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, .cacheIntermediates: false, .priorityRequestLow: false]
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return CIContext(options: options) }
        return CIContext(mtlCommandQueue: queue, options: options)
    }

    nonisolated(unsafe) private static let stills = NSCache<NSString, CIImage>()
    nonisolated(unsafe) private static let masks = NSCache<NSString, CIImage>()
    private let person = PersonCutout(), reader = SceneReader()

    func render(_ scene: RenderScene, at t: Double, size: CGSize, frame: @escaping FrameSource) -> CIImage {
        let rect = CGRect(origin: .zero, size: size), project = scene.project
        func full(_ p: PlacedClip) -> CIImage {
            let layer = picture(p.clip, local: t - p.start, duration: p.duration, size: size, scene: scene, frame: frame)
            let bg = background(project.background, behind: layer.source, rect)
            return place(layer.image, blend: p.clip.blend, over: bg).cropped(to: rect)
        }

        let active = scene.placed.filter { t >= $0.start - 0.0005 && t < $0.end - 0.0005 }
        var canvas: CIImage
        if active.count > 1, let transition = active[0].clip.transition, active[0].overlapOut > 0 {
            let p = (t - active[1].start) / active[0].overlapOut
            canvas = Transitions.apply(transition, from: full(active[0]), to: full(active[1]), progress: p, rect: rect)
        } else if let p = active.last ?? scene.placed.last {
            canvas = full(p)
        } else {
            canvas = project.background.color.image(rect)
        }

        for o in project.overlays.sorted(by: { $0.lane < $1.lane }) where t >= o.start && t < o.start + o.duration {
            let layer = picture(o, local: t - o.start, duration: o.duration, size: size, scene: scene, frame: frame)
            canvas = place(layer.image, blend: o.blend, over: canvas).cropped(to: rect)
        }
        // People are looked for once per picture, and only when an effect asks for them.
        var found: CIImage??
        let still = project.isPhoto ? Self.arrangement(project, size) : nil
        func people(_ picture: CIImage) -> CIImage? {
            if found == nil { found = .some(person.map(picture, still: still)) }
            return found ?? nil
        }
        for f in project.effects.sorted(by: { $0.lane < $1.lane }) where t >= f.start && t < f.end {
            switch f.kind {
            case .effect: canvas = Effects.apply(f.name, to: canvas, time: project.isPhoto ? Effects.bestMoment : t - f.start, amount: f.amount, length: f.duration, tuning: f.tuning, body: people)
            case .look: canvas = local(f, canvas, still, veil: scene.reveal == f.id) { ColorEngine.look($0, f.name, f.amount, time: t) }
            case .adjust:
                canvas = local(f, canvas, still, veil: scene.reveal == f.id) { picture in
                    ColorEngine.adjust(picture, f.adjust, time: t) {
                        if let still { return self.reader.photo(picture, key: "canvas\(still)", file: nil) }
                        return self.reader.video(picture, key: "canvas\(t)") { self.person.people(in: $0) }
                    }
                }
            }
            canvas = canvas.cropped(to: rect)
        }
        for item in project.texts.sorted(by: { $0.lane < $1.lane }) where t >= item.start && t < item.end {
            if let image = text(item, local: t - item.start, size: size) { canvas = image.composited(over: canvas) }
        }
        return canvas.cropped(to: rect)
    }

    /// Stays the same while only colours and strengths of a photo change, so people aren't looked for again.
    private static func arrangement(_ p: Project, _ size: CGSize) -> String {
        "\(size)" + (p.clips + p.overlays).map { "|\($0.media.file)\($0.crop)\($0.transform)\($0.fill)\($0.flipH)\($0.flipV)\($0.cutout)\($0.mask)\($0.turns ?? 0)\($0.straighten ?? 0)" }.joined()
    }

    /// Changes only the part of the picture the layer is meant for.
    private func local(_ f: EffectItem, _ canvas: CIImage, _ still: String?, veil: Bool = false, _ change: (CIImage) -> CIImage) -> CIImage {
        guard let area = f.area else { return change(canvas) }
        let e = canvas.extent, red = RGBA(r: 1, g: 0.16, b: 0.2, a: 0.42)
        let changed = veil ? red.image(e).composited(over: change(canvas)).cropped(to: e) : change(canvas).cropped(to: e)
        switch area.kind {
        case .subject, .background:
            guard let mask = person.matte(canvas, still: still) else { return area.kind == .background ? changed : canvas }
            let (top, under) = area.kind == .subject ? (changed, canvas) : (canvas, changed)
            return top.apply("CIBlendWithMask", ["inputBackgroundImage": under, "inputMaskImage": mask])
        case .circle, .gradient:
            return changed.apply("CIBlendWithMask", ["inputBackgroundImage": canvas, "inputMaskImage": Self.fading(area, e)])
        case .brush: return Self.painted(area.strokes, e, soft: area.shape.feather).map { changed.apply("CIBlendWithMask", ["inputBackgroundImage": canvas, "inputMaskImage": $0]) } ?? canvas
        }
    }

    /// White where a circle or gradient lets the change through, all of it in the middle and less towards its edge.
    static func fading(_ a: AreaMask, _ e: CGRect) -> CIImage {
        let m = a.shape, side = min(e.width, e.height), c = CGPoint(x: e.midX + m.x * e.width, y: e.midY - m.y * e.height), turn = m.rotation * .pi / 180
        let (inside, outside) = m.inverted ? (CIColor.black, CIColor.white) : (CIColor.white, CIColor.black)
        if a.kind == .circle {
            let r = max(side * m.size / 2, 1), smooth = CIVector(x: 0, y: 0, z: 3, w: -2)
            return CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": CIVector(x: 0, y: 0), "inputRadius0": r * (1 - min(max(m.feather, 0.01), 1)), "inputRadius1": r, "inputColor0": inside, "inputColor1": outside])!.outputImage!
                .transformed(by: CGAffineTransform(translationX: c.x, y: c.y).rotated(by: -turn).scaledBy(x: m.stretch, y: 1))
                .apply("CIColorPolynomial", ["inputRedCoefficients": smooth, "inputGreenCoefficients": smooth, "inputBlueCoefficients": smooth]).cropped(to: e)
        }
        // The change fills the side below the line.
        let w = side * (0.02 + m.feather * 0.9) / 2, d = CGPoint(x: -sin(turn) * w, y: -cos(turn) * w)
        return CIFilter(name: "CISmoothLinearGradient", parameters: ["inputPoint0": CIVector(x: c.x - d.x, y: c.y - d.y), "inputPoint1": CIVector(x: c.x + d.x, y: c.y + d.y), "inputColor0": outside, "inputColor1": inside])!.outputImage!.cropped(to: e)
    }

    /// White where the finger went. Drawn once per set of strokes.
    static func painted(_ strokes: [BrushStroke], _ e: CGRect, soft: Double = 0.5) -> CIImage? {
        guard strokes.contains(where: { !$0.erase }) else { return nil }
        let k = min(1, 1024 / max(e.width, e.height)), w = max(e.width * k, 2).rounded(), h = max(e.height * k, 2).rounded(), key = "brush\(strokes.hashValue)|\(w)x\(h)|\(soft)" as NSString
        if let hit = masks.object(forKey: key) { return hit.transformed(by: .init(scaleX: e.width / w, y: e.height / h)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true
        let cg = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { r in
            let c = r.cgContext
            c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.setLineCap(.round); c.setLineJoin(.round)
            for s in strokes {
                guard let first = s.points.first else { continue }
                c.setStrokeColor(CGColor(gray: s.erase ? 0 : 1, alpha: 1)); c.setLineWidth(s.width * min(w, h))
                c.move(to: CGPoint(x: first.x * w, y: first.y * h))
                for q in s.points.count > 1 ? Array(s.points.dropFirst()) : [first] { c.addLine(to: CGPoint(x: q.x * w + (s.points.count > 1 ? 0 : 0.1), y: q.y * h)) }
                c.strokePath()
            }
        }.cgImage
        guard let cg else { return nil }
        let mask = CIImage(cgImage: cg).bounded("CIGaussianBlur", ["inputRadius": min(w, h) * (0.001 + 0.022 * soft)])
        masks.countLimit = 24
        masks.setObject(mask, forKey: key)
        return mask.transformed(by: .init(scaleX: e.width / w, y: e.height / h))
    }

    private func place(_ image: CIImage?, blend: BlendMode, over bg: CIImage) -> CIImage {
        guard let image else { return bg }
        return blend == .normal ? image.composited(over: bg) : image.apply(blend.filterName, ["inputBackgroundImage": bg])
    }

    private func background(_ b: CanvasBackground, behind source: CIImage?, _ rect: CGRect) -> CIImage {
        guard b.blur > 0, let source, source.extent.width > 1 else { return b.color.image(rect) }
        let e = source.extent, k = max(rect.width / e.width, rect.height / e.height)
        return source.moved(-e.midX, -e.midY).transformed(by: .init(scaleX: k, y: k)).moved(rect.midX, rect.midY)
            .cropped(to: rect).bounded("CIGaussianBlur", ["inputRadius": min(rect.width, rect.height) * 0.08 * b.blur])
            .composited(over: b.color.image(rect))
    }

    /// Size of a clip on the canvas at transform scale 1.
    static func fitSize(_ clip: Clip, in size: CGSize) -> CGSize {
        let w = max(clip.upright.width * clip.crop[2], 1), h = max(clip.upright.height * clip.crop[3], 1)
        let k = clip.fill ? max(size.width / w, size.height / h) : min(size.width / w, size.height / h)
        return CGSize(width: w * k, height: h * k)
    }

    private func source(_ clip: Clip, scene: RenderScene, frame: FrameSource) -> CIImage? {
        if clip.isImage { return Self.still(clip.media.file, in: scene.folder) }
        if let s = scene.stand { return s }
        guard let id = scene.tracks[clip.id], let raw = frame(id) else { return nil }
        // Track transforms are y-down; flip into and out of that space.
        let h = raw.extent.height
        let up = raw.transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -h))
            .transformed(by: clip.media.preferredTransform)
        let e = up.extent
        return up.transformed(by: CGAffineTransform(scaleX: 1, y: -1)).moved(-e.minX, e.maxY)
    }

    /// Gives back memory once nothing is being edited.
    static func forget() {
        stills.removeAllObjects()
        masks.removeAllObjects()
        SceneReader.forget()
        TextRenderer.forget()
        context.clearCaches()
    }

    static func still(_ file: String, in folder: URL) -> CIImage? {
        let url = folder.appendingPathComponent(file), key = url.path as NSString
        if let hit = stills.object(forKey: key) { return hit }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: MediaRef.mostPixels(p[kCGImagePropertyPixelWidth] as? Double ?? 1, p[kCGImagePropertyPixelHeight] as? Double ?? 1), kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        let image = CIImage(cgImage: cg)
        stills.totalCostLimit = 350_000_000
        stills.setObject(image, forKey: key, cost: cg.width * cg.height * 4)
        return image
    }

    private func picture(_ clip: Clip, local t: Double, duration: Double, size: CGSize, scene: RenderScene, frame: FrameSource)
        -> (image: CIImage?, source: CIImage?) {
        guard let raw = source(clip, scene: scene, frame: frame) else { return (nil, nil) }
        // Scale first so every later pass works on as many pixels as are shown.
        let whole = Self.fitSize(clip, in: size), d = Self.detail(clip, raw.extent.size, whole, fine: scene.fine), fit = CGSize(width: whole.width * d, height: whole.height * d), box = CGRect(origin: .zero, size: fit)
        var i = Self.shaped(raw, clip, fit)
        let shape = "\(clip.media.file)\(clip.crop)\(clip.flipH)\(clip.flipV)\(clip.turns ?? 0)\(clip.straighten ?? 0)", moment = clip.isImage ? shape : "\(clip.id)\(shape)\(t)" + (scene.stand.map { "\(ObjectIdentifier($0).hashValue)" } ?? "")
        if let key = clip.chroma { i = ColorEngine.chroma(i, key) }
        let backdrop = i
        if let b = clip.beauty, !b.isIdentity { i = Craft.beauty(i, b, reader.faces(in: backdrop, key: moment, still: clip.isImage)) }
        if clip.cutout { i = person.cut(i, still: clip.isImage ? "\(shape)\(fit)" : nil, object: clip.cutoutObject == true, fine: scene.fine) }
        i = ColorEngine.adjust(i, clip.adjust, time: t) { [reader, person] in
            // A photo's own depth covers all of it, so the maps follow the crop.
            if clip.isImage { return reader.photo(raw, key: clip.media.file, file: scene.folder.appendingPathComponent((clip.original ?? clip.media).file)).changed { Self.shaped($0, clip, fit) } }
            return reader.video(backdrop, key: moment) { person.people(in: $0) }
        }
        i = ColorEngine.look(i, clip.look, clip.lookAmount, time: t)
        if clip.mask.shape != .none { i = masked(i, clip.mask, box) }

        let tr = clip.transform(at: t), pose = Animations.pose(clip, at: t, duration: duration)
        if pose.blur > 0.01 { i = i.apply("CIGaussianBlur", ["inputRadius": pose.blur * min(size.width, size.height) * 0.06 * d]) }
        i = i.moved(-box.midX, -box.midY).transformed(by: CGAffineTransform(scaleX: 1 / d, y: 1 / d).concatenating(Self.matrix(tr, pose, size)), highQualityDownsample: tr.scale * pose.scale / d < 0.5)
            .opacity(tr.opacity * pose.opacity)
        return (i, backdrop)
    }

    /// How finely a clip is worked on, where 1 is its size on the canvas before it is moved. The same all along a zoom, so nothing in the picture flickers.
    static func detail(_ clip: Clip, _ raw: CGSize, _ fit: CGSize, fine: Bool) -> Double {
        let most = clip.keyframes.map(\.value.scale).max() ?? clip.transform.scale
        // Smaller than the canvas: less to work out, but enough left to find faces and people in.
        if most < 1 { return min(max(most, 640 / min(fit.width, fit.height)), 1) }
        guard fine, most > 1.02 else { return 1 }
        let has = ((clip.turns ?? 0) % 2 == 0 ? raw.width : raw.height) * clip.crop[2] / fit.width, room = (14_000_000 / (fit.width * fit.height)).squareRoot()
        return max(min(most, has, room), 1)
    }

    /// Turned, straightened, cropped, sized to the canvas and flipped, in that order.
    static func shaped(_ source: CIImage, _ clip: Clip, _ fit: CGSize) -> CIImage {
        let e = source.extent, m = mapping(clip, e.size, fit), box = CGRect(origin: .zero, size: fit)
        return source.moved(-e.minX, -e.minY).transformed(by: m, highQualityDownsample: hypot(m.a, m.b) < 0.5).cropped(to: box)
    }

    /// Where a point of the source, in its own pixels from the bottom left, lands in the clip's box of size `fit`.
    static func mapping(_ clip: Clip, _ source: CGSize, _ fit: CGSize) -> CGAffineTransform {
        let turns = ((clip.turns ?? 0) % 4 + 4) % 4, w = turns % 2 == 0 ? source.width : source.height, h = turns % 2 == 0 ? source.height : source.width
        var m = CGAffineTransform(translationX: -source.width / 2, y: -source.height / 2).concatenating(CGAffineTransform(rotationAngle: -Double(turns) * .pi / 2))
        if let a = clip.straighten, abs(a) > 0.01 {
            let r = abs(a) * .pi / 180, long = max(w / h, h / w), k = cos(r) + long * sin(r)
            m = m.concatenating(CGAffineTransform(rotationAngle: -a * .pi / 180)).concatenating(CGAffineTransform(scaleX: k, y: k))
        }
        // From the middle of the whole picture to the bottom left of the part that is kept.
        let c = clip.crop
        m = m.concatenating(CGAffineTransform(translationX: w / 2 - w * c[0], y: h / 2 - h * (1 - c[1] - c[3])))
            .concatenating(CGAffineTransform(scaleX: fit.width / max(w * c[2], 1), y: fit.height / max(h * c[3], 1)))
        if clip.flipH { m = m.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: fit.width, ty: 0)) }
        if clip.flipV { m = m.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: fit.height)) }
        return m
    }

    /// From the middle of an item to its place on the canvas.
    static func matrix(_ t: Transform2D, _ p: Pose, _ size: CGSize) -> CGAffineTransform {
        let s = t.scale * p.scale
        return CGAffineTransform(translationX: size.width * (0.5 + t.x + p.dx), y: size.height * (0.5 - t.y - p.dy))
            .rotated(by: -(t.rotation + p.rotation) * .pi / 180).scaledBy(x: s, y: s)
    }

    private func text(_ item: TextItem, local t: Double, size: CGSize) -> CIImage? {
        let tr = item.transform(at: t), pose = Animations.pose(item, at: t, duration: item.duration)
        guard var i = TextRenderer.image(item, canvas: size, at: t, reveal: pose.reveal, detail: tr.scale) else { return nil }
        if pose.blur > 0.01 { i = i.apply("CIGaussianBlur", ["inputRadius": pose.blur * size.height * 0.02]) }
        return i.transformed(by: Self.matrix(tr, pose, size)).opacity(tr.opacity * pose.opacity)
    }

    private func masked(_ i: CIImage, _ m: MaskSettings, _ box: CGRect) -> CIImage {
        let key = "\(m)|\(Int(box.width))x\(Int(box.height))" as NSString
        var mask: CIImage
        if let hit = Self.masks.object(forKey: key) { mask = hit } else {
            let k = min(1, 768 / max(box.width, box.height)), w = max(box.width * k, 2), h = max(box.height * k, 2)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let cg = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { r in
                let c = r.cgContext
                c.setFillColor(CGColor(gray: m.inverted ? 1 : 0, alpha: 1))
                c.fill(CGRect(x: 0, y: 0, width: w, height: h))
                c.setFillColor(CGColor(gray: m.inverted ? 0 : 1, alpha: 1))
                c.translateBy(x: w * (0.5 + m.x), y: h * (0.5 + m.y))
                c.rotate(by: m.rotation * .pi / 180)
                let s = min(w, h) * m.size, sw = s * m.stretch, far = (w + h) * 2
                switch m.shape {
                case .none: break
                case .linear: c.fill(CGRect(x: -far, y: 0, width: far * 2, height: far))
                case .mirror: c.fill(CGRect(x: -far, y: -s / 2, width: far * 2, height: s))
                case .circle: c.fillEllipse(in: CGRect(x: -sw / 2, y: -s / 2, width: sw, height: s))
                case .rectangle: c.addPath(UIBezierPath(roundedRect: CGRect(x: -sw / 2, y: -s / 2, width: sw, height: s), cornerRadius: s * 0.04).cgPath); c.fillPath()
                case .heart, .star: c.scaleBy(x: sw, y: s); c.addPath(Self.shape(m.shape)); c.fillPath()
                }
            }.cgImage!
            mask = CIImage(cgImage: cg)
            if m.feather > 0.005 { mask = mask.bounded("CIGaussianBlur", ["inputRadius": m.feather * min(w, h) * 0.35]) }
            mask = mask.transformed(by: .init(scaleX: box.width / w, y: box.height / h))
            Self.masks.countLimit = 24
            Self.masks.setObject(mask, forKey: key)
        }
        return i.apply("CIBlendWithMask", ["inputBackgroundImage": CIImage.empty(), "inputMaskImage": mask])
    }

    /// Unit shapes centred on the origin, y-down.
    static func shape(_ s: MaskShape) -> CGPath {
        let p = CGMutablePath()
        if s == .heart {
            p.move(to: CGPoint(x: 0, y: 0.48))
            p.addCurve(to: CGPoint(x: 0, y: -0.22), control1: CGPoint(x: -0.85, y: -0.08), control2: CGPoint(x: -0.32, y: -0.72))
            p.addCurve(to: CGPoint(x: 0, y: 0.48), control1: CGPoint(x: 0.32, y: -0.72), control2: CGPoint(x: 0.85, y: -0.08))
        } else {
            for n in 0..<10 {
                let a = Double(n) * .pi / 5 - .pi / 2, r = n % 2 == 0 ? 0.5 : 0.21
                let q = CGPoint(x: cos(a) * r, y: sin(a) * r)
                if n == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
        }
        p.closeSubpath()
        return p
    }
}

/// Removes everything but people, on device.
nonisolated final class PersonCutout: @unchecked Sendable {
    private let lock = NSLock()
    /// The quick one keeps up with the player. The careful one finds single hairs, for finished videos and pictures.
    private let video = PersonCutout.request(.balanced)
    private let careful = PersonCutout.request(.accurate)
    private static func request(_ level: VNGeneratePersonSegmentationRequest.QualityLevel) -> VNGeneratePersonSegmentationRequest {
        let r = VNGeneratePersonSegmentationRequest()
        r.qualityLevel = level
        r.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return r
    }
    private let sequence = VNSequenceRequestHandler()
    private let stills = NSCache<NSString, CIImage>()

    func cut(_ image: CIImage, still key: String?, object: Bool = false, fine: Bool = false) -> CIImage {
        var mask: CIImage, rim: CIImage?
        if let key, let hit = stills.object(forKey: key as NSString) { mask = hit; rim = stills.object(forKey: "rim\(key)" as NSString) } else {
            guard let m = key == nil && !object ? person(image, fine: fine) : (subject(image) ?? person(image, fine: fine)) else { return image }
            mask = m
            if let key {
                if let good = finished(m, image) { (mask, rim) = good }
                let cost = Int(image.extent.width * image.extent.height)
                stills.totalCostLimit = 250_000_000
                stills.setObject(mask, forKey: key as NSString, cost: cost)
                if let rim { stills.setObject(rim, forKey: "rim\(key)" as NSString, cost: cost * 4) }
            }
        }
        // The rim was worked out once from the photo itself, so it also fits after retouching, which stays away from the edge.
        return (rim?.composited(over: image) ?? image).apply("CIBlendWithMask", ["inputBackgroundImage": CIImage.empty(), "inputMaskImage": mask])
    }

    /// A photo stands still, so its edge can be worked out carefully: see `EdgeFinish`.
    private func finished(_ mask: CIImage, _ photo: CIImage) -> (CIImage, CIImage?)? {
        let e = photo.extent.integral, raw = CGColorSpaceCreateDeviceGray()
        guard let i = SceneRenderer.side.createCGImage(photo.clampedToExtent(), from: e, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return nil }
        var level = [UInt8](repeating: 0, count: i.width * i.height)
        SceneRenderer.side.render(mask.clampedToExtent(), toBitmap: &level, rowBytes: i.width, bounds: e, format: .R8, colorSpace: nil)
        guard let p = CGDataProvider(data: Data(level) as CFData),
              let first = CGImage(width: i.width, height: i.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: i.width, space: raw, bitmapInfo: [], provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let good = EdgeFinish.mask(first, photo: i) else { return nil }
        // Mask values are amounts, not colours, so they are left as they are.
        return (CIImage(cgImage: good, options: [.colorSpace: NSNull()]).moved(e.minX, e.minY), EdgeFinish.rim(good, photo: i).map { CIImage(cgImage: $0).moved(e.minX, e.minY) })
    }

    /// Where people are, as `BodyMap` describes it. Nil when that can't be worked out.
    func map(_ picture: CIImage, still key: String?) -> CIImage? {
        if let key, let hit = stills.object(forKey: "map\(key)" as NSString) { return hit }
        guard let map = matte(picture, still: key).map({ BodyMap.make($0, picture.extent) }) else { return nil }
        if let key { stills.setObject(map, forKey: "map\(key)" as NSString) }
        return map
    }

    /// White where people are, or in a photo whatever stands out.
    func matte(_ picture: CIImage, still key: String?) -> CIImage? {
        if let key, let hit = stills.object(forKey: "matte\(key)" as NSString) { return hit }
        let e = picture.extent
        guard let copy = Self.small(picture, side: key == nil ? 512 : 1024), let mask = key == nil ? person(copy) : subject(copy) ?? person(copy) else { return nil }
        let full = mask.transformed(by: .init(scaleX: e.width / copy.extent.width, y: e.height / copy.extent.height)).moved(e.minX, e.minY)
        if let key { stills.setObject(full, forKey: "matte\(key)" as NSString) }
        return full
    }
    func people(in frame: CIImage) -> CIImage? { matte(frame, still: nil) }

    /// Vision would draw the whole picture again by itself, so it gets a small copy.
    static func small(_ picture: CIImage, side: Double) -> CIImage? {
        let e = picture.extent, k = min(1, side / max(e.width, e.height, 1)), w = max(Int(e.width * k), 16), h = max(Int(e.height * k), 16)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &made)
        guard let small = made else { return nil }
        SceneRenderer.side.render(picture.moved(-e.minX, -e.minY).transformed(by: .init(scaleX: Double(w) / e.width, y: Double(h) / e.height)), to: small)
        return CIImage(cvPixelBuffer: small)
    }

    /// Decides once per clip what to keep, so preview and export always agree.
    /// False is a person, true is another object, nil means nothing stands out.
    static func find(in frames: [CGImage]) async -> Bool? {
        await Task.detached {
            let cutter = PersonCutout(), images = frames.map { CIImage(cgImage: $0) }
            if images.contains(where: { cutter.shows($0) }) { return false }
            return images.contains { cutter.subject($0) != nil } ? true : nil
        }.value
    }

    /// Whether a person covers a visible part of the picture.
    private func shows(_ image: CIImage) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard (try? sequence.perform([video], on: image)) != nil, let b = video.results?.first?.pixelBuffer else { return false }
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return false }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
        var seen = 0
        for y in 0..<h { for x in 0..<w where base[y * row + x] > 160 { seen += 1 } }
        return Double(seen) > Double(w * h) * 0.01
    }

    private func fit(_ buffer: CVPixelBuffer, to e: CGRect) -> CIImage {
        let m = CIImage(cvPixelBuffer: buffer)
        return m.transformed(by: .init(scaleX: e.width / m.extent.width, y: e.height / m.extent.height)).moved(e.minX, e.minY)
    }

    private func person(_ image: CIImage, fine: Bool = false) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        let ask = fine ? careful : video
        guard (try? sequence.perform([ask], on: image)) != nil, let r = ask.results?.first else { return nil }
        return fit(r.pixelBuffer, to: image.extent)
    }

    /// Any foreground subject, for still images.
    private func subject(_ image: CIImage) -> CIImage? {
        let request = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(ciImage: image)
        guard (try? handler.perform([request])) != nil, let r = request.results?.first, !r.allInstances.isEmpty,
              let mask = try? r.generateScaledMaskForImage(forInstances: r.allInstances, from: handler) else { return nil }
        return fit(mask, to: image.extent)
    }
}

nonisolated final class SceneInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let scene: RenderScene

    init(range: CMTimeRange, tracks: [CMPersistentTrackID], scene: RenderScene) {
        timeRange = range
        requiredSourceTrackIDs = tracks.map { NSNumber(value: $0) }
        self.scene = scene
    }
}

/// Draws the frames of a project for the player and for picking out single frames.
nonisolated final class SceneCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let queue = DispatchQueue(label: "scene.compositor", qos: .userInteractive), finishing = DispatchQueue(label: "scene.finish", qos: .userInteractive)
    /// Frames on their way at the same time: while the graphics chip draws one, the next is made ready.
    private let slots = DispatchSemaphore(value: 3)
    private let renderer = SceneRenderer()
    private let lock = NSLock()
    private var generation = 0

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_32BGRA], kCVPixelBufferMetalCompatibilityKey as String: true]
    }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        let started = lock.withLock { generation }
        queue.async { [self] in
            autoreleasepool {
                guard lock.withLock({ generation }) == started else { return request.finishCancelledRequest() }
                guard let i = request.videoCompositionInstruction as? SceneInstruction, let out = request.renderContext.newPixelBuffer() else {
                    return request.finish(with: NSError(domain: "SceneCompositor", code: 1))
                }
                let image = renderer.render(i.scene, at: request.compositionTime.seconds, size: request.renderContext.size) { id in
                    request.sourceFrame(byTrackID: id).map { CIImage(cvPixelBuffer: $0) }
                }
                let target = CIRenderDestination(pixelBuffer: out)
                target.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
                slots.wait()
                do {
                    let task = try SceneRenderer.context.startTask(toRender: image, from: CGRect(origin: .zero, size: request.renderContext.size), to: target, at: .zero)
                    // The picture is handed over once the graphics chip is done: a buffer that leaves early shows up as a black or torn frame.
                    finishing.async { [self] in
                        defer { slots.signal() }
                        do { _ = try task.waitUntilCompleted(); request.finish(withComposedVideoFrame: out) } catch { request.finish(with: error) }
                    }
                } catch { slots.signal(); request.finish(with: error) }
            }
        }
    }

    func cancelAllPendingVideoCompositionRequests() { lock.withLock { generation += 1 } }
}
