import AVFoundation
import CoreImage
import ImageIO
import os
import UIKit
import UniformTypeIdentifiers

/// For work that several threads may end: only the first one may.
nonisolated final class Once: Sendable {
    private let taken = OSAllocatedUnfairLock(initialState: false)
    var isTaken: Bool { taken.withLock { $0 } }
    func take() -> Bool { taken.withLock { was in defer { was = true }; return !was } }
}

nonisolated final class Exporter: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    /// Everyone at work looks at this before the next picture or piece of sound. The reader itself must not be stopped from here:
    /// if another thread is just reading from it, that thread would wait forever.
    func cancel() { lock.withLock { stopped = true } }
    #if DEBUG
    /// Off to compare with pictures that Apple's own reader puts together one by one.
    nonisolated(unsafe) static var press = true
    #else
    static let press = true
    #endif
    private var isStopped: Bool { lock.withLock { stopped } }

    /// iOS takes the graphics chip and the encoder away when the app leaves the screen. A file made across that moment
    /// is broken or has blank frames, so the work starts over once the app is back. An encoder that got stuck gets a second chance too.
    /// `progress` then returns to zero.
    private func untilWhole(_ progress: @escaping @Sendable (Double) -> Void, _ make: () async throws -> URL) async throws -> URL {
        var made: Result<URL, Error> = .failure(CancellationError()), wasStuck = false
        for _ in 0..<20 {
            let left = OSAllocatedUnfairLock(initialState: false)
            let watch = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in left.withLock { $0 = true } }
            defer { NotificationCenter.default.removeObserver(watch) }
            do { made = .success(try await make()) } catch { made = .failure(error) }
            if isStopped { break }
            var away = left.withLock { $0 }
            if case .failure(let e as NSError) = made, e.domain == AVFoundationErrorDomain, e.code == AVError.Code.operationInterrupted.rawValue { away = true }
            if case .failure(let e) = made, e is FramePress.Stuck, !wasStuck { wasStuck = true; away = true }
            guard away else { break }
            if case .success(let u) = made { try? FileManager.default.removeItem(at: u) }
            progress(0)
            while await UIApplication.shared.applicationState != .active, !isStopped { try await Task.sleep(for: .milliseconds(200)) }
        }
        if isStopped { throw CancellationError() }
        return try made.get()
    }

    /// `gauge` is what was found out about the project before, if there was time.
    @concurrent func video(_ project: Project, folder: URL, settings: ExportSettings, gauge: Gauge? = nil, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await untilWhole(progress) { try await writeVideo(project, folder: folder, settings: settings, gauge: gauge, progress: progress) }
    }

    @concurrent func gif(_ project: Project, folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await untilWhole(progress) { try await writeGIF(project, folder: folder, progress: progress) }
    }

    private func writeVideo(_ project: Project, folder: URL, settings: ExportSettings, gauge: Gauge?, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let built = try await TimelineBuilder.build(project, folder: folder)
        var gauge = try gauge ?? Gauge.read(built, project, settings) { isStopped }
        let size = project.size(short: Double(settings.shortSide)), tracks = built.composition.tracks(withMediaType: .audio)
        let reader = try AVAssetReader(asset: built.composition)
        reader.timeRange = CMTimeRange(start: .zero, duration: cm(built.duration))

        let url = URL.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString.prefix(8)).mp4")
        var whole = false
        defer { if !whole { try? FileManager.default.removeItem(at: url) } }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        func format() -> [String: Any] {
            [AVVideoCodecKey: settings.hevc ? AVVideoCodecType.hevc : .h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
             AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
             AVVideoCompressionPropertiesKey: settings.compression(size, gauge)]
        }
        // An input made from settings the phone doesn't know would stop the app.
        if !writer.canApply(outputSettings: format(), forMediaType: .video) { gauge = Gauge(rate: gauge.rate) }
        let picture = AVAssetWriterInput(mediaType: .video, outputSettings: format())
        picture.expectsMediaDataInRealTime = false
        writer.add(picture)

        var pairs: [(AVAssetReaderOutput, AVAssetWriterInput)] = []
        let press = Exporter.press ? FramePress(built, project, size: size, fps: settings.fps, format: gauge.format, writer: writer, input: picture) : nil
        if press == nil {
            let frames = AVAssetReaderVideoCompositionOutput(videoTracks: built.composition.tracks(withMediaType: .video),
                                                             videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
            frames.videoComposition = built.videoComposition(project, size: size, fps: settings.fps, fine: true)
            frames.alwaysCopiesSampleData = false
            reader.add(frames)
            pairs.append((frames, picture))
        }
        if !tracks.isEmpty {
            let mixed = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
            mixed.audioMix = built.audioMix(project)
            mixed.audioTimePitchAlgorithm = .spectral
            reader.add(mixed)
            let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000])
            sound.expectsMediaDataInRealTime = false
            writer.add(sound)
            pairs.append((mixed, sound))
        }
        guard pairs.isEmpty || reader.startReading() else { throw reader.error ?? EngineError("Couldn't read the project.") }
        guard writer.startWriting() else { throw writer.error ?? EngineError("Couldn't start writing the video.") }
        writer.startSession(atSourceTime: .zero)

        let total = built.duration, trouble = OSAllocatedUnfairLock<Error?>(uncheckedState: nil)
        await withTaskGroup(of: Void.self) { group in
            if let press { group.addTask { do { try await press.run(stopped: { self.isStopped }, progress: progress) } catch { trouble.withLockUnchecked { $0 = error } } } }
            for (n, pair) in pairs.enumerated() {
                nonisolated(unsafe) let output = pair.0, input = pair.1
                group.addTask {
                    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                        let queue = DispatchQueue(label: "export.\(n)", qos: .userInitiated), watchdog = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "export.watch.\(n)")), end = Once()
                        // When the piece being read was asked for, and when the export was stopped.
                        let asked = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
                        nonisolated(unsafe) var halted: ContinuousClock.Instant?
                        let finish = { (whole: Bool) in
                            guard end.take() else { return }
                            watchdog.cancel()
                            if whole, writer.status == .writing { input.markAsFinished() }
                            done.resume()
                        }
                        // A writer that fails can stop asking for more, and a reader can stay silent. Neither may leave this waiting forever.
                        watchdog.schedule(deadline: .now() + 0.2, repeating: 0.2)
                        watchdog.setEventHandler {
                            if let since = asked.withLock({ $0 }), since.duration(to: .now) > .seconds(FramePress.patience) {
                                trouble.withLockUnchecked { $0 = $0 ?? FramePress.Stuck() }
                                return finish(false)
                            }
                            guard writer.status != .writing || self.isStopped else { return }
                            let since = halted ?? .now
                            halted = since
                            // Its own thread ends it in order. If that one hangs, it is left behind.
                            if since.duration(to: .now) > .seconds(2) { finish(false) } else { queue.async { finish(true) } }
                        }
                        watchdog.resume()
                        input.requestMediaDataWhenReady(on: queue) {
                            while input.isReadyForMoreMediaData, !end.isTaken {
                                guard !self.isStopped else { return finish(true) }
                                asked.withLock { $0 = .now }
                                let sample = output.copyNextSampleBuffer()
                                asked.withLock { $0 = nil }
                                guard !end.isTaken, let sample, input.append(sample) else { return finish(true) }
                                if n == 0, press == nil { progress(min(sample.presentationTimeStamp.seconds / total, 1)) }
                            }
                        }
                    }
                }
            }
        }
        if isStopped {
            writer.cancelWriting()
            throw CancellationError()
        }
        if let e = trouble.withLockUnchecked({ $0 }) { if writer.status == .writing { writer.cancelWriting() }; throw e }
        // A writer that failed must not be asked for anything more.
        guard writer.status == .writing else { throw writer.error ?? EngineError("Couldn't finish the video.") }
        if reader.status == .failed { writer.cancelWriting(); throw reader.error ?? EngineError("Couldn't read the project.") }
        writer.endSession(atSourceTime: cm(built.duration))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? EngineError("Couldn't finish the video.") }
        whole = true
        progress(1)
        return url
    }

    private func writeGIF(_ project: Project, folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let built = try await TimelineBuilder.build(project, folder: folder)
        let g = AVAssetImageGenerator(asset: built.composition)
        g.videoComposition = built.videoComposition(project, size: project.size(short: 360), fps: 12, fine: true)
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        let count = max(1, Int(min(built.duration, 15) * 12))
        let url = URL.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString.prefix(8)).gif")
        var whole = false
        defer { if !whole { try? FileManager.default.removeItem(at: url) } }
        guard let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil) else { throw EngineError("Couldn't create the GIF.") }
        CGImageDestinationSetProperties(out, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for n in 0..<count {
            if isStopped { throw CancellationError() }
            let image = try await g.image(at: cm(Double(n) / 12)).image
            CGImageDestinationAddImage(out, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: 1.0 / 12]] as CFDictionary)
            progress(Double(n + 1) / Double(count))
        }
        guard CGImageDestinationFinalize(out) else { throw EngineError("Couldn't finish the GIF.") }
        whole = true
        return url
    }

    /// One rendered frame at full quality.
    /// The finished photo as a file, at its full size unless `short` says otherwise. One with see-through parts becomes a PNG.
    @concurrent static func photo(_ project: Project, folder: URL, short: Int? = nil, jpeg: Bool = true) async throws -> URL {
        let cg = try await still(project, folder: folder, at: 0, short: Double(short ?? project.photoSide ?? 2160)), solid = jpeg && (project.background.color.a > 0.99 || MediaKit.isSolid(cg))
        let url = URL.temporaryDirectory.appendingPathComponent("photo-\(UUID().uuidString.prefix(8)).\(solid ? "jpg" : "png")")
        try MediaKit.write(cg, to: url, type: solid ? .jpeg : .png, taken: project.clips.first.map { folder.appendingPathComponent(($0.original ?? $0.media).file) })
        return url
    }

    @concurrent static func still(_ project: Project, folder: URL, at t: Double, short: Double) async throws -> CGImage {
        let size = project.size(short: short)
        let needsVideo = (project.clips + project.overlays).contains { !$0.isImage }
        if !needsVideo {
            var scene = RenderScene(project: project, folder: folder)
            scene.fine = true
            let image = SceneRenderer().render(scene, at: t, size: size) { _ in nil }
            guard let cg = SceneRenderer.context.createCGImage(image, from: CGRect(origin: .zero, size: size), format: .RGBA8,
                                                               colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { throw EngineError("Couldn't render the image.") }
            return cg
        }
        let built = try await TimelineBuilder.build(project, folder: folder)
        let g = AVAssetImageGenerator(asset: built.composition)
        g.videoComposition = built.videoComposition(project, size: size, fps: 30, fine: true)
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        return try await g.image(at: cm(min(t, max(built.duration - 0.04, 0)))).image
    }

    /// The finished soundtrack as an audio file, used for captions.
    @concurrent static func soundtrack(_ project: Project, folder: URL) async throws -> URL {
        let built = try await TimelineBuilder.build(project, folder: folder)
        guard !built.audioTracks.isEmpty else { throw EngineError("There's no sound in this project.") }
        guard let session = AVAssetExportSession(asset: built.composition, presetName: AVAssetExportPresetAppleM4A) else { throw EngineError("Couldn't read the sound.") }
        session.audioMix = built.audioMix(project)
        let url = URL.temporaryDirectory.appendingPathComponent("sound-\(UUID().uuidString.prefix(8)).m4a")
        session.outputURL = url
        session.outputFileType = .m4a
        await session.export()
        guard session.status == .completed else { throw session.error ?? EngineError("Couldn't read the sound.") }
        return url
    }
}
