import AVFoundation
import CoreImage
import os
import VideoToolbox

nonisolated struct ExportSettings: Hashable, Sendable {
    enum Quality: String, CaseIterable, Sendable { case smaller = "Smaller", balanced = "Balanced", best = "Best" }
    var shortSide = 1080
    var fps = 30
    var quality = Quality.best
    var hevc = true
    static let sides = [480, 720, 1080, 1440, 2160]
    static let rates = [24, 25, 30, 50, 60]

    /// How much of every picture the encoder keeps, from 0 to 1. Hard scenes then get more data and easy ones less, so nothing falls apart when
    /// things move. Compared with the drawn pictures, ordinary footage scores about 91, 97 and 99 of 100 (VMAF).
    var level: Double { (quality == .smaller ? 0.5 : quality == .balanced ? 0.6 : 0.7) + (hevc ? 0 : 0.05) }

    /// Bits a second that even the hardest video stays under.
    func most(_ size: CGSize) -> Double { (quality == .smaller ? 10 : quality == .balanced ? 25 : 55) * 1_000_000 * Self.load(size, fps) }

    /// For encoders that can't be told a quality.
    func bitrate(_ size: CGSize) -> Int { Int((quality == .smaller ? 5 : quality == .balanced ? 10 : 20) * (hevc ? 1 : 1.5) * 1_000_000 * Self.load(size, fps)) }

    /// 1 for full HD at 30 frames a second. Twice the pixels need less than twice the data.
    private static func load(_ size: CGSize, _ fps: Int) -> Double { pow(size.width * size.height * Double(fps) / (1920 * 1080 * 30), 0.75) }

    /// What the video encoder is asked for.
    func compression(_ size: CGSize, _ gauge: Gauge) -> [String: Any] {
        var all: [String: Any] = [AVVideoExpectedSourceFrameRateKey: fps, AVVideoMaxKeyFrameIntervalDurationKey: 2]
        if gauge.deep { all[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
        if gauge.quick { all[kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String] = true }
        if let level = gauge.level { all[kVTCompressionPropertyKey_Quality as String] = level } else { all[AVVideoAverageBitRateKey] = bitrate(size) }
        return all
    }
}

/// How much data a video needs. A few short pieces of it are drawn and encoded to find out, and nothing is kept of them.
nonisolated struct Gauge: Sendable {
    /// What the encoder is told to keep. Nil if this phone's encoder only knows bit rates.
    var level: Double?
    /// Whether pictures go to the encoder with ten bits a colour, which keeps skies and shadows free of bands.
    var deep = false
    /// Whether the HEVC encoder may take its quick way, half as fast again. Ordinary footage then looks the same if it is told to keep a little more
    /// (VMAF 98.9 on average and 95.3 in the worst picture, against 98.9 and 95.1). Footage that is hard to encode doesn't, and is done the careful way.
    var quick = false
    /// Bits a second to expect.
    var rate: Double

    /// The pixels the encoder takes.
    var format: OSType { deep ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange }
    private static let pieces = 5, length = 6
    /// How much more the quick way is told to keep, and what that adds to the data.
    private static let margin = 0.02, extra = 1.13

    @concurrent static func read(_ project: Project, folder: URL, settings: ExportSettings) async throws -> Gauge {
        try read(try await TimelineBuilder.build(project, folder: folder), project, settings) { Task.isCancelled }
    }

    static func read(_ built: BuiltTimeline, _ project: Project, _ s: ExportSettings, stopped: () -> Bool) throws -> Gauge {
        let size = project.size(short: Double(s.shortSide))
        guard let (session, deep, quick) = open(size, s) else { return Gauge(level: nil, deep: false, rate: Double(s.bitrate(size))) }
        defer { VTCompressionSessionInvalidate(session) }
        var scene = RenderScene(project: project, tracks: built.tracks, folder: built.folder)
        scene.fine = true
        let renderer = SceneRenderer(), count = max(Int(built.duration * Double(s.fps)), 1), sizes = OSAllocatedUnfairLock(initialState: (key: [Int](), rest: [Int]()))
        // Spread over the whole video. A short one is encoded from start to end.
        let starts = count <= pieces * length ? [0] : (0..<pieces).map { ($0 * 2 + 1) * count / (pieces * 2) - length / 2 }, run = count <= pieces * length ? count : length
        for first in starts {
            let feed = try FrameFeed(built, from: CMTime(value: Int64(first), timescale: Int32(s.fps)), until: CMTime(value: Int64(first + run), timescale: Int32(s.fps)))
            defer { feed.stop() }
            for n in first..<first + run {
                if stopped() { throw CancellationError() }
                try autoreleasepool {
                    let t = CMTime(value: Int64(n), timescale: Int32(s.fps)), pictures = try feed.pictures(at: t)
                    let image = renderer.render(scene, at: t.seconds, size: size) { id in pictures[id].map { CIImage(cvPixelBuffer: $0) } }
                    guard let pool = VTCompressionSessionGetPixelBufferPool(session), let out = FramePress.blank(pool) else { throw EngineError("There isn't enough memory for this size. Try a smaller one.") }
                    _ = try FramePress.draw(image, to: out, size).waitUntilCompleted()
                    VTCompressionSessionEncodeFrame(session, imageBuffer: out, presentationTimeStamp: t, duration: .invalid,
                                                    frameProperties: n == first ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil, infoFlagsOut: nil) { _, _, sample in
                        guard let sample else { return }
                        let whole = !(sample.sampleAttachments.first?[.notSync] as? Bool ?? false), bytes = CMSampleBufferGetTotalSampleSize(sample)
                        sizes.withLock { if whole { $0.key.append(bytes) } else { $0.rest.append(bytes) } }
                    }
                }
            }
        }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        let (keys, rest) = sizes.withLock { $0 }
        guard !keys.isEmpty else { return Gauge(level: nil, deep: deep, rate: Double(s.bitrate(size))) }
        // A whole picture every two seconds and about one for every cut, changes in between.
        let key = Double(keys.reduce(0, +)) / Double(keys.count), change = rest.isEmpty ? key : Double(rest.reduce(0, +)) / Double(rest.count)
        let wholes = 0.5 + Double(max(project.clips.count - 1, 0)) / max(built.duration, 0.1), rate = 8 * (key * wholes + change * max(Double(s.fps) - wholes, 0)), most = s.most(size)
        if quick, rate < most / 2 { return Gauge(level: s.level + margin, deep: deep, quick: true, rate: rate) }
        // Every tenth less halves the data and a bit more.
        let careful = quick ? rate / extra : rate
        return careful > most ? Gauge(level: max(s.level - log(careful / most) / 8.5, 0.35), deep: deep, rate: most) : Gauge(level: s.level, deep: deep, rate: careful)
    }

    /// The same encoder with the same settings as the real thing. Nil if it can't be told a quality.
    private static func open(_ size: CGSize, _ s: ExportSettings) -> (VTCompressionSession, deep: Bool, quick: Bool)? {
        for deep in s.hevc ? [true, false] : [false] {
            var made: VTCompressionSession?
            let g = Gauge(deep: deep, rate: 0)
            VTCompressionSessionCreate(allocator: nil, width: Int32(size.width), height: Int32(size.height), codecType: s.hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264, encoderSpecification: nil,
                                       imageBufferAttributes: FramePress.buffers(size, g.format) as CFDictionary, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &made)
            guard let session = made else { continue }
            var known: CFDictionary?
            VTSessionCopySupportedPropertyDictionary(session, supportedPropertyDictionaryOut: &known)
            let profile = !deep || VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_HEVC_Main10_AutoLevel) == noErr
            if profile, (known as? [String: Any])?[kVTCompressionPropertyKey_Quality as String] != nil, VTSessionSetProperty(session, key: kVTCompressionPropertyKey_Quality, value: s.level as CFNumber) == noErr {
                VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: s.fps as CFNumber)
                VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanFalse)
                // H.264 gains nothing from its quick way.
                let quick = s.hevc && VTSessionSetProperty(session, key: kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, value: kCFBooleanTrue) == noErr
                if quick { VTSessionSetProperty(session, key: kVTCompressionPropertyKey_Quality, value: (s.level + margin) as CFNumber) }
                return (session, deep, quick)
            }
            VTCompressionSessionInvalidate(session)
        }
        return nil
    }
}
