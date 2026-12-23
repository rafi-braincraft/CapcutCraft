#if DEBUG
import AVFoundation
import CoreImage
import Speech
import UIKit

/// Development checks, run with `-selftest` or `-demo` and `-media <folder>` launch arguments.
/// Results go to Documents/selftest.txt.
@MainActor enum SelfTest {
    private static var log: [String] = []
    private static let out = URL.documentsDirectory.appendingPathComponent("selftest.txt")
    private static func say(_ s: String) { log.append(s); try? log.joined(separator: "\n").write(to: out, atomically: true, encoding: .utf8) }
    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") { say("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  [\(detail)]")") }

    static func runIfAsked(_ store: ProjectStore, open: (Project) -> Void) async {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-media"), i + 1 < args.count else { return }
        // A bare name means a folder in Documents, which is how clips reach a real device.
        let media = args[i + 1].hasPrefix("/") ? URL(fileURLWithPath: args[i + 1]) : URL.documentsDirectory.appendingPathComponent(args[i + 1])
        if args.contains("-demo") { do { open(try await demo(store, media, photo: args.contains("-photo"))) } catch { say("demo failed: \(error)") } }
        guard args.contains("-selftest") else { return }
        log = []
        let began = Date()
        // `-only name` runs one group by itself, for timing.
        let only = args.firstIndex(of: "-only").map { args[$0 + 1] }
        @Sendable @MainActor func go(_ n: String, _ f: @escaping @MainActor @Sendable () async throws -> Void) async { if only == nil || only == n { await group(n, f) } }
        async let a: Void = go("render") { try await render(media) }
        async let c: Void = go("audio") { try await audio(media) }
        async let d: Void = go("editor") { try await editor(store, media) }
        async let e: Void = go("styles") { try await styles(media) }
        _ = await (a, c, d, e)
        await go("preview") { try await preview(store, media) }
        await go("export") { try await export(media) }
        await go("captions") { try await captions(media) }
        say(String(format: "DONE in %.1fs, %d failed", Date().timeIntervalSince(began), log.filter { $0.hasPrefix("FAIL") }.count))
    }

    private static func group(_ name: String, _ f: () async throws -> Void) async {
        let t = Date()
        do { try await f() } catch { check(name + " threw", false, "\(error)") }
        say(String(format: "----  %@ %.1fs", name, Date().timeIntervalSince(t)))
    }

    private static func temp() throws -> URL {
        let u = URL.temporaryDirectory.appendingPathComponent("st-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    private static func clip(_ m: MediaRef) -> Clip { Clip(media: m, sourceDuration: m.kind == .image ? 3 : m.duration) }

    /// Colour at a fractional position, top-left origin.
    static func pixel(_ i: CGImage, _ x: Double, _ y: Double) -> (Int, Int, Int) {
        var p = [UInt8](repeating: 0, count: 4)
        let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .none
        c.draw(i, in: CGRect(x: -x * Double(i.width), y: -(1 - y) * Double(i.height), width: Double(i.width), height: Double(i.height)))
        return (Int(p[0]), Int(p[1]), Int(p[2]))
    }
    private static func isRed(_ p: (Int, Int, Int)) -> Bool { p.0 > 180 && p.1 < 80 && p.2 < 80 }
    private static func isGreen(_ p: (Int, Int, Int)) -> Bool { p.1 > 180 && p.0 < 110 && p.2 < 90 }
    private static func isBlack(_ p: (Int, Int, Int)) -> Bool { p.0 < 25 && p.1 < 25 && p.2 < 25 }
    private static func frame(_ url: URL, _ t: Double) async throws -> CGImage {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero; g.appliesPreferredTrackTransform = true
        return try await g.image(at: cm(t)).image
    }
    private static func rms(_ s: [Float], _ r: Range<Double>, _ rate: Double) -> Double {
        let a = max(0, Int(r.lowerBound * rate)), b = min(s.count, Int(r.upperBound * rate))
        guard b > a else { return 0 }
        return sqrt(s[a..<b].reduce(0.0) { $0 + Double($1) * Double($1) } / Double(b - a))
    }
    private static func pixels(_ i: CGImage) -> [UInt8] {
        let n = 240
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let c = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(i, in: CGRect(x: 0, y: 0, width: n, height: n))
        return px
    }
    /// Mean absolute difference per channel, 0...255.
    private static func diff(_ a: CGImage, _ b: CGImage) -> Double {
        let p = pixels(a), q = pixels(b)
        var t = 0
        p.withUnsafeBufferPointer { x in q.withUnsafeBufferPointer { y in for i in 0..<x.count { t += abs(Int(x[i]) - Int(y[i])) } } }
        return Double(t) / Double(p.count)
    }
    private static func sheet(_ name: String, _ tiles: [(String, CGImage)]) {
        let cols = 8, w = 150.0, rows = (tiles.count + cols - 1) / cols
        let r = UIGraphicsImageRenderer(size: CGSize(width: Double(cols) * w, height: Double(rows) * (w + 16)), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
        let d = r.jpegData(withCompressionQuality: 0.85) { _ in
            for (n, t) in tiles.enumerated() {
                let x = Double(n % cols) * w, y = Double(n / cols) * (w + 16)
                UIImage(cgImage: t.1).draw(in: CGRect(x: x, y: y, width: w - 2, height: w - 2))
                (t.0 as NSString).draw(at: CGPoint(x: x + 2, y: y + w - 1), withAttributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.white])
            }
        }
        try? d.write(to: URL.documentsDirectory.appendingPathComponent("\(name).jpg"))
    }

    private static func render(_ m: URL) async throws {
        let f = try temp()
        let green = try await MediaKit.add(m.appendingPathComponent("green.mp4"), to: f), photo = try await MediaKit.add(m.appendingPathComponent("photo.jpg"), to: f), a = try await MediaKit.add(m.appendingPathComponent("a.mp4"), to: f)
        var p = Project()
        p.ratio = .r1x1
        p.clips = [clip(a)]
        func shot(_ q: Project, _ t: Double = 0.5) async throws -> CGImage { try await Exporter.still(q, folder: f, at: t, short: 480) }
        var i = try await shot(p)
        check("fit: red centre, black bars", isRed(pixel(i, 0.5, 0.5)) && isBlack(pixel(i, 0.5, 0.05)), "\(pixel(i, 0.5, 0.5)) \(pixel(i, 0.5, 0.05))")
        p.clips[0].fill = true
        i = try await shot(p); check("fill covers canvas", isRed(pixel(i, 0.5, 0.03)))
        p.clips[0].fill = false; p.clips[0].transform.y = 0.3
        i = try await shot(p); check("moves down for positive y", isRed(pixel(i, 0.5, 0.95)) && isBlack(pixel(i, 0.5, 0.2)))
        p.clips[0].transform = Transform2D(rotation: 90)
        i = try await shot(p); check("rotates", isRed(pixel(i, 0.5, 0.05)) && isBlack(pixel(i, 0.05, 0.5)))
        p.clips[0].transform = Transform2D()
        p.clips[0].addKeyframe(Transform2D(x: -0.5), at: 0); p.clips[0].addKeyframe(Transform2D(x: 0.5), at: 1.5)
        let k0 = try await shot(p, 0.02), k1 = try await shot(p, 1.6)
        check("keyframes move clip", isRed(pixel(k0, 0.1, 0.5)) && isBlack(pixel(k0, 0.9, 0.5)) && isBlack(pixel(k1, 0.1, 0.5)) && isRed(pixel(k1, 0.9, 0.5)))
        p.clips[0].keyframes = []
        p.clips[0].fill = true
        p.clips[0].mask = MaskSettings(shape: .circle, size: 0.5, feather: 0)
        i = try await shot(p); check("circle mask", isRed(pixel(i, 0.5, 0.5)) && isBlack(pixel(i, 0.05, 0.05)))
        p.clips[0].mask.inverted = true
        i = try await shot(p); check("inverted mask", isBlack(pixel(i, 0.5, 0.5)) && isRed(pixel(i, 0.05, 0.05)))
        p.clips[0].mask = MaskSettings()
        var o = clip(green); o.fill = true; o.chroma = ChromaKey(color: RGBA(r: 0, g: 1, b: 0))
        p.overlays = [o]
        i = try await shot(p)
        let centre = pixel(i, 0.5, 0.5)
        check("chroma key: subject kept, green gone", centre.2 > 180 && centre.0 < 90 && isRed(pixel(i, 0.05, 0.05)), "\(centre) \(pixel(i, 0.05, 0.05))")
        p.overlays[0].chroma = nil; p.overlays[0].transform.opacity = 0.5
        i = try await shot(p); let half = pixel(i, 0.05, 0.05); check("overlay at 50% opacity", half.0 > 90 && half.0 < 215 && half.1 > 90 && half.1 < 215, "\(half)")
        p.overlays = []
        var t = TextItem(text: "█", start: 0); t.style.size = 0.4; t.style.color = .white
        p.texts = [t]
        i = try await shot(p); let size = TextRenderer.size(t, canvas: CGSize(width: 480, height: 480)); check("text draws at centre", pixel(i, 0.5, 0.5).2 > 200 && isRed(pixel(i, 0.1, 0.5)), "size \(size)")
        i = try await shot(p, 3.5); check("text gone after its end, cut to green", isGreen(pixel(i, 0.5, 0.5)), "\(pixel(i, 0.5, 0.5))")

        // Every effect, look, transition and animation must change the picture.
        let detail = try await MediaKit.add(m.appendingPathComponent("detail.jpg"), to: f)
        var q = Project(); q.ratio = .r1x1; q.clips = [clip(detail)]; q.clips[0].fill = true
        let ref = try await shot(q), base = CIImage(cgImage: ref)
        func made(_ c: CIImage) -> CGImage { SceneRenderer.context.createCGImage(c, from: base.extent)! }
        var dead: [String] = [], tiles: [(String, CGImage)] = []
        for n in Effects.groups.flatMap(\.1) {
            let v = [0.12, 0.37, 0.8].map { made(Effects.apply(n, to: base, time: $0, amount: 0.8)) }
            if v.allSatisfy({ diff($0, ref) < 0.5 }) { dead.append(n) }
            tiles.append((n, v[1]))
        }
        let flat = tiles.filter { t in let p = pixels(t.1); return stride(from: 0, to: p.count, by: 4).allSatisfy { abs(Int(p[$0]) - Int(p[0])) < 4 } }.map(\.0)
        check("no effect wipes out the picture", flat.isEmpty, flat.joined(separator: ", "))
        check("all \(tiles.count) effects change the picture", dead.isEmpty, dead.joined(separator: ", ")); sheet("effects", tiles)
        tiles = Look.all.map { ($0.name, made(ColorEngine.look(base, $0.name, 1))) }
        dead = tiles.filter { diff($0.1, ref) < 0.5 }.map(\.0)
        check("all \(tiles.count) looks change the picture", dead.isEmpty, dead.joined(separator: ", ")); sheet("looks", tiles)
        tiles = AdjustKey.allCases.map { k in var a = Adjustments(); a[k] = 0.6; return (k.rawValue, made(ColorEngine.adjust(base, a, time: 0.3))) }
        dead = tiles.filter { diff($0.1, ref) < 0.3 }.map(\.0)
        check("all \(tiles.count) adjustments change the picture", dead.isEmpty, dead.joined(separator: ", ")); sheet("adjust", tiles)
        let other = made(base.apply("CIHueAdjust", ["inputAngle": 2.2]).oriented(.upMirrored)), second = CIImage(cgImage: other)
        dead = []; tiles = []; var ends: [String] = []
        for n in Transitions.groups.flatMap(\.1) {
            let v = [0.0, 0.5, 1.0].map { made(Transitions.apply(n, from: base, to: second, progress: $0, rect: base.extent)) }
            if diff(v[1], ref) < 0.5 || (diff(v[1], other) < 0.5) { dead.append(n) }
            if diff(v[0], ref) > 6 { ends.append(n + String(format: " start %.0f", diff(v[0], ref))) }
            if diff(v[2], other) > 6 { ends.append(n + String(format: " end %.0f", diff(v[2], other))) }
            tiles.append((n, made(Transitions.apply(n, from: base, to: second, progress: 0.4, rect: base.extent))))
        }
        check("all \(tiles.count) transitions blend at the middle", dead.isEmpty, dead.joined(separator: ", "))
        check("transitions start on A and end on B", ends.isEmpty, ends.joined(separator: ", ")); sheet("transitions", tiles)
        dead = []
        var g = Project(); g.ratio = .r1x1; g.background.color = RGBA(r: 0.1, g: 0.1, b: 0.4); g.clips = [clip(photo)]
        let plain = try await shot(g, 0.12)
        for n in Animations.entrances + Animations.loops where n != "Typewriter" {
            var z = g
            if Animations.loops.contains(n) { z.clips[0].animLoop = AnimationRef(name: n, duration: 1) } else { z.clips[0].animIn = AnimationRef(name: n, duration: 1) }
            var moved = false
            for at in [0.12, 0.3, 0.7] where !moved { moved = diff(try await shot(z, at), plain) > 0.5 }
            if !moved { dead.append(n) }
        }
        check("all animations move", dead.isEmpty, dead.joined(separator: ", "))
        dead = []; tiles = []
        for b in BlendMode.allCases {
            var z = q; var o = clip(photo); o.fill = true; o.blend = b; z.overlays = [o]
            tiles.append((b.title, try await shot(z)))
            if b != .normal, diff(tiles.last!.1, tiles[0].1) < 0.5 { dead.append(b.rawValue) }
        }
        check("all blend modes differ from normal", dead.isEmpty, dead.joined(separator: ", ")); sheet("blends", tiles)
        tiles = TextPreset.all.map { p in var t = TextItem(text: "Hello there", start: 0, style: p.style); t.style.size = 0.2; t.words = [CaptionWord(text: "Hello", start: 0, end: 1), CaptionWord(text: "there", start: 1, end: 2)]; var z = q; z.texts = [t]
            return (p.id, SceneRenderer.context.createCGImage(SceneRenderer().render(RenderScene(project: z, folder: f), at: 0.4, size: CGSize(width: 480, height: 480)) { _ in nil }, from: CGRect(x: 0, y: 0, width: 480, height: 480))!) }
        sheet("text", tiles)
    }

    private static func export(_ m: URL) async throws {
        let f = try temp()
        let a = try await MediaKit.add(m.appendingPathComponent("a.mp4"), to: f), b = try await MediaKit.add(m.appendingPathComponent("b.mp4"), to: f)
        var p = Project()
        p.ratio = .r9x16
        p.clips = [clip(a), clip(b)]
        p.clips[0].transition = TransitionRef(name: "Dissolve", duration: 1)
        p.clips[1].speed = 2
        var t = TextItem(text: "Hello", start: 0.5); t.animIn = AnimationRef(name: "Typewriter", duration: 1); p.texts = [t]
        p.effects = [EffectItem(name: "RGB split", start: 1, duration: 2)]
        check("probe", abs(a.duration - 4) < 0.1 && a.hasAudio && b.width == 720 && b.height == 1280, "\(a.duration) \(b.width)x\(b.height)")
        check("project length with transition and 2x", abs(p.duration - 6) < 0.1, "\(p.duration)")
        var s = ExportSettings(); s.shortSide = 720; s.fps = 30
        let t0 = Date(), url = try await Exporter().video(p, folder: f, settings: s) { _ in }
        let took = Date().timeIntervalSince(t0), asset = AVURLAsset(url: url)
        let d = try await asset.load(.duration).seconds, v = try await asset.loadTracks(withMediaType: .video)[0], size = try await v.load(.naturalSize), fps = try await v.load(.nominalFrameRate)
        check("export 720p", abs(d - p.duration) < 0.12 && size == CGSize(width: 720, height: 1280) && abs(fps - 30) < 0.5, String(format: "%.2fs of video in %.1fs, %@, %.1f fps", d, took, "\(size)", fps))
        let e0 = try await frame(url, 0.2); check("exported frame 0.2s is red", isRed(pixel(e0, 0.5, 0.5)), "\(pixel(e0, 0.5, 0.5))")
        let e1 = try await frame(url, 0); check("very first frame is red", isRed(pixel(e1, 0.5, 0.5)), "\(pixel(e1, 0.5, 0.5))")
        let sound = try await AudioLab.samples(url, rate: 8000)
        check("export has sound", rms(sound, 0.3..<1.5, 8000) > 0.02, String(format: "%.3f", rms(sound, 0.3..<1.5, 8000)))
        // Cut-only timeline: check the cut lands on time, and reverse order, freeze curve length.
        var c = Project(); c.clips = [clip(a)]; c.clips[0].speedCurve = SpeedCurve.presets[0]
        s.hevc = false; s.shortSide = 480; s.fps = 24
        let cu = try await Exporter().video(c, folder: f, settings: s) { _ in }
        let cd = try await AVURLAsset(url: cu).load(.duration).seconds
        check("speed curve export length", abs(cd - c.duration) < 0.15, String(format: "%.2f vs %.2f", cd, c.duration))
        let r = try await MediaKit.reverse(a, from: 0, length: 4, in: f) { _ in }
        let r0 = try await MediaKit.frame(r, at: 0.3, in: f), r1 = try await MediaKit.frame(r, at: 3.6, in: f)
        check("reverse swaps start and end", isGreen(pixel(r0, 0.5, 0.5)) && isRed(pixel(r1, 0.5, 0.5)) && abs(r.duration - 4) < 0.15, "\(pixel(r0, 0.5, 0.5)) \(pixel(r1, 0.5, 0.5)) \(r.duration)")
        let g = try await Exporter().gif(c, folder: f) { _ in }
        let src = CGImageSourceCreateWithURL(g as CFURL, nil)!
        check("gif", CGImageSourceGetCount(src) > 10, "\(CGImageSourceGetCount(src)) frames")
        let ex = Exporter()
        let job = Task { try await ex.video(p, folder: f, settings: ExportSettings()) { _ in } }
        try await Task.sleep(for: .milliseconds(300)); ex.cancel()
        let c0 = Date()
        do { _ = try await job.value; check("cancel export", false, "finished anyway") } catch { check("cancel export", Date().timeIntervalSince(c0) < 3 && error is CancellationError, "\(error)") }
    }

    private static func audio(_ m: URL) async throws {
        let f = try temp()
        let b = try await MediaKit.add(m.appendingPathComponent("b.mp4"), to: f), sp = try await MediaKit.add(m.appendingPathComponent("speech.mp4"), to: f)
        let x = try await MediaKit.extractAudio(b.file, in: f, name: "x")
        check("extract audio", x.kind == .audio && abs(x.duration - 6) < 0.2, "\(x.duration)")
        let beats = try await AudioLab.beats(f.appendingPathComponent(x.file)), gaps = zip(beats.dropFirst(), beats).map { $0 - $1 }.sorted()
        check("beats at 120 bpm", beats.count >= 8 && abs((gaps.isEmpty ? 0 : gaps[gaps.count / 2]) - 0.5) < 0.05, "\(beats.count) beats")
        let quiet = try await AudioLab.silences(f.appendingPathComponent(sp.file))
        check("finds the pause", quiet.contains { $0.upperBound - $0.lowerBound > 0.8 }, "\(quiet.map { String(format: "%.1f-%.1f", $0.lowerBound, $0.upperBound) })")
        let raw = try await AudioLab.samples(f.appendingPathComponent(x.file), rate: 8000)
        var bad: [String] = []
        for v in AudioLab.voices {
            let r = try await AudioLab.process(sp.file, voice: v, in: f, name: v), s = try await AudioLab.samples(f.appendingPathComponent(r.file), rate: 8000)
            if rms(s, 0..<5, 8000) < 0.003 || abs(r.duration - sp.duration) > 1.5 { bad.append("\(v) rms \(rms(s, 0..<5, 8000)) d \(r.duration)") }
        }
        check("voice effects", bad.isEmpty, bad.joined(separator: "; ")); _ = raw
        bad = []
        for n in AudioLab.sounds {
            let r = try await AudioLab.synth(n, in: f), s = try await AudioLab.samples(f.appendingPathComponent(r.file), rate: 8000)
            if (s.map { abs($0) }.max() ?? 0) < 0.05 { bad.append(n) }
        }
        check("built-in sounds", bad.isEmpty, bad.joined(separator: ", "))
        // Volume and fades reach the export.
        var p = Project(); p.clips = [clip(sp)]; p.clips[0].volume = 0
        let q = try await AudioLab.samples(try await Exporter.soundtrack(p, folder: f), rate: 8000)
        check("muted clip is silent", rms(q, 0..<3, 8000) < 0.0005)
        let tts = try await withTimeout(15) { try await AudioLab.speak("Testing one two three", voice: nil, rate: 0.5, in: f) }
        check("text to speech", tts.duration > 0.8 && tts.duration < 6, "\(tts.duration)s")
    }

    private nonisolated static func withTimeout<T: Sendable>(_ s: Double, _ f: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { g in
            g.addTask { try await f() }
            g.addTask { try await Task.sleep(for: .seconds(s)); throw EngineError("timed out after \(s)s") }
            defer { g.cancelAll() }
            return try await g.next()!
        }
    }

    private static func editor(_ store: ProjectStore, _ m: URL) async throws {
        var p = Project(); p.name = "Self test"
        let f = ProjectStore.folder(p.id)
        let a = try await MediaKit.add(m.appendingPathComponent("a.mp4"), to: f), b = try await MediaKit.add(m.appendingPathComponent("b.mp4"), to: f)
        p.clips = [clip(a), clip(b)]
        try store.save(p)
        let e = EditorModel(project: p, store: store)
        func idle() async throws { for _ in 0..<600 where e.busy != nil { try await Task.sleep(for: .milliseconds(50)) }; if let x = e.alert { check("editor alert", false, x); e.alert = nil } }
        for _ in 0..<100 where e.player.currentItem?.status != .readyToPlay { try await Task.sleep(for: .milliseconds(50)) }
        check("preview ready", e.player.currentItem?.status == .readyToPlay, "\(e.player.currentItem?.error?.localizedDescription ?? "")")
        e.play(); try await Task.sleep(for: .milliseconds(1200)); e.pause()
        check("plays", e.playhead > 0.4, String(format: "%.2f", e.playhead))
        e.scrub(to: 1); e.selection = .clip(p.clips[0].id); e.split()
        check("split keeps length", e.project.clips.count == 3 && abs(e.duration - p.duration) < 0.01, "\(e.project.clips.count) \(e.duration)")
        e.undo(); check("undo", e.project.clips.count == 2); e.redo(); check("redo", e.project.clips.count == 3)
        e.selection = .clip(e.project.clips[0].id); e.deleteSelected(); check("delete ripples", abs(e.duration - (p.duration - 1)) < 0.02, "\(e.duration)")
        e.selection = .clip(e.project.clips[0].id); e.switchTrack(); check("to overlay", e.project.overlays.count == 1 && e.project.clips.count == 1)
        e.switchTrack(); check("back to main", e.project.overlays.isEmpty && e.project.clips.count == 2)
        let first = e.project.clips[0].id; e.moveMain(first, to: 2); check("reorder", e.project.clips.last?.id == first)
        e.selection = .clip(first); e.scrub(to: e.start(of: first) + 0.5); let n = e.project.clips.count, d0 = e.duration; e.freeze(); try await idle(); check("freeze adds a still", e.project.clips.count > n && e.duration > d0 + 0.5, "\(e.duration - d0)")
        e.selection = .clip(first); e.toggleReverse(); try await idle(); check("reverse clip", e.clip(first)?.forward != nil); e.toggleReverse(); try await idle(); check("un-reverse", e.clip(first)?.forward == nil && e.clip(first)?.media == a)
        e.selection = .clip(e.project.clips.first { $0.media == b }!.id); e.extractAudio(); try await idle(); check("extract to track", e.project.audios.count == 1)
        if let s = e.project.audios.first { e.selection = .audio(s.id); e.detectBeats(); try await idle(); check("beats on item", e.project.audios[0].beats.count > 6, "\(e.project.audios[0].beats.count)")
            e.applyVoice("Deep"); try await idle(); check("voice on item", e.project.audios[0].voice == "Deep") }
        e.addText("Hi"); check("add text", e.project.texts.count == 1 && e.selectedText != nil)
        e.scrub(to: e.start(of: e.project.texts[0].id)); e.place("x") { $0.x = 0.2 }; e.toggleKeyframe(); e.scrub(to: e.playhead + 1); e.place("x") { $0.x = -0.2 }
        check("editing after a keyframe adds one", e.project.texts[0].keyframes.count == 2, "\(e.project.texts[0].keyframes.count)")
        e.duplicateSelected(); check("duplicate text", e.project.texts.count == 2)
        e.addLayer(.effect, "Glitch"); check("effect layer", e.project.effects.count == 1)
        e.addSound("Pop"); try await idle(); check("add sound", e.project.audios.count == 2)
        // Transcript editing with known word times.
        e.change { p in
            p.texts = Captioner.lines([("um", 0.2, 0.5), ("hello", 0.6, 1.0), ("there.", 1.1, 1.5), ("New", 2.5, 2.8), ("line", 2.9, 3.2)].map { CaptionWord(text: $0.0, start: $0.1, end: $0.2) }, style: TextStyle())
        }
        check("caption lines break at sentences", e.project.texts.map(\.text) == ["um hello there.", "New line"], "\(e.project.texts.map(\.text))")
        let long = e.duration; e.removeWords([0])
        check("cutting a word shortens the video", e.duration < long - 0.2 && e.duration > long - 0.7, String(format: "%.2f", long - e.duration))
        check("transcript follows the cut", e.transcript.map(\.text) == ["hello", "there.", "New", "line"] && e.transcript[0].start < 0.45, "\(e.transcript.map { "\($0.text)@\(String(format: "%.2f", $0.start))" })")
        let want = e.project
        try await Task.sleep(for: .seconds(1.5)); e.close(); store.reload()
        let saved = store.projects.first { $0.id == p.id }
        check("saved and reloaded", saved?.clips == want.clips && saved?.texts == want.texts && saved?.audios == want.audios)
        if let s = saved { try store.duplicate(s); check("duplicate project", store.projects.filter { $0.name.hasPrefix("Self test") }.count == 2) }
        for x in store.projects where x.name.hasPrefix("Self test") { store.delete(x) }
        check("delete project", !FileManager.default.fileExists(atPath: f.path))
    }

    /// Frames the live player really hands to the screen. Export alone can't show this.
    private static func preview(_ store: ProjectStore, _ m: URL) async throws {
        for kind in ["video", "photo", "mixed", "title only over photo"] {
            var p = Project(); p.name = "Self test"
            let f = ProjectStore.folder(p.id)
            defer { try? FileManager.default.removeItem(at: f) }
            let a = try await MediaKit.add(m.appendingPathComponent("a.mp4"), to: f), i = try await MediaKit.add(m.appendingPathComponent("detail.jpg"), to: f)
            p.isPhoto = kind == "photo"
            p.clips = kind == "video" ? [clip(a)] : kind == "mixed" ? [clip(i), clip(a), clip(i)] : [clip(i)]
            if kind.hasPrefix("title") { p.texts = [TextItem(text: "Hi", start: 0)] }
            let e = EditorModel(project: p, store: store), out = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            for _ in 0..<100 where e.player.currentItem?.status != .readyToPlay && e.player.currentItem?.status != .failed { try await Task.sleep(for: .milliseconds(50)) }
            e.player.currentItem?.add(out)
            e.play(); try await Task.sleep(for: .seconds(1))
            var lit = false
            for _ in 0..<60 where !(lit && e.playhead > 0.3) {
                if e.usesPump { if let g = e.frame { let c = pixel(g, 0.5, 0.35); lit = c.0 + c.1 + c.2 > 60 } }
                else if let b = out.copyPixelBuffer(forItemTime: e.player.currentTime(), itemTimeForDisplay: nil), let g = SceneRenderer.context.createCGImage(CIImage(cvPixelBuffer: b), from: CIImage(cvPixelBuffer: b).extent) {
                    let c = pixel(g, 0.5, 0.35); lit = c.0 + c.1 + c.2 > 60
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            check("live preview shows \(kind)\(e.usesPump ? " (fallback)" : "")", lit && e.playhead > 0.3 && e.player.currentItem?.status == .readyToPlay, e.player.currentItem?.error?.localizedDescription ?? "")
            e.close()
        }
    }

    private static func styles(_ m: URL) async throws {
        let id = UUID(), f = ProjectStore.folder(id)
        defer { try? FileManager.default.removeItem(at: f) }
        var media: [MediaRef] = []
        for n in ["a.mp4", "b.mp4", "photo.jpg"] { media.append(try await MediaKit.add(m.appendingPathComponent(n), to: f)) }
        for s in EditStyle.all {
            var p = Project(); p.id = id
            try await s.apply(to: media, title: "Hello", in: &p)
            let i = try await Exporter.still(p, folder: f, at: p.duration / 3, short: 240)
            check("style \(s.name)", p.duration > 1 && !p.clips.isEmpty && i.width > 0 && p.mediaFiles.allSatisfy { FileManager.default.fileExists(atPath: f.appendingPathComponent($0).path) }, String(format: "%d clips, %.1fs, %d sounds", p.clips.count, p.duration, p.audios.count))
        }
    }

    private static func captions(_ m: URL) async throws {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized || ProcessInfo.processInfo.arguments.contains("-ask") else { say("SKIP  captions: speech permission is \(SFSpeechRecognizer.authorizationStatus().rawValue)"); return }
        let w = try await withTimeout(25) { try await Captioner.words(in: m.appendingPathComponent("speech.mp4"), locale: Locale(identifier: "en-US")) }
        let l = try await withTimeout(25) { try await Captioner.words(in: m.appendingPathComponent("long.m4a"), locale: Locale(identifier: "en-US")) }
        let said = l.map { $0.text.lowercased() }.joined(separator: " ")
        check("captions keep every sentence", ["channel", "today", "camera", "button"].allSatisfy { said.contains($0) } && zip(l, l.dropFirst()).allSatisfy { $0.start <= $1.start }, l.map { "\($0.text)@\(String(format: "%.1f", $0.start))" }.joined(separator: " "))
        check("captions", w.contains { $0.text.lowercased().contains("channel") }, w.map(\.text).joined(separator: " "))
    }

    private static func demo(_ store: ProjectStore, _ m: URL, photo: Bool) async throws -> Project {
        var p = Project(); p.name = photo ? "Demo photo" : "Demo"
        for old in store.projects where old.name == p.name { store.delete(old) }
        let f = ProjectStore.folder(p.id)
        let i = try await MediaKit.add(m.appendingPathComponent("photo.jpg"), to: f)
        if photo { p.isPhoto = true; p.clips = [clip(i)]; try store.save(p); return p }
        let b = try await MediaKit.add(m.appendingPathComponent("b.mp4"), to: f), s = try await MediaKit.add(m.appendingPathComponent("speech.mp4"), to: f)
        p.ratio = .r9x16
        p.clips = [clip(s), clip(i), clip(b)]
        p.clips[0].fill = true; p.clips[1].fill = true
        p.clips[0].transition = TransitionRef(name: "Dissolve")
        var t = TextItem(text: "Weekend away", start: 0, duration: 4, style: TextPreset.all[4].style); t.transform.y = -0.25; t.animIn = AnimationRef(name: "Pop"); p.texts = [t]
        var o = clip(i); o.start = 1; o.transform = Transform2D(x: 0.15, y: 0.2, scale: 0.5, rotation: -8); o.look = Look.all[4].name; p.overlays = [o]
        let k = try await AudioLab.synth("Lo-fi loop", in: f); p.audios = [AudioItem(media: k, start: 0, sourceDuration: k.duration)]
        p.effects = [EffectItem(name: Effects.groups[2].1[0], start: 2)]
        try store.save(p)
        return p
    }
}
#endif
