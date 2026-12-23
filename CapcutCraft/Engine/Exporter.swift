import AVFoundation
import CoreImage
import ImageIO
import os
import UIKit
import UniformTypeIdentifiers

nonisolated struct ExportSettings: Hashable, Sendable {
    var shortSide = 1080
    var fps = 30
    /// Multiplier on the recommended bitrate.
    var quality = 1.0
    var hevc = true
    static let sides = [480, 720, 1080, 1440, 2160]
    static let rates = [24, 25, 30, 50, 60]

    func bitrate(_ size: CGSize) -> Int {
        Int(size.width * size.height * Double(fps) * (hevc ? 0.075 : 0.12) * quality)
    }
}

nonisolated final class Exporter: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var reader: AVAssetReader?

    func cancel() {
        lock.withLock { stopped = true; reader?.cancelReading() }
    }
    private var isStopped: Bool { lock.withLock { stopped } }

    /// iOS takes the graphics chip and the encoder away when the app leaves the screen. A file made across that moment
    /// is broken or has blank frames, so the work starts over once the app is back. `progress` then returns to zero.
    private func untilWhole(_ progress: @escaping @Sendable (Double) -> Void, _ make: () async throws -> URL) async throws -> URL {
        var made: Result<URL, Error> = .failure(CancellationError())
        for _ in 0..<20 {
            let left = OSAllocatedUnfairLock(initialState: false)
            let watch = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in left.withLock { $0 = true } }
            defer { NotificationCenter.default.removeObserver(watch) }
            do { made = .success(try await make()) } catch { made = .failure(error) }
            if isStopped { break }
            var away = left.withLock { $0 }
            if case .failure(let e as NSError) = made, e.domain == AVFoundationErrorDomain, e.code == AVError.Code.operationInterrupted.rawValue { away = true }
            guard away else { break }
            if case .success(let u) = made { try? FileManager.default.removeItem(at: u) }
            progress(0)
            while await UIApplication.shared.applicationState != .active, !isStopped { try await Task.sleep(for: .milliseconds(200)) }
        }
        if isStopped { throw CancellationError() }
        return try made.get()
    }

    @concurrent func video(_ project: Project, folder: URL, settings: ExportSettings, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await untilWhole(progress) { try await writeVideo(project, folder: folder, settings: settings, progress: progress) }
    }

    @concurrent func gif(_ project: Project, folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await untilWhole(progress) { try await writeGIF(project, folder: folder, progress: progress) }
    }

    private func writeVideo(_ project: Project, folder: URL, settings: ExportSettings, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let built = try await TimelineBuilder.build(project, folder: folder)
        let size = project.size(short: Double(settings.shortSide))
        let reader = try AVAssetReader(asset: built.composition)
        lock.withLock { self.reader = reader }
        let range = CMTimeRange(start: .zero, duration: cm(built.duration))
        reader.timeRange = range
        let frames = AVAssetReaderVideoCompositionOutput(videoTracks: built.composition.tracks(withMediaType: .video),
                                                         videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        frames.videoComposition = built.videoComposition(project, size: size, fps: settings.fps)
        frames.alwaysCopiesSampleData = false
        reader.add(frames)

        let url = URL.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString.prefix(8)).mp4")
        var whole = false
        defer { if !whole { try? FileManager.default.removeItem(at: url) } }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let picture = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: settings.hevc ? AVVideoCodecType.hevc : .h264,
            AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: settings.bitrate(size), AVVideoExpectedSourceFrameRateKey: settings.fps,
                                              AVVideoMaxKeyFrameIntervalDurationKey: 2]])
        picture.expectsMediaDataInRealTime = false
        writer.add(picture)

        var pairs: [(AVAssetReaderOutput, AVAssetWriterInput)] = [(frames, picture)]
        let tracks = built.composition.tracks(withMediaType: .audio)
        if !tracks.isEmpty {
            let mixed = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
            mixed.audioMix = built.audioMix(project)
            mixed.audioTimePitchAlgorithm = .spectral
            reader.add(mixed)
            let sound = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000])
            sound.expectsMediaDataInRealTime = false
            writer.add(sound)
            pairs.append((mixed, sound))
        }
        guard reader.startReading() else { throw reader.error ?? EngineError("Couldn't read the project.") }
        guard writer.startWriting() else { throw writer.error ?? EngineError("Couldn't start writing the video.") }
        writer.startSession(atSourceTime: .zero)

        let total = built.duration
        await withTaskGroup(of: Void.self) { group in
            for (n, pair) in pairs.enumerated() {
                nonisolated(unsafe) let output = pair.0, input = pair.1
                group.addTask {
                    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                        let queue = DispatchQueue(label: "export.\(n)", qos: .userInitiated), watchdog = DispatchSource.makeTimerSource(queue: queue)
                        nonisolated(unsafe) var finished = false
                        let finish = {
                            guard !finished else { return }
                            finished = true
                            watchdog.cancel()
                            if writer.status == .writing { input.markAsFinished() }
                            done.resume()
                        }
                        // A writer that fails can stop asking for frames, and would leave this waiting forever.
                        watchdog.schedule(deadline: .now() + 1, repeating: 1)
                        watchdog.setEventHandler { if writer.status != .writing || self.isStopped { finish() } }
                        watchdog.resume()
                        input.requestMediaDataWhenReady(on: queue) {
                            while input.isReadyForMoreMediaData, !finished {
                                guard !self.isStopped, let sample = output.copyNextSampleBuffer(), input.append(sample) else { return finish() }
                                if n == 0 { progress(min(sample.presentationTimeStamp.seconds / total, 1)) }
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
        g.videoComposition = built.videoComposition(project, size: project.size(short: 360), fps: 12)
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
    @concurrent static func still(_ project: Project, folder: URL, at t: Double, short: Double) async throws -> CGImage {
        let size = project.size(short: short)
        let needsVideo = (project.clips + project.overlays).contains { !$0.isImage }
        if !needsVideo {
            let image = SceneRenderer().render(RenderScene(project: project, folder: folder), at: t, size: size) { _ in nil }
            guard let cg = SceneRenderer.context.createCGImage(image, from: CGRect(origin: .zero, size: size), format: .RGBA8,
                                                               colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { throw EngineError("Couldn't render the image.") }
            return cg
        }
        let built = try await TimelineBuilder.build(project, folder: folder)
        let g = AVAssetImageGenerator(asset: built.composition)
        g.videoComposition = built.videoComposition(project, size: size, fps: 30)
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
