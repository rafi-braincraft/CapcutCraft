#if DEBUG
import AVFoundation
import CoreImage
import UIKit
import VideoToolbox

/// How fast videos are written, and that speed costs nothing in the picture.
extension SelfTest {
    /// The start, a few moments in between, and both sides of every cut, where a wrong picture would show first.
    private static func moments(_ p: Project) -> [Double] {
        let cuts = p.placed.dropFirst().prefix(4).flatMap { [(($0.start * 30).rounded(.up) - 1) / 30, ($0.start * 30).rounded(.up) / 30] }
        return ([0, 2.3, 4.6] + cuts).filter { $0 < p.duration - 0.05 }
    }

    /// Frames a second of every part by itself, to know which one holds up the others.
    @concurrent private static func limits(_ p: Project, _ f: URL, short: Int) async throws -> String {
        let built = try await TimelineBuilder.build(p, folder: f), size = p.size(short: Double(short)), count = min(Int(built.duration * 30), 180)
        func rate(_ n: Int, _ work: () async throws -> Void) async throws -> String { let t = Date(); try await work(); return String(format: "%.0f", Double(n) / Date().timeIntervalSince(t)) }
        func at(_ n: Int) -> CMTime { CMTime(value: Int64(n), timescale: 30) }
        var said: [String] = []
        said.append("reading " + (try await rate(count) { let feed = try FrameFeed(built); for n in 0..<count { _ = try feed.pictures(at: at(n)) }; feed.stop() }))

        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
                                           kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &pool)
        func blank() -> CVPixelBuffer { var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pool!, &b); return b! }
        let scene = RenderScene(project: p, tracks: built.tracks, folder: built.folder), all = CGRect(origin: .zero, size: size)
        var kept: [CVPixelBuffer] = []
        var spent = (reading: 0.0, planning: 0.0, starting: 0.0, waiting: 0.0)
        said.append("drawing " + (try await rate(count) {
            let feed = try FrameFeed(built), renderer = SceneRenderer()
            var going: [(CIRenderTask, CVPixelBuffer, [CMPersistentTrackID: CVPixelBuffer])] = []
            for n in 0..<count {
                try autoreleasepool {
                    let a = Date(), pictures = try feed.pictures(at: at(n)), b = Date()
                    let image = renderer.render(scene, at: at(n).seconds, size: size) { id in pictures[id].map { CIImage(cvPixelBuffer: $0) } }, c = Date()
                    let out = blank(), target = CIRenderDestination(pixelBuffer: out)
                    target.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
                    going.append((try SceneRenderer.context.startTask(toRender: image, from: all, to: target, at: .zero), out, pictures))
                    let d = Date()
                    if going.count == 3 { _ = try going.removeFirst().0.waitUntilCompleted() }
                    if n % 24 == 0, kept.count < 6 { kept.append(out) }
                    spent.reading += b.timeIntervalSince(a); spent.planning += c.timeIntervalSince(b); spent.starting += d.timeIntervalSince(c); spent.waiting += Date().timeIntervalSince(d)
                }
            }
            for g in going { _ = try g.0.waitUntilCompleted() }
            feed.stop()
        }) + String(format: " (reading %.1f, planning %.1f, starting %.1f, waiting %.1f ms)", spent.reading * 1000 / Double(count), spent.planning * 1000 / Double(count), spent.starting * 1000 / Double(count), spent.waiting * 1000 / Double(count)))

        let color: [String: Any] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        var s = ExportSettings(); s.shortSide = short
        let base: [String: Any] = [AVVideoAverageBitRateKey: s.bitrate(size), AVVideoExpectedSourceFrameRateKey: 30, AVVideoMaxKeyFrameIntervalDurationKey: 2]
        let quick = kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String, live = kVTCompressionPropertyKey_RealTime as String
        for (name, codec, extra) in [("HEVC as now", AVVideoCodecType.hevc, [:]), ("HEVC quick", .hevc, [quick: true]), ("HEVC in order", .hevc, [AVVideoAllowFrameReorderingKey: false]), ("HEVC not live", .hevc, [live: false]), ("HEVC live", .hevc, [live: true]),
                                     ("HEVC quick, in order", .hevc, [quick: true, AVVideoAllowFrameReorderingKey: false]), ("H.264 as now", .h264, [:]), ("H.264 quick", .h264, [quick: true])] as [(String, AVVideoCodecType, [String: Any])] {
            let url = URL.temporaryDirectory.appendingPathComponent("limit.mp4"), all = base.merging(extra) { $1 }
            try? FileManager.default.removeItem(at: url)
            let settings: [String: Any] = [AVVideoCodecKey: codec, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height, AVVideoColorPropertiesKey: color, AVVideoCompressionPropertiesKey: all]
            let w = try AVAssetWriter(outputURL: url, fileType: .mp4)
            guard w.canApply(outputSettings: settings, forMediaType: .video) else { said.append("\(name) not possible"); continue }
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: settings), a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: nil)
            i.expectsMediaDataInRealTime = false
            w.add(i); w.startWriting(); w.startSession(atSourceTime: .zero)
            let r = try await rate(count) {
                for n in 0..<count { while !i.isReadyForMoreMediaData, w.status == .writing { usleep(200) }; a.append(kept[n % kept.count], withPresentationTime: at(n)) }
                i.markAsFinished(); await w.finishWriting()
            }
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            said.append("\(name) \(w.status == .completed ? r : "failed") (\(bytes * 8 / count * 30 / 1_000_000) Mbit/s)")
        }
        return said.joined(separator: ", ")
    }

    /// Draws three videos once, keeps them nearly lossless as originals, and encodes the same pictures in many ways. The files are compared on the Mac.
    static func exportQuality(_ m: URL) async throws {
        let f = try temp(), home = URL.documentsDirectory.appending(path: "quality")
        try? FileManager.default.removeItem(at: home)
        var refs: [MediaRef] = []
        for n in ["subject.jpg", "photo.jpg", "detail.jpg"] { refs.append(try await MediaKit.add(m.appendingPathComponent(n), to: f)) }
        func film(_ change: (Int, inout Clip) -> Void) -> Project {
            var p = Project(); p.ratio = .r9x16
            for (n, r) in refs.enumerated() { var c = clip(r); c.sourceDuration = 1; c.fill = true; change(n, &c); p.clips.append(c) }
            return p
        }
        // Fine detail moved like a hand-held camera, with a little grain: harder than most phone footage.
        var hard = film { n, c in
            c.keyframes = (0...10).map { i in let t = Double(i) / 10; return Keyframe(t: t, value: Transform2D(x: 0.05 * sin(t * 9 + Double(n)), y: 0.04 * cos(t * 7), scale: 1.15 + 0.25 * t, rotation: 1.5 * sin(t * 8))) }
            c.adjust[.grain] = 0.12
        }
        hard.effects = [EffectItem(name: "Bloom", start: 1, duration: 1)]
        // A slow camera, some colour and a title.
        var usual = film { n, c in
            c.keyframes = [Keyframe(t: 0, value: Transform2D(x: -0.02, scale: 1.05)), Keyframe(t: 1, value: Transform2D(x: 0.03, scale: 1.12))]
            c.adjust[.contrast] = 0.15; c.look = n == 1 ? Look.all[4].name : nil
        }
        usual.texts = [TextItem(text: "A summer trip", start: 0.3, duration: 2.4)]
        // Dark and soft, where too few steps show as bands.
        var soft = film { _, c in c.adjust[.exposure] = -0.55; c.adjust[.blurAmount] = 0; c.keyframes = [Keyframe(t: 0, value: Transform2D(scale: 1)), Keyframe(t: 1, value: Transform2D(scale: 1.04))]; c.adjust[.vignette] = 0.8 }
        soft.effects = [EffectItem(name: "Blur", start: 0, duration: 3)]
        for (name, p) in [("hard", hard), ("usual", usual), ("soft", soft)] {
            let to = home.appending(path: name)
            try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
            try await variants(p, f, to, name)
        }
        try? FileManager.default.removeItem(at: f)
    }

    @concurrent private static func variants(_ p: Project, _ f: URL, _ home: URL, _ film: String) async throws {
        let built = try await TimelineBuilder.build(p, folder: f), size = p.size(short: 1080), count = Int(built.duration * 30), all = CGRect(origin: .zero, size: size)
        var scene = RenderScene(project: p, tracks: built.tracks, folder: built.folder); scene.fine = true
        let feed = try FrameFeed(built), renderer = SceneRenderer(), ten = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        var drawn: [String: [CVPixelBuffer]] = [:]
        for n in 0..<count {
            try autoreleasepool {
                let t = CMTime(value: Int64(n), timescale: 30), pictures = try feed.pictures(at: t)
                let image = renderer.render(scene, at: t.seconds, size: size) { id in pictures[id].map { CIImage(cvPixelBuffer: $0) } }
                for (kind, format, dithered) in [("10", ten, false)] {
                    var b: CVPixelBuffer?
                    CVPixelBufferCreate(nil, Int(size.width), Int(size.height), format, [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &b)
                    for (k, v) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2), (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2), (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)] { CVBufferSetAttachment(b!, k, v, .shouldPropagate) }
                    let to = CIRenderDestination(pixelBuffer: b!); to.colorSpace = CGColorSpace(name: CGColorSpace.sRGB); to.isDithered = dithered
                    _ = try SceneRenderer.context.startTask(toRender: image, from: all, to: to, at: .zero).waitUntilCompleted()
                    drawn[kind, default: []].append(b!)
                }
            }
        }
        feed.stop()
        let color: [String: Any] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        let main10: [String: Any] = [AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String], q = kVTCompressionPropertyKey_Quality as String
        // Name, encoder, pictures, bits a second (none for a fixed quality), more settings.
        var jobs: [(String, AVVideoCodecType, String, Double?, [String: Any])] = [("original", .proRes422HQ, "10", nil, [:])]
        // Whether the encoder's quick way can look as good when it is given a little more room.
        let quick: [String: Any] = [kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String: true]
        for v in [0.5, 0.6, 0.7] { jobs.append(("hevc10-q\(v)", .hevc, "10", nil, main10.merging([q: v]) { $1 })) }
        for v in [0.5, 0.6, 0.65, 0.7, 0.75] { jobs.append(("quick10-q\(v)", .hevc, "10", nil, main10.merging(quick.merging([q: v]) { $1 }) { $1 })) }
        var said: [String] = []
        for (name, codec, kind, rate, extra) in jobs {
            let url = home.appendingPathComponent(name + ".mov"), pictures = drawn[kind]!
            var settings: [String: Any] = [AVVideoCodecKey: codec, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height, AVVideoColorPropertiesKey: color]
            if name != "original" {
                var how: [String: Any] = [AVVideoExpectedSourceFrameRateKey: 30, AVVideoMaxKeyFrameIntervalDurationKey: 2]
                if let rate { how[AVVideoAverageBitRateKey] = Int(rate * 1_000_000) }
                settings[AVVideoCompressionPropertiesKey] = how.merging(extra) { $1 }
            }
            let w = try AVAssetWriter(outputURL: url, fileType: .mov)
            guard w.canApply(outputSettings: settings, forMediaType: .video) else { said.append("\(name) not possible"); continue }
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: settings), a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: nil), began = Date()
            i.expectsMediaDataInRealTime = false
            w.add(i); w.startWriting(); w.startSession(atSourceTime: .zero)
            for n in 0..<count { while !i.isReadyForMoreMediaData, w.status == .writing { usleep(200) }; a.append(pictures[n], withPresentationTime: CMTime(value: Int64(n), timescale: 30)) }
            i.markAsFinished(); await w.finishWriting()
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            said.append(String(format: "%@ %@ %.0f/s %.1f Mbit/s", name, w.status == .completed ? "ok" : "failed \(w.error?.localizedDescription ?? "")", Double(count) / Date().timeIntervalSince(began), Double(bytes) * 8 / built.duration / 1_000_000))
        }
        await say("INFO  \(film) encoded: " + said.joined(separator: ", "))
    }

    /// An easy, a usual and a demanding project to export.
    private static func samples(_ m: URL) async throws -> (folder: URL, plain: Project, usual: Project, busy: Project) {
        let f = try temp()
        func media(_ n: String) async throws -> MediaRef { try await MediaKit.add(m.appendingPathComponent(n), to: f) }
        let a = try await media("v1080x1920.mp4"), b = try await media("b.mp4"), photo = try await media("photo.jpg"), person = try await media("subject.mp4")
        /// Clips one after the other until the video is this long.
        func filled(_ refs: [MediaRef], _ seconds: Double, _ change: (Int, inout Clip) -> Void = { _, _ in }) -> Project {
            var p = Project(), t = 0.0, n = 0
            p.ratio = .r9x16
            while t < seconds { var c = clip(refs[n % refs.count]); if c.isImage { c.sourceDuration = 2 }; c.sourceDuration = min(c.sourceDuration, seconds - t); change(n, &c); p.clips.append(c); t += c.duration; n += 1 }
            return p
        }
        let plain = filled([a], 8)
        var usual = filled([a, b, photo], 8) { n, c in c.look = n % 2 == 0 ? Look.all[4].name : nil; c.adjust[.contrast] = 0.2; c.adjust[.exposure] = 0.1; if n > 0 { c.transition = nil } }
        for i in usual.clips.indices.dropLast() { usual.clips[i].transition = TransitionRef(name: "Dissolve", duration: 0.3) }
        usual.texts = [TextItem(text: "A summer trip", start: 0.3, duration: 3), TextItem(text: "to the sea", start: 3.5, duration: 3)]
        usual.effects = [EffectItem(name: "Bloom", start: 1, duration: 4)]
        var busy = filled([person, a], 6) { _, c in c.adjust[.blurAmount] = 0.6; c.adjust[.clarity] = 0.4 }
        var small = clip(photo); small.start = 0.5; small.sourceDuration = 5; small.transform.scale = 0.35; busy.overlays = [small]
        busy.effects = [EffectItem(name: "Bloom", start: 0, duration: 6), EffectItem(name: "Glitch", start: 1, duration: 3, lane: 1)]
        busy.texts = [TextItem(text: "Busy", start: 0, duration: 6)]
        return (f, plain, usual, busy)
    }

    /// What each step of an export costs by itself.
    static func exportParts(_ m: URL) async throws {
        let (f, plain, usual, busy) = try await samples(m)
        defer { try? FileManager.default.removeItem(at: f) }
        for (name, p, short) in [("plain", plain, 1080), ("busy", busy, 1080), ("usual 4K", usual, 2160)] { say("INFO  \(name), each part alone: " + (try await limits(p, f, short: short))) }
        // How long one picture waits for its small copy, while larger ones are drawn and while nothing else is.
        let small: String = await Task.detached {
            let size = CGSize(width: 1080, height: 1920), i = CIImage(cgImage: SceneRenderer.still(busy.overlays[0].media.file, in: f).flatMap { SceneRenderer.context.createCGImage($0, from: $0.extent) }!)
            let heavy = i.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: ["inputRadius": 60]).applyingFilter("CIBokehBlur", parameters: ["inputRadius": 20]).cropped(to: CGRect(origin: .zero, size: size))
            func copies(_ busy: Bool) -> Double {
                var b: CVPixelBuffer?, t = 0.0
                CVPixelBufferCreate(nil, 1080, 1920, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &b)
                for _ in 0..<12 {
                    let going = busy ? try? SceneRenderer.context.startTask(toRender: heavy, to: CIRenderDestination(pixelBuffer: b!)) : nil, a = Date()
                    _ = PersonCutout.small(i, side: 512)
                    t += Date().timeIntervalSince(a)
                    _ = try? going?.waitUntilCompleted()
                }
                return t * 1000 / 12
            }
            _ = copies(true)
            return String(format: "small copy %.1f ms alone, %.1f ms beside a large picture", copies(false), copies(true))
        }.value
        say("INFO  " + small)
        // Finding people, the quick way and the careful way.
        let u = m.appendingPathComponent("person.mp4"), g = AVAssetImageGenerator(asset: AVURLAsset(url: u))
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; g.appliesPreferredTrackTransform = true
        var frames: [CGImage] = []
        for n in 0..<12 { frames.append(try await g.image(at: CMTime(value: Int64(n), timescale: 30)).image) }
        let pictures = frames
        let said: [String] = await Task.detached {
            [false, true].map { fine in
                let cutter = PersonCutout()
                var took: [Double] = [], last: CIImage?
                for p in pictures { let b = Date(); last = cutter.cut(CIImage(cgImage: p), still: nil, fine: fine); took.append(Date().timeIntervalSince(b) * 1000) }
                if let last, let i = SceneRenderer.context.createCGImage(last.composited(over: CIImage(color: .init(red: 0.1, green: 0.7, blue: 0.3)).cropped(to: last.extent)), from: last.extent) { try? UIImage(cgImage: i).pngData()?.write(to: URL.documentsDirectory.appendingPathComponent("cut-\(fine ? "careful" : "quick").png")) }
                return String(format: "%@ %.0f ms at first, then %.1f ms", fine ? "careful" : "quick", took[0], took.dropFirst(2).reduce(0, +) / Double(took.count - 2))
            }
        }.value
        say("INFO  person cutout: " + said.joined(separator: ", "))
    }

    static func exportSpeed(_ m: URL) async throws {
        let (f, plain, usual, busy) = try await samples(m)
        let ways: [(String, Bool)] = [("Apple's reader", false), ("our own", true)]
        defer { Exporter.press = true }
        var files: [String: URL] = [:], rates: [String: [Double]] = [:]
        for (name, p, short) in [("plain", plain, 1080), ("usual", usual, 1080), ("busy", busy, 1080), ("usual 4K", usual, 2160)] {
            for (way, press) in ways {
                Exporter.press = press
                var s = ExportSettings(); s.shortSide = short
                let gauge = try await Gauge.read(p, folder: f, settings: s)
                let began = Date(), u = try await Exporter().video(p, folder: f, settings: s, gauge: gauge) { _ in }, took = Date().timeIntervalSince(began)
                rates[name, default: []].append(p.duration * 30 / took)
                files["\(name) \(way)"] = u
            }
            say("INFO  export \(name.padding(toLength: 9, withPad: " ", startingAt: 0)) \(String(format: "%.1f s", p.duration)): " + zip(ways, rates[name]!).map { String(format: "%@ %.0f frames a second (%.1f× real time)", $0.0.0, $0.1, $0.1 / 30) }.joined(separator: ", "))
        }
        say("INFO  heat: \(["none", "fair", "serious", "critical"][min(ProcessInfo.processInfo.thermalState.rawValue, 3)])")
        // The size that is promised before is about the size that comes out.
        var off: [String] = [], wrong = false
        for (name, p) in [("plain", plain), ("usual", usual), ("busy", busy)] {
            let began = Date(), g = try await Gauge.read(p, folder: f, settings: ExportSettings()), took = Date().timeIntervalSince(began)
            let v = AVURLAsset(url: files["\(name) our own"]!), real = Double(try await v.loadTracks(withMediaType: .video)[0].load(.estimatedDataRate))
            off.append(String(format: "%@ %.1f promised, %.1f made (quality %.2f, %@, found in %.2f s)", name, g.rate / 1_000_000, real / 1_000_000, g.level ?? 0, g.deep ? "ten bits" : "eight bits", took))
            if !(0.6...1.6).contains(real / g.rate) || !g.deep || g.level == nil { wrong = true }
        }
        check("the size is known before", !wrong, off.joined(separator: ", ") + " Mbit/s")
        // The same pictures whichever way they were made.
        var worst = 0.0, at = ""
        for (name, p) in [("plain", plain), ("usual", usual), ("busy", busy)] {
            var frames: [[CGImage]] = []
            for (way, _) in ways {
                let g = AVAssetImageGenerator(asset: AVURLAsset(url: files["\(name) \(way)"]!)); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; g.appliesPreferredTrackTransform = true
                var out: [CGImage] = []
                for t in Self.moments(p) { out.append(try await g.image(at: cm(t)).image) }
                frames.append(out)
            }
            for w in 1..<ways.count { for (i, t) in Self.moments(p).enumerated() { let d = diff(frames[w][i], frames[0][i]); if d > worst { worst = d; at = "\(name) at \(t) s" } } }
        }
        check("faster ways of writing give the same picture", worst < 1.2, String(format: "largest difference %.2f of 255 (%@)", worst, at))
        check("export got no slower", rates.allSatisfy { $0.value.last! > $0.value.first! * 0.95 }, rates.map { String(format: "%@ %.0f to %.0f", $0.key, $0.value.first!, $0.value.last!) }.joined(separator: ", "))
        try? FileManager.default.removeItem(at: f)
        for u in files.values { try? FileManager.default.removeItem(at: u) }
    }
}
#endif
