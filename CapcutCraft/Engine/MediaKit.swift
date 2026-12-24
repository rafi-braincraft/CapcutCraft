import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import VideoToolbox

nonisolated enum MediaKit {
    // MARK: Import

    /// Brings a file into the project and reads what the engine needs to know about it. Files from the app's own
    /// temporary folder are moved, so they never take up space twice.
    @concurrent static func add(_ url: URL, to folder: URL, name: String? = nil) async throws -> MediaRef {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension.lowercased()
        let file = "\(UUID().uuidString.prefix(12)).\(ext)"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let to = folder.appendingPathComponent(file)
        if url.deletingLastPathComponent().standardizedFileURL == URL.temporaryDirectory.standardizedFileURL { try FileManager.default.moveItem(at: url, to: to) } else { try FileManager.default.copyItem(at: url, to: to) }
        do {
            return try await probe(file, in: folder, name: name ?? url.deletingPathExtension().lastPathComponent)
        } catch {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
            throw error
        }
    }

    /// Clears what interrupted exports, recordings and imports left behind, once, at launch. The list is read right
    /// away and deleted later, so nothing made after launch is touched.
    static let sweep: Void = {
        let old = (try? FileManager.default.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        Task.detached(priority: .background) { for f in old where f.lastPathComponent != "TemporaryItems" { try? FileManager.default.removeItem(at: f) } }
    }()

    @concurrent static func probe(_ file: String, in folder: URL, name: String) async throws -> MediaRef {
        let url = folder.appendingPathComponent(file)
        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = p[kCGImagePropertyPixelWidth] as? Double, let h = p[kCGImagePropertyPixelHeight] as? Double else {
                throw EngineError("That image can't be read.")
            }
            let turned = (p[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
            return MediaRef(kind: .image, file: file, name: name, width: turned ? h : w, height: turned ? w : h)
        }
        let asset = AVURLAsset(url: url)
        let sound = try await asset.loadTracks(withMediaType: .audio).first
        if let v = try await asset.loadTracks(withMediaType: .video).first {
            let (size, m, range) = try await v.load(.naturalSize, .preferredTransform, .timeRange)
            let r = CGRect(origin: .zero, size: size).applying(m)
            return MediaRef(kind: .video, file: file, name: name, duration: range.duration.seconds, width: abs(r.width), height: abs(r.height),
                            orientation: [m.a, m.b, m.c, m.d, m.tx, m.ty], hasAudio: sound != nil)
        }
        guard sound != nil else { throw EngineError("That file has no picture or sound the app can use.") }
        return MediaRef(kind: .audio, file: file, name: name, duration: try await asset.load(.duration).seconds, hasAudio: true)
    }

    static func add(_ image: CGImage, to folder: URL, name: String) throws -> MediaRef {
        let file = "\(UUID().uuidString.prefix(12)).png"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write(image, to: folder.appendingPathComponent(file), type: .png)
        return MediaRef(kind: .image, file: file, name: name, width: Double(image.width), height: Double(image.height))
    }

    /// Keeps an edited photo in the project. Solid ones as a JPEG close to lossless, which is many times quicker to write.
    @concurrent static func keep(_ image: CGImage, in folder: URL, name: String) async throws -> MediaRef {
        let solid = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) || isSolid(image), file = "\(UUID().uuidString.prefix(12)).\(solid ? "jpg" : "png")"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write(image, to: folder.appendingPathComponent(file), type: solid ? .jpeg : .png, quality: 0.98)
        return MediaRef(kind: .image, file: file, name: name, width: Double(image.width), height: Double(image.height))
    }
    /// Whether nothing shows through, judged on a small copy.
    static func isSolid(_ image: CGImage) -> Bool {
        let n = 64
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let c = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        c.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        return !stride(from: 3, to: px.count, by: 4).contains { px[$0] < 253 }
    }

    /// `taken` is the photo this came from. When and with which camera it was taken is copied; where is not.
    static func write(_ image: CGImage, to url: URL, type: UTType, quality: Double = 0.95, taken: URL? = nil) throws {
        guard let out = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { throw EngineError("Couldn't save the image.") }
        var about: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        if let s = taken.flatMap({ CGImageSourceCreateWithURL($0 as CFURL, nil) }), let old = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] {
            var exif = old[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:], tiff = old[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
            for k in [kCGImagePropertyExifPixelXDimension, kCGImagePropertyExifPixelYDimension, kCGImagePropertyExifMakerNote, kCGImagePropertyExifUserComment, kCGImagePropertyExifSubjectArea] { exif[k] = nil }
            tiff[kCGImagePropertyTIFFOrientation] = nil
            about[kCGImagePropertyExifDictionary] = exif; about[kCGImagePropertyTIFFDictionary] = tiff
        }
        CGImageDestinationAddImage(out, image, about as CFDictionary)
        guard CGImageDestinationFinalize(out) else { throw EngineError("Couldn't save the image.") }
    }

    @concurrent static func extractAudio(_ file: String, in folder: URL, name: String) async throws -> MediaRef {
        let asset = AVURLAsset(url: folder.appendingPathComponent(file))
        guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else { throw EngineError("This clip has no sound.") }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw EngineError("Couldn't extract the sound.") }
        let out = "\(UUID().uuidString.prefix(12)).m4a"
        session.outputURL = folder.appendingPathComponent(out)
        session.outputFileType = .m4a
        await session.export()
        guard session.status == .completed else { throw session.error ?? EngineError("Couldn't extract the sound.") }
        return try await probe(out, in: folder, name: name)
    }

    // MARK: Generated video

    private static let blankTask = Task<URL, Error> {
        let url = URL.cachesDirectory.appendingPathComponent("blank-v1.mov")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let part = URL.cachesDirectory.appendingPathComponent("blank-\(UUID().uuidString).mov")
        let writer = try await FrameWriter(url: part, size: CGSize(width: 64, height: 64), orientation: .identity)
        for n in 0..<2 {
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary, &b)
            if let b {
                CVPixelBufferLockBaseAddress(b, [])
                memset(CVPixelBufferGetBaseAddress(b), 0, CVPixelBufferGetDataSize(b))
                CVPixelBufferUnlockBaseAddress(b, [])
                try await writer.append(b, at: CMTime(value: Int64(n), timescale: 2))
            }
        }
        try await writer.finish(at: CMTime(value: 1, timescale: 1))
        try? FileManager.default.moveItem(at: part, to: url)
        return url
    }
    static func blankVideo() async throws -> URL { try await blankTask.value }

    /// Renders part of a video backwards, a few pictures at a time so memory stays flat.
    @concurrent static func reverse(_ media: MediaRef, from start: Double, length: Double, in folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> MediaRef {
        let asset = AVURLAsset(url: folder.appendingPathComponent(media.file))
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw EngineError("There's no video to reverse.") }
        let (size, m, rate, formats) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate, .formatDescriptions), deep = FrameFeed.deep(formats)
        let file = "\(UUID().uuidString.prefix(12)).mov"
        let writer = try await FrameWriter(url: folder.appendingPathComponent(file), size: size, orientation: m, deep: deep)
        // A second at most, and no more than 300 MB: large pictures at high frame rates add up quickly.
        let piece = min(max(300_000_000 / (size.width * size.height * (deep ? 3 : 1.5)) / Double(max(rate, 24)), 0.1), 1)
        var end = start + length
        while end > start + 0.001 {
            try Task.checkCancellation()
            let from = max(start, end - piece)
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = CMTimeRange(start: cm(from), end: cm(end))
            let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: deep ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
            reader.add(out)
            guard reader.startReading() else { throw reader.error ?? EngineError("Couldn't read the video.") }
            var frames: [(CVPixelBuffer, Double)] = []
            while let s = out.copyNextSampleBuffer() {
                let t = s.presentationTimeStamp.seconds
                if t >= from - 0.0005, t < end - 0.0005, let b = CMSampleBufferGetImageBuffer(s) { frames.append((b, t)) }
            }
            for (n, f) in frames.enumerated().reversed() {
                // A frame's backwards start is where the next frame used to begin.
                let next = n + 1 < frames.count ? frames[n + 1].1 : end
                try await writer.append(f.0, at: cm(start + length - next))
            }
            end = from
            progress((start + length - end) / length)
        }
        try await writer.finish(at: cm(length))
        return try await probe(file, in: folder, name: media.name)
    }

    @concurrent static func frame(_ media: MediaRef, at t: Double, in folder: URL) async throws -> CGImage {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: folder.appendingPathComponent(media.file)))
        g.appliesPreferredTrackTransform = true
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = cm(0.1)
        return try await g.image(at: cm(min(t, max(media.duration - 0.05, 0)))).image
    }

    /// The clip's own picture at a source time, before any edits.
    @concurrent static func picture(_ c: Clip, at t: Double, in folder: URL) async throws -> CGImage {
        guard c.isImage else { return try await frame(c.media, at: t, in: folder) }
        guard let i = SceneRenderer.still(c.media.file, in: folder), let made = SceneRenderer.context.createCGImage(i, from: i.extent) else { throw EngineError("Couldn't read the photo.") }
        return made
    }
}

nonisolated final class FrameWriter: @unchecked Sendable {
    private let writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var last = CMTime.negativeInfinity

    /// Made to be edited again, so it keeps nearly everything. `deep` is for footage with ten bits a colour.
    init(url: URL, size: CGSize, orientation: CGAffineTransform, deep: Bool = false) async throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        func settings(_ how: [String: Any]) -> [String: Any] {
            [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height, AVVideoCompressionPropertiesKey: how.merging([AVVideoMaxKeyFrameIntervalDurationKey: 0.5]) { $1 }]
        }
        let ten: [String: Any] = deep ? [AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String] : [:]
        var all = settings(ten.merging([kVTCompressionPropertyKey_Quality as String: 0.8]) { $1 })
        if !writer.canApply(outputSettings: all, forMediaType: .video) { all = settings([AVVideoAverageBitRateKey: max(200_000, Int(size.width * size.height * 10))]) }
        input = AVAssetWriterInput(mediaType: .video, outputSettings: all)
        input.transform = orientation
        input.expectsMediaDataInRealTime = false
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? EngineError("Couldn't write video.") }
        writer.startSession(atSourceTime: .zero)
    }
    func append(_ b: CVPixelBuffer, at t: CMTime) async throws {
        guard t > last else { return }
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else { break }
            try await Task.sleep(for: .milliseconds(3))
        }
        guard adaptor.append(b, withPresentationTime: t) else { throw writer.error ?? EngineError("Couldn't write video.") }
        last = t
    }
    func finish(at end: CMTime) async throws {
        input.markAsFinished()
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? EngineError("Couldn't finish the video.") }
    }
}

/// Filmstrip thumbnails and waveforms for the timeline.
@Observable final class MediaPreviews {
    private(set) var version = 0
    @ObservationIgnored private var thumbs: [String: CGImage] = [:]
    @ObservationIgnored private var waves: [String: [Float]] = [:]
    @ObservationIgnored private var pending: Set<String> = []
    @ObservationIgnored private var announcing = false
    @ObservationIgnored private var generators: [String: AVAssetImageGenerator] = [:]
    let folder: URL

    init(folder: URL) { self.folder = folder }

    func thumb(_ media: MediaRef, at t: Double) -> CGImage? {
        let slot = media.kind == .image ? 0 : (max(t, 0) * 2).rounded(.down) / 2
        let key = "\(media.file)@\(slot)"
        if let hit = thumbs[key] { return hit }
        guard pending.count < 40, pending.insert(key).inserted else { return nil }
        let url = folder.appendingPathComponent(media.file)
        if media.kind == .image {
            Task {
                let image = await Task.detached { () -> CGImage? in
                    guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                    return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 200] as CFDictionary)
                }.value
                store(image, key)
            }
        } else {
            let g = generators[media.file] ?? {
                let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                g.appliesPreferredTrackTransform = true
                g.maximumSize = CGSize(width: 200, height: 200)
                g.requestedTimeToleranceBefore = cm(0.4)
                g.requestedTimeToleranceAfter = cm(0.4)
                generators[media.file] = g
                return g
            }()
            Task { store(try? await g.image(at: cm(slot)).image, key) }
        }
        return nil
    }

    private func store(_ image: CGImage?, _ key: String) {
        pending.remove(key)
        guard let image else { return }
        if thumbs.count > 600 { thumbs.removeAll() }
        thumbs[key] = image
        announce()
    }

    /// Pictures that arrive close together redraw the timeline once.
    private func announce() {
        guard !announcing else { return }
        announcing = true
        Task { try? await Task.sleep(for: .milliseconds(50)); announcing = false; version += 1 }
    }

    /// Peaks at 40 per second.
    func wave(_ media: MediaRef) -> [Float]? {
        if let hit = waves[media.file] { return hit }
        guard pending.insert("w" + media.file).inserted else { return nil }
        let url = folder.appendingPathComponent(media.file)
        Task {
            waves[media.file] = (try? await AudioLab.samples(url, rate: 8000)).map { AudioLab.peaks($0, per: 200) } ?? []
            announce()
        }
        return nil
    }
}
