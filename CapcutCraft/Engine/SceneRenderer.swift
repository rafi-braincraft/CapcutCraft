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

    init(project: Project, tracks: [UUID: CMPersistentTrackID] = [:], folder: URL) {
        self.project = project
        self.placed = project.placed
        self.tracks = tracks
        self.folder = folder
    }
}

nonisolated final class SceneRenderer: @unchecked Sendable {
    typealias FrameSource = (CMPersistentTrackID) -> CIImage?

    static let context: CIContext = {
        let options: [CIContextOption: Any] = [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, .cacheIntermediates: false, .priorityRequestLow: false]
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return CIContext(options: options) }
        return CIContext(mtlCommandQueue: queue, options: options)
    }()

    nonisolated(unsafe) private static let stills = NSCache<NSString, CIImage>()
    nonisolated(unsafe) private static let masks = NSCache<NSString, CIImage>()
    private let person = PersonCutout()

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
        func people(_ picture: CIImage) -> CIImage? {
            if found == nil { found = .some(person.map(picture, still: project.isPhoto ? Self.arrangement(project, size) : nil)) }
            return found ?? nil
        }
        for f in project.effects.sorted(by: { $0.lane < $1.lane }) where t >= f.start && t < f.end {
            switch f.kind {
            case .effect: canvas = Effects.apply(f.name, to: canvas, time: project.isPhoto ? Effects.bestMoment : t - f.start, amount: f.amount, length: f.duration, tuning: f.tuning, body: people)
            case .look: canvas = ColorEngine.look(canvas, f.name, f.amount)
            case .adjust: canvas = ColorEngine.adjust(canvas, f.adjust, time: t)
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
        "\(size)" + (p.clips + p.overlays).map { "|\($0.media.file)\($0.crop)\($0.transform)\($0.fill)\($0.flipH)\($0.flipV)\($0.cutout)\($0.mask)" }.joined()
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
        let w = max(clip.media.width * clip.crop[2], 1), h = max(clip.media.height * clip.crop[3], 1)
        let k = clip.fill ? max(size.width / w, size.height / h) : min(size.width / w, size.height / h)
        return CGSize(width: w * k, height: h * k)
    }

    private func source(_ clip: Clip, scene: RenderScene, frame: FrameSource) -> CIImage? {
        if clip.isImage { return Self.still(clip.media.file, in: scene.folder) }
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
        guard var i = source(clip, scene: scene, frame: frame) else { return (nil, nil) }
        let e = i.extent
        if clip.crop != [0, 0, 1, 1] {
            i = i.cropped(to: CGRect(x: e.minX + e.width * clip.crop[0], y: e.minY + e.height * (1 - clip.crop[1] - clip.crop[3]),
                                     width: e.width * clip.crop[2], height: e.height * clip.crop[3]))
        }
        i = i.moved(-i.extent.minX, -i.extent.minY)
        // Scale first so every later pass works on canvas-sized pixels.
        let fit = Self.fitSize(clip, in: size), k = max(fit.width / max(i.extent.width, 1), 0.0001)
        let box = CGRect(origin: .zero, size: fit)
        i = i.transformed(by: CGAffineTransform(scaleX: k, y: fit.height / max(i.extent.height, 1)), highQualityDownsample: k < 0.5).cropped(to: box)
        if clip.flipH || clip.flipV { i = i.turned(sx: clip.flipH ? -1 : 1, sy: clip.flipV ? -1 : 1, about: box.mid) }
        if let key = clip.chroma { i = ColorEngine.chroma(i, key) }
        let backdrop = i
        if clip.cutout { i = person.cut(i, still: clip.isImage ? "\(clip.media.file)\(clip.crop)\(fit)\(clip.flipH)\(clip.flipV)" : nil, object: clip.cutoutObject == true) }
        i = ColorEngine.adjust(i, clip.adjust, time: t)
        i = ColorEngine.look(i, clip.look, clip.lookAmount)
        if clip.mask.shape != .none { i = masked(i, clip.mask, box) }

        let tr = clip.transform(at: t), pose = Animations.pose(clip, at: t, duration: duration)
        if pose.blur > 0.01 { i = i.apply("CIGaussianBlur", ["inputRadius": pose.blur * min(size.width, size.height) * 0.06]) }
        i = i.moved(-box.midX, -box.midY).transformed(by: matrix(tr, pose, size)).opacity(tr.opacity * pose.opacity)
        return (i, backdrop)
    }

    private func matrix(_ t: Transform2D, _ p: Pose, _ size: CGSize) -> CGAffineTransform {
        let s = t.scale * p.scale
        return CGAffineTransform(translationX: size.width * (0.5 + t.x + p.dx), y: size.height * (0.5 - t.y - p.dy))
            .rotated(by: -(t.rotation + p.rotation) * .pi / 180).scaledBy(x: s, y: s)
    }

    private func text(_ item: TextItem, local t: Double, size: CGSize) -> CIImage? {
        let tr = item.transform(at: t), pose = Animations.pose(item, at: t, duration: item.duration)
        guard var i = TextRenderer.image(item, canvas: size, at: t, reveal: pose.reveal, detail: tr.scale) else { return nil }
        if pose.blur > 0.01 { i = i.apply("CIGaussianBlur", ["inputRadius": pose.blur * size.height * 0.02]) }
        return i.transformed(by: matrix(tr, pose, size)).opacity(tr.opacity * pose.opacity)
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
    private let video: VNGeneratePersonSegmentationRequest = {
        let r = VNGeneratePersonSegmentationRequest()
        r.qualityLevel = .balanced
        r.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return r
    }()
    private let sequence = VNSequenceRequestHandler()
    private let stills = NSCache<NSString, CIImage>()

    func cut(_ image: CIImage, still key: String?, object: Bool = false) -> CIImage {
        let mask: CIImage
        if let key, let hit = stills.object(forKey: key as NSString) { mask = hit } else {
            guard let m = key == nil && !object ? person(image) : (subject(image) ?? person(image)) else { return image }
            mask = m
            if let key { stills.setObject(m, forKey: key as NSString) }
        }
        return image.apply("CIBlendWithMask", ["inputBackgroundImage": CIImage.empty(), "inputMaskImage": mask])
    }

    /// Where people are, as `BodyMap` describes it. Nil when that can't be worked out.
    func map(_ picture: CIImage, still key: String?) -> CIImage? {
        if let key, let hit = stills.object(forKey: "map\(key)" as NSString) { return hit }
        // Vision would draw the whole picture again by itself, so it gets a small copy.
        let e = picture.extent, k = min(1, 512 / max(e.width, e.height, 1)), w = max(Int(e.width * k), 16), h = max(Int(e.height * k), 16)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &made)
        guard let small = made else { return nil }
        SceneRenderer.context.render(picture.moved(-e.minX, -e.minY).transformed(by: .init(scaleX: Double(w) / e.width, y: Double(h) / e.height)), to: small)
        let copy = CIImage(cvPixelBuffer: small)
        guard let mask = key == nil ? person(copy) : subject(copy) ?? person(copy) else { return nil }
        let map = BodyMap.make(mask.transformed(by: .init(scaleX: e.width / Double(w), y: e.height / Double(h))).moved(e.minX, e.minY), e)
        if let key { stills.setObject(map, forKey: "map\(key)" as NSString) }
        return map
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

    private func person(_ image: CIImage) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        guard (try? sequence.perform([video], on: image)) != nil, let r = video.results?.first else { return nil }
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

nonisolated final class SceneCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let queue = DispatchQueue(label: "scene.compositor", qos: .userInteractive)
    private let renderer = SceneRenderer()
    private let lock = NSLock()
    private var generation = 0

    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_32BGRA],
        kCVPixelBufferMetalCompatibilityKey as String: true]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferMetalCompatibilityKey as String: true]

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
                // Wait for the GPU: a buffer handed over early shows up as a black or torn frame.
                let target = CIRenderDestination(pixelBuffer: out)
                target.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
                do {
                    _ = try SceneRenderer.context.startTask(toRender: image, from: CGRect(origin: .zero, size: request.renderContext.size), to: target, at: .zero).waitUntilCompleted()
                    request.finish(withComposedVideoFrame: out)
                } catch { request.finish(with: error) }
            }
        }
    }

    func cancelAllPendingVideoCompositionRequests() { lock.withLock { generation += 1 } }
}
