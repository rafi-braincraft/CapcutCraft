import AVFoundation
import CoreImage
import os

/// Hands out the decoded pictures of every video track, one moment after the other.
nonisolated final class FrameFeed {
    private final class Lane {
        let reader: AVAssetReader, output: AVAssetReaderTrackOutput
        var now: CVPixelBuffer?
        private var next: (at: CMTime, picture: CVPixelBuffer)?, ended = false

        init(_ track: AVAssetTrack, of asset: AVAsset, deep: Bool, from start: CMTime, until end: CMTime) throws {
            reader = try AVAssetReader(asset: asset)
            reader.timeRange = CMTimeRange(start: start, end: end)
            // The same colours whatever the camera recorded: wide and HDR footage is converted, as it is for the preview.
            output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: deep ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferMetalCompatibilityKey as String: true,
                AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]])
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { throw EngineError("Couldn't read the project.") }
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? EngineError("Couldn't read the project.") }
        }

        /// The latest picture that has begun by `t`. The first one after a cut begins exactly at the cut.
        func advance(to t: CMTime) throws {
            while !ended {
                if next == nil {
                    guard let s = output.copyNextSampleBuffer() else {
                        ended = true
                        if reader.status == .failed { throw reader.error ?? EngineError("Couldn't read the project.") }
                        return
                    }
                    guard let p = CMSampleBufferGetImageBuffer(s) else { continue }
                    next = (s.presentationTimeStamp, p)
                }
                guard let n = next, n.at <= t else { return }
                now = n.picture
                next = nil
            }
        }
    }
    /// Whether any of the footage has more than eight bits a colour.
    static func deep(_ formats: [CMFormatDescription]) -> Bool {
        formats.contains {
            if let bits = CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int { return bits > 8 }
            return [kCMVideoCodecType_AppleProRes422, kCMVideoCodecType_AppleProRes422HQ, kCMVideoCodecType_AppleProRes422LT, kCMVideoCodecType_AppleProRes422Proxy, kCMVideoCodecType_AppleProRes4444, kCMVideoCodecType_AppleProRes4444XQ].contains(CMFormatDescriptionGetMediaSubType($0))
        }
    }
    private var lanes: [CMPersistentTrackID: Lane] = [:]

    init(_ built: BuiltTimeline, from start: CMTime = .zero, until end: CMTime? = nil) throws {
        for id in Set(built.tracks.values) {
            guard let track = built.composition.track(withTrackID: id) else { continue }
            lanes[id] = try Lane(track, of: built.composition, deep: built.deep.contains(id), from: start, until: end ?? cm(built.duration))
        }
    }

    func pictures(at t: CMTime) throws -> [CMPersistentTrackID: CVPixelBuffer] {
        try lanes.mapValues { try $0.advance(to: t); return $0.now }.compactMapValues { $0 }
    }
    func stop() { for l in lanes.values { l.reader.cancelReading() } }
}

/// Draws a project and gives the pictures to the encoder. Working a picture out, handing it to the graphics processor and encoding it all happen
/// at the same time, on different pictures. Every step still takes the pictures in their order, which finding people in them relies on.
nonisolated final class FramePress: @unchecked Sendable {
    /// Pictures on their way at once. Large ones take a lot of memory, so there are fewer of them.
    static func lanes(_ size: CGSize) -> Int { size.width * size.height > 2600 * 1500 ? 2 : 3 }

    /// The encoder took no picture for so long that it never will.
    struct Stuck: LocalizedError { var errorDescription: String? { "The video couldn't be finished. Close other apps and try again." } }
    /// How many seconds it may take to accept the next picture. Usually it is a few thousandths of one.
    #if DEBUG
    nonisolated(unsafe) static var patience = 30.0
    /// Makes the encoder look stuck once, from this picture on, for a test.
    static let jam = OSAllocatedUnfairLock<Int64?>(initialState: nil)
    #else
    static let patience = 30.0
    #endif

    private let built: BuiltTimeline, scene: RenderScene, size: CGSize, fps: Int
    private let writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let trouble = OSAllocatedUnfairLock<Error?>(uncheckedState: nil)

    init(_ built: BuiltTimeline, _ project: Project, size: CGSize, fps: Int, format: OSType, writer: AVAssetWriter, input: AVAssetWriterInput) {
        self.built = built; self.size = size; self.fps = fps; self.writer = writer; self.input = input
        var scene = RenderScene(project: project, tracks: built.tracks, folder: built.folder)
        scene.fine = true
        self.scene = scene
        // The encoder's own format, so no picture has to be converted.
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: Self.buffers(size, format))
    }

    static func buffers(_ size: CGSize, _ format: OSType) -> [String: Any] {
        [kCVPixelBufferPixelFormatTypeKey as String: format, kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
         kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
    }

    /// An empty picture that says what its colours mean.
    static func blank(_ pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let made else { return nil }
        for (k, v) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2), (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2), (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)] {
            CVBufferSetAttachment(made, k, v, .shouldPropagate)
        }
        return made
    }

    static func draw(_ image: CIImage, to out: CVPixelBuffer, _ size: CGSize) throws -> CIRenderTask {
        let target = CIRenderDestination(pixelBuffer: out)
        target.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        return try SceneRenderer.context.startTask(toRender: image, from: CGRect(origin: .zero, size: size), to: target, at: .zero)
    }

    /// Call after the writer's session has started. Marks the input as finished at the end, unless something got stuck.
    func run(stopped: @escaping @Sendable () -> Bool, progress: @escaping @Sendable (Double) -> Void) async throws {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let end = Once(), watchdog = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "export.watch")), last = OSAllocatedUnfairLock(initialState: ContinuousClock.now)
            DispatchQueue(label: "export.draw", qos: .userInitiated).async { [self] in
                do { try work(stopped) { p in last.withLock { $0 = .now }; progress(p) } } catch { trouble.withLockUnchecked { $0 = $0 ?? error } }
                guard end.take() else { return }
                watchdog.cancel()
                if writer.status == .writing { input.markAsFinished() }
                done.resume()
            }
            // Reading, drawing and encoding are calls into the system. If one of them never returns, its thread is left behind.
            watchdog.schedule(deadline: .now() + 1, repeating: 1)
            watchdog.setEventHandler { [self] in
                guard last.withLock({ $0 }).duration(to: .now) > .seconds(Self.patience + 5), end.take() else { return }
                watchdog.cancel()
                trouble.withLockUnchecked { $0 = $0 ?? Stuck() }
                done.resume()
            }
            watchdog.resume()
        }
        if let e = trouble.withLockUnchecked({ $0 }) { throw e }
    }

    private func work(_ stopped: @escaping @Sendable () -> Bool, _ progress: @escaping @Sendable (Double) -> Void) throws {
        let count = max(Int((built.duration * Double(fps)).rounded(.up)), 1), together = Self.lanes(size)
        let feed = try FrameFeed(built), renderer = SceneRenderer(), slots = DispatchSemaphore(value: together)
        let starting = DispatchQueue(label: "export.start", qos: .userInitiated), finishing = DispatchQueue(label: "export.finish", qos: .userInitiated)
        defer {
            // Nothing may still be drawing into a picture when this returns.
            for _ in 0..<together { slots.wait() }
            for _ in 0..<together { slots.signal() }
            feed.stop()
        }
        for n in 0..<count {
            let t = CMTime(value: Int64(n), timescale: Int32(fps))
            guard !stopped(), trouble.withLockUnchecked({ $0 == nil }) else { return }
            try autoreleasepool {
                nonisolated(unsafe) let pictures = try feed.pictures(at: t)
                let image = renderer.render(scene, at: t.seconds, size: size) { id in pictures[id].map { CIImage(cvPixelBuffer: $0) } }
                slots.wait()
                starting.async { [self] in
                    autoreleasepool {
                        do {
                            nonisolated(unsafe) let picture = try blank(), task = try Self.draw(image, to: picture, size)
                            finishing.async { [self] in
                                defer { slots.signal() }
                                withExtendedLifetime(pictures) {
                                    do {
                                        _ = try task.waitUntilCompleted()
                                        try hand(picture, t, stopped)
                                        progress(min(Double(n + 1) / Double(count), 1))
                                    } catch { trouble.withLockUnchecked { $0 = $0 ?? error } }
                                }
                            }
                        } catch { trouble.withLockUnchecked { $0 = $0 ?? error }; slots.signal() }
                    }
                }
            }
        }
    }

    #if DEBUG
    private static func jammed(at t: CMTime) -> Bool { jam.withLock { $0.map { t.value >= $0 } ?? false } }
    #else
    private static func jammed(at t: CMTime) -> Bool { false }
    #endif

    private func blank() throws -> CVPixelBuffer {
        guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? EngineError("Couldn't start writing the video.") }
        guard let made = Self.blank(pool) else { throw EngineError("There isn't enough memory for this size. Try a smaller one.") }
        return made
    }

    /// Waits until the encoder takes another picture. One that failed never would, so that is looked at too.
    private func hand(_ p: CVPixelBuffer, _ t: CMTime, _ stopped: () -> Bool) throws {
        let began = ContinuousClock.now
        while !input.isReadyForMoreMediaData || Self.jammed(at: t) {
            guard writer.status == .writing else { throw writer.error ?? EngineError("Couldn't finish the video.") }
            if stopped() { return }
            if began.duration(to: .now) > .seconds(Self.patience) { throw Stuck() }
            usleep(400)
        }
        guard writer.status == .writing, adaptor.append(p, withPresentationTime: t) else { throw writer.error ?? EngineError("Couldn't finish the video.") }
    }
}
