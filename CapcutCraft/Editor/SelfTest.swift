#if DEBUG
import AVFoundation
import CoreImage
import os
import Speech
import UIKit

/// Development checks, run with `-selftest` or `-demo` and `-media <folder>` launch arguments.
/// Results go to Documents/selftest.txt.
@MainActor enum SelfTest {
    private static var log: [String] = []
    private static let out = URL.documentsDirectory.appendingPathComponent("selftest.txt")
    static func say(_ s: String) { log.append(s); try? log.joined(separator: "\n").write(to: out, atomically: true, encoding: .utf8) }
    static func check(_ name: String, _ ok: Bool, _ detail: String = "") { say("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  [\(detail)]")") }

    static func runIfAsked(_ store: ProjectStore, open: @escaping (Project?) -> Void, tab: @escaping (Int) -> Void) async {
        let start = sinceLaunch(), args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-media"), i + 1 < args.count else { return }
        // A bare name means a folder in Documents, which is how clips reach a real device.
        let media = args[i + 1].hasPrefix("/") ? URL(fileURLWithPath: args[i + 1]) : URL.documentsDirectory.appendingPathComponent(args[i + 1])
        if let i = args.firstIndex(of: "-tidy") { return tidy(store, media, Set(args[i + 1].split(separator: ",").map(String.init))) }
        if args.contains("-demo") { do { open(try await demo(store, media, photo: args.contains("-photo"))) } catch { say("demo failed: \(error)") } }
        guard args.contains("-selftest") else { return }
        // A phone that locks its screen suspends the app halfway.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        log = []
        let began = Date()
        // `-only name,name` runs just those groups.
        let only = args.firstIndex(of: "-only").map { args[$0 + 1] }
        @Sendable @MainActor func go(_ n: String, _ f: @escaping @MainActor @Sendable () async throws -> Void) async { if only == nil || only!.split(separator: ",").contains(Substring(n)) { await group(n, f) } }
        async let a: Void = go("render") { try await render(media) }
        async let c: Void = go("audio") { try await audio(media) }
        async let d: Void = go("editor") { try await editor(store, media) }
        async let h: Void = go("fx") { try await effectTemplates(media) }
        async let k: Void = go("designs") { try await designs() }
        async let j: Void = go("units") { try await units(store, media) }
        async let e: Void = go("styles") { try await styles(media) }
        _ = await (a, c, d, e, h, k, j)
        await go("craft") { try await craft(media) }
        await go("photo") { try await photoTools(media) }
        await go("refocus") { try await refocus(media) }
        await go("preview") { try await preview(store, media) }
        await go("export") { try await export(media) }
        await go("captions") { try await captions(media) }
        await go("features") { try await features(media) }
        await go("formats") { try await formats(media) }
        await go("long") { try await long(store, media) }
        await go("exportspeed") { try await exportSpeed(media) }
        if only?.contains("exportparts") == true { await go("exportparts") { try await exportParts(media) } }
        if only?.contains("exportquality") == true { await go("exportquality") { try await exportQuality(media) } }
        await go("speed") { try await speed(media) }
        await go("start") { try await playStart(store, media) }
        await go("record") { try await record(store, media) }
        await go("layout") { try await layout(store, media, open: open) }
        await go("panels") { try await panels(store, media, open: open) }
        await go("photoscreens") { try await photoScreens(store, media, open: open) }
        await go("photospeed") { try await photoSpeed(store, media, open: open) }
        if only?.contains("away") == true { await go("away") { try await away(store, media, open: open) } }
        if only?.contains("smooth") == true { say(String(format: "INFO  first screen %.2fs after launch", start)); await go("smooth") { try await smooth(store, media, open: open, tab: tab) } }
        say(String(format: "DONE in %.1fs, %d failed", Date().timeIntervalSince(began), log.filter { $0.hasPrefix("FAIL") }.count))
    }

    /// Removes what test runs left behind: the media folder, contact sheets, "Self test" projects and the project folders named in `ids`.
    private static func tidy(_ store: ProjectStore, _ media: URL, _ ids: Set<String>) {
        let files = FileManager.default, docs = URL.documentsDirectory
        for p in store.projects where p.name.hasPrefix("Self test") || ids.contains(p.id.uuidString) { store.delete(p) }
        for id in ids where UUID(uuidString: id) != nil { try? files.removeItem(at: ProjectStore.root.appendingPathComponent(id)) }
        if media.deletingLastPathComponent().standardizedFileURL == docs.standardizedFileURL { try? files.removeItem(at: media) }
        for f in (try? files.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "jpg" || ["selftest.txt", "faults.txt", "quality", "cut-quick.png", "cut-careful.png"].contains(f.lastPathComponent) { try? files.removeItem(at: f) }
        for f in (try? files.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasPrefix("st-") { try? files.removeItem(at: f) }
        store.reload()
    }

    private static func group(_ name: String, _ f: () async throws -> Void) async {
        let t = Date()
        do { try await f() } catch { check(name + " threw", false, "\(error)") }
        say(String(format: "----  %@ %.1fs", name, Date().timeIntervalSince(t)))
    }

    static func temp() throws -> URL {
        let u = URL.temporaryDirectory.appendingPathComponent("st-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func clip(_ m: MediaRef) -> Clip { Clip(media: m, sourceDuration: m.kind == .image ? 3 : m.duration) }

    /// Colour at a fractional position, top-left origin.
    static func pixel(_ i: CGImage, _ x: Double, _ y: Double) -> (Int, Int, Int) {
        var p = [UInt8](repeating: 0, count: 4)
        let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .none
        c.draw(i, in: CGRect(x: -x * Double(i.width), y: -(1 - y) * Double(i.height), width: Double(i.width), height: Double(i.height)))
        return (Int(p[0]), Int(p[1]), Int(p[2]))
    }
    static func isRed(_ p: (Int, Int, Int)) -> Bool { p.0 > 180 && p.1 < 80 && p.2 < 80 }
    static func isGreen(_ p: (Int, Int, Int)) -> Bool { p.1 > 180 && p.0 < 110 && p.2 < 90 }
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
    nonisolated static func pixels(_ i: CGImage, _ n: Int = 240) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let c = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(i, in: CGRect(x: 0, y: 0, width: n, height: n))
        return px
    }
    /// Mean absolute difference per channel, 0...255.
    /// How solid a picture is on average. Anything but 1 comes out too bright or too dark further on.
    nonisolated static func opacity(_ i: CIImage) -> Double {
        var p = [Float](repeating: 0, count: 4)
        SceneRenderer.context.render(i.apply("CIAreaAverage", ["inputExtent": CIVector(cgRect: i.extent)]), toBitmap: &p, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return Double(p[3])
    }
    nonisolated static func diff(_ a: CGImage, _ b: CGImage) -> Double {
        let p = pixels(a), q = pixels(b)
        var t = 0
        p.withUnsafeBufferPointer { x in q.withUnsafeBufferPointer { y in for i in 0..<x.count { t += abs(Int(x[i]) - Int(y[i])) } } }
        return Double(t) / Double(p.count)
    }
    /// Share of pixels that visibly changed. Fairer than the mean for thin frames and scattered particles.
    nonisolated static func changed(_ a: CGImage, _ b: CGImage) -> Double {
        let p = pixels(a), q = pixels(b)
        var n = 0
        p.withUnsafeBufferPointer { x in q.withUnsafeBufferPointer { y in
            for i in stride(from: 0, to: x.count, by: 4) where max(abs(Int(x[i]) - Int(y[i])), abs(Int(x[i + 1]) - Int(y[i + 1])), abs(Int(x[i + 2]) - Int(y[i + 2]))) > 20 { n += 1 }
        } }
        return Double(n * 4) / Double(p.count)
    }
    /// Runs `work` over `items` on several cores and keeps the order.
    nonisolated static func spread<T: Sendable, R: Sendable>(_ items: [T], _ work: @escaping @Sendable (T) -> R) async -> [R] {
        let size = max(1, (items.count + 5) / 6)
        return await withTaskGroup(of: (Int, [R]).self) { g in
            for from in stride(from: 0, to: items.count, by: size) {
                let part = Array(items[from..<min(from + size, items.count)])
                g.addTask { (from, part.map(work)) }
            }
            var out: [(Int, [R])] = []
            for await r in g { out.append(r) }
            return out.sorted { $0.0 < $1.0 }.flatMap(\.1)
        }
    }
    static func sheet(_ name: String, _ tiles: [(String, CGImage)]) {
        let cols = 8, w = 150.0, rows = (tiles.count + cols - 1) / cols
        let r = UIGraphicsImageRenderer(size: CGSize(width: Double(cols) * w, height: Double(rows) * (w + 16)), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
        let d = r.jpegData(withCompressionQuality: 0.85) { c in
            UIColor.black.setFill(); c.fill(r.format.bounds)
            for (n, t) in tiles.enumerated() {
                let x = Double(n % cols) * w, y = Double(n / cols) * (w + 16)
                UIImage(cgImage: t.1).draw(in: CGRect(x: x, y: y, width: w - 2, height: w - 2))
                (t.0 as NSString).draw(at: CGPoint(x: x + 2, y: y + w - 1), withAttributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.white])
            }
        }
        try? d.write(to: URL.documentsDirectory.appendingPathComponent("\(name).jpg"))
    }

    private static func twice(_ names: [String]) -> String { Dictionary(grouping: names, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted().joined(separator: ", ") }
    /// Several moments of each thing side by side, in pages that are small enough to read.
    private static func strips(_ name: String, _ rows: [(String, [CGImage])], across: Int = 12, cell w: Double = 100) {
        let each = across / max(rows.first?.1.count ?? 1, 1), page = each * 14
        for (n, from) in stride(from: 0, to: rows.count, by: page).enumerated() {
            let part = rows[from..<min(from + page, rows.count)], count = Double(part.first?.1.count ?? 1)
            let r = UIGraphicsImageRenderer(size: CGSize(width: Double(across) * w, height: Double((part.count + each - 1) / each) * (w + 15)), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
            let d = r.jpegData(withCompressionQuality: 0.85) { c in
                UIColor.black.setFill(); c.fill(r.format.bounds)
                for (i, row) in part.enumerated() {
                    let x = Double(i % each) * w * count, y = Double(i / each) * (w + 15)
                    for (j, g) in row.1.enumerated() { UIImage(cgImage: g).draw(in: CGRect(x: x + Double(j) * w, y: y, width: w - 2, height: w - 2)) }
                    (row.0 as NSString).draw(at: CGPoint(x: x + 2, y: y + w - 2), withAttributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.white])
                }
            }
            try? d.write(to: URL.documentsDirectory.appendingPathComponent("\(name)-\(n + 1).jpg"))
        }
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
        var dead: [String] = [], tiles: [(String, CGImage)] = [], thin: [String] = []
        func solid(_ n: String, _ i: CIImage) { let a = opacity(i); if abs(a - 1) > 0.02 { thin.append(n + String(format: " %.2f", a)) } }
        for n in Effects.groups.flatMap(\.1) + Overlays.particles + Overlays.frames + Overlays.washes {
            let v = [0.12, 0.37, 0.8].map { made(Effects.apply(n, to: base, time: $0, amount: 0.8)) }
            solid(n, Effects.apply(n, to: base, time: 0.37, amount: 0.8))
            // Thin lines change few pixels a lot, a soft blur changes many a little; either counts.
            if v.allSatisfy({ changed($0, ref) < 0.002 && diff($0, ref) < 0.5 }) { dead.append(n) }
            tiles.append((n, v[1]))
        }
        let flat = tiles.filter { t in let p = pixels(t.1); return stride(from: 0, to: p.count, by: 4).allSatisfy { abs(Int(p[$0]) - Int(p[0])) < 4 } }.map(\.0)
        check("no effect wipes out the picture", flat.isEmpty, flat.joined(separator: ", "))
        check("all \(tiles.count) effects change the picture", dead.isEmpty, dead.joined(separator: ", ")); sheet("effects", tiles)
        tiles = Look.all.map { ($0.name, made(ColorEngine.look(base, $0.name, 1))) }
        dead = tiles.filter { diff($0.1, ref) < 0.5 }.map(\.0)
        check("all \(tiles.count) looks change the picture", dead.isEmpty, dead.joined(separator: ", ")); sheet("looks", tiles)
        tiles = AdjustKey.allCases.filter { !$0.needsDepth }.map { k in var a = Adjustments(); a[k] = 0.6; return (k.rawValue, made(ColorEngine.adjust(base, a, time: 0.3))) }
        dead = tiles.filter { diff($0.1, ref) < 0.3 }.map(\.0)
        check("all \(tiles.count) adjustments change the picture", dead.isEmpty, dead.joined(separator: ", ")); sheet("adjust", tiles)
        for l in Look.all { solid(l.name, ColorEngine.look(base, l.name, 1)) }
        for k in AdjustKey.allCases where !k.needsDepth { var a = Adjustments(); a[k] = 0.6; solid(k.rawValue, ColorEngine.adjust(base, a, time: 0.3)) }
        let other = made(base.apply("CIHueAdjust", ["inputAngle": 2.2]).oriented(.upMirrored)), second = CIImage(cgImage: other)
        dead = []; tiles = []; var ends: [String] = []
        let small = CGRect(x: 0, y: 0, width: 160, height: 160), z = 160 / base.extent.width
        let from = SceneRenderer.context.createCGImage(base.transformed(by: .init(scaleX: z, y: z)), from: small)!, to = SceneRenderer.context.createCGImage(second.transformed(by: .init(scaleX: z, y: z)), from: small)!
        let cuts = await spread(TransitionTemplates.all) { t in
            let v = [0.0, 0.25, 0.5, 0.75, 1.0].map { SceneRenderer.context.createCGImage(Transitions.apply(TransitionRef(name: t.name), from: CIImage(cgImage: from), to: CIImage(cgImage: to), progress: $0, rect: small), from: small)! }
            return (name: t.name, frames: v, middle: min(diff(v[2], from), diff(v[2], to)), start: diff(v[0], from), end: diff(v[4], to))
        }
        for t in cuts {
            if t.middle < 0.5 { dead.append(t.name) }
            if t.start > 6 { ends.append(t.name + String(format: " start %.0f", t.start)) }
            if t.end > 6 { ends.append(t.name + String(format: " end %.0f", t.end)) }
        }
        check("all \(cuts.count) transitions blend at the middle", dead.isEmpty, dead.joined(separator: ", "))
        check("transitions start on A and end on B", ends.isEmpty, ends.joined(separator: ", "))
        check("transition names are all different", TransitionTemplates.index.count == TransitionTemplates.all.count, twice(TransitionTemplates.all.map(\.name)))
        strips("cuts", cuts.map { ($0.name, Array($0.frames[1...3])) })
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
            solid(b.title, SceneRenderer().render(RenderScene(project: z, folder: f), at: 0.4, size: CGSize(width: 240, height: 240)) { _ in nil })
        }
        check("effects, looks, adjustments and blending leave the picture solid", thin.isEmpty, thin.joined(separator: ", "))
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
        // An encoder that stops answering: once, the export starts over by itself; if it stays that way, it says so instead of waiting forever.
        FramePress.patience = 1; FramePress.jam.withLock { $0 = 40 }
        defer { FramePress.patience = 30; FramePress.jam.withLock { $0 = nil } }
        let again = try await Exporter().video(p, folder: f, settings: s) { v in if v == 0 { FramePress.jam.withLock { $0 = nil } } }
        let whole = try await AVURLAsset(url: again).load(.duration).seconds
        FramePress.jam.withLock { $0 = 40 }
        var told = ""
        do { _ = try await Exporter().video(p, folder: f, settings: s) { _ in } } catch { told = error is FramePress.Stuck ? error.localizedDescription : "\(error)" }
        FramePress.patience = 30; FramePress.jam.withLock { $0 = nil }
        check("a stuck export starts over, and gives up with a message", abs(whole - p.duration) < 0.12 && told.hasPrefix("The video couldn't"), "\(whole) s, \(told)")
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
        // Whatever the export is doing at that moment, cancelling ends it at once.
        var slow: [String] = [], longest = 0.0
        let b0 = Date(); try? FileManager.default.removeItem(at: try await Exporter().video(p, folder: f, settings: ExportSettings()) { _ in })
        let usual = Date().timeIntervalSince(b0) * 1000
        for n in 0..<12 {
            let ex = Exporter(), job = Task { try await ex.video(p, folder: f, settings: ExportSettings()) { _ in } }, wait = Int(10 + usual * 0.85 * pow(Double(n) / 11, 1.5))
            try await Task.sleep(for: .milliseconds(wait)); ex.cancel()
            let c0 = Date()
            do {
                _ = try await withTimeout(6) { try await job.value }
                slow.append("finished anyway after \(wait) ms")
            } catch {
                let took = Date().timeIntervalSince(c0); longest = max(longest, took)
                if took > 1.5 || !(error is CancellationError) { slow.append("after \(wait) ms: \(took) s, \(error)") }
            }
        }
        let left = (try? FileManager.default.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil))?.filter { $0.lastPathComponent.hasPrefix("export-") && $0.pathExtension == "mp4" && $0 != url && $0 != cu && $0 != again }.count ?? 0
        check("an export can be cancelled at any moment", slow.isEmpty && left == 0, slow.isEmpty ? String(format: "within %.2f s, at 12 moments of a %.1f s export", longest, usual / 1000) + (left > 0 ? ", \(left) files left" : "") : slow.joined(separator: "; "))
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
        // Other checks keep the device busy meanwhile. `playStart` times this on its own.
        e.play(); for _ in 0..<80 where e.playhead <= 0.4 { try await Task.sleep(for: .milliseconds(50)) }; e.pause()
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
        e.addLayer(.effect, "Glitch"); check("a new effect covers the whole video", e.project.effects.count == 1 && e.project.effects[0].whole == true && e.project.effects[0].start == 0 && abs(e.project.effects[0].duration - e.duration) < 0.01)
        let fx = e.project.effects[0].id, was = e.duration
        e.selection = .clip(e.project.clips[0].id); e.duplicateSelected()
        check("it follows the video when that gets longer", e.duration > was + 1 && abs(e.project.effects[0].duration - e.duration) < 0.01, String(format: "%.2f of %.2f", e.project.effects[0].duration, e.duration))
        e.undo()
        e.selection = .effect(fx); e.editEffect { $0.start = 0.5; $0.duration = 1 }
        check("a trimmed effect stays where it was put", e.project.effects[0].whole == nil && e.project.effects[0].start == 0.5 && e.project.effects[0].duration == 1)
        e.setReach(.whole); check("and can cover everything again", e.project.effects[0].whole == true && abs(e.project.effects[0].duration - e.duration) < 0.01)
        e.editEffect { $0.tuning = EffectTuning(loop: 5, angle: 90) }; e.addLayer(.effect, "Bloom")
        check("another effect keeps the speed, not the direction", e.project.effects.count == 1 && e.project.effects[0].name == "Bloom" && e.project.effects[0].tuning?.loop == 5 && e.project.effects[0].tuning?.angle == nil)
        e.scrub(to: 0.4); e.sample(from: 0.2, for: 0.6)
        var ran = false
        for _ in 0..<60 where !(ran && !e.playing) { try await Task.sleep(for: .milliseconds(50)); ran = ran || e.playhead > 0.5 }
        check("a chosen effect plays once and goes back", ran && !e.playing && abs(e.playhead - 0.2) < 0.05, String(format: "%.2f", e.playhead))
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
        // Closed from the app switcher: the project is saved, but its cover is missing or out of date.
        if let s = saved {
            for _ in 0..<80 where ProjectStore.coverIsOld(s.id) { try await Task.sleep(for: .milliseconds(50)) }
            try FileManager.default.removeItem(at: ProjectStore.cover(s.id)); await ProjectStore.freshenCover(s)
            check("a missing cover is made", !ProjectStore.coverIsOld(s.id))
            try await Task.sleep(for: .milliseconds(30)); try store.save(s)
            let old = ProjectStore.coverIsOld(s.id); await ProjectStore.freshenCover(s)
            check("an old cover is replaced", old && !ProjectStore.coverIsOld(s.id))
        }
        if let s = saved { try store.duplicate(s); check("duplicate project", store.projects.filter { $0.name.hasPrefix("Self test") }.count == 2) }
        for x in store.projects where x.name.hasPrefix("Self test") { store.delete(x) }
        check("delete project", !FileManager.default.fileExists(atPath: f.path))
    }

    /// Frames the live player really hands to the screen. Export alone can't show this.
    private static func preview(_ store: ProjectStore, _ m: URL) async throws {
        // A photo has no player: its own stage is checked in `photoScreens`.
        for kind in ["video", "mixed", "title only over photo"] {
            var p = Project(); p.name = "Self test"
            let f = ProjectStore.folder(p.id)
            defer { try? FileManager.default.removeItem(at: f) }
            let a = try await MediaKit.add(m.appendingPathComponent("a.mp4"), to: f), i = try await MediaKit.add(m.appendingPathComponent("detail.jpg"), to: f)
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
        // Music has its own check; making over a hundred soundtracks here would take minutes.
        let all = EditStyle.all.map { s in var s = s; if s.category != "Original" { s.music = nil }; return s }, files = media
        let made = try await withThrowingTaskGroup(of: (Int, Project, CGImage).self) { g in
            var next = 0, out: [(Int, Project, CGImage)] = []
            func add() {
                guard next < all.count else { return }
                let n = next, s = all[n]
                next += 1
                g.addTask {
                    var p = Project(); p.id = id
                    try await s.apply(to: files, title: n % 2 == 0 ? "Hello" : "", in: &p)
                    return (n, p, try await Exporter.still(p, folder: f, at: min(1.3, p.duration / 2), short: 240))
                }
            }
            for _ in 0..<4 { add() }
            for try await r in g { out.append(r); add() }
            return out.sorted { $0.0 < $1.0 }
        }
        let bad = made.filter { _, p, i in p.duration <= 1 || p.clips.isEmpty || i.width == 0 || !p.mediaFiles.allSatisfy { FileManager.default.fileExists(atPath: f.appendingPathComponent($0).path) } }
        check("all \(made.count) video templates build an edit", bad.isEmpty && made.count == all.count, bad.map { all[$0.0].name }.joined(separator: ", "))
        let untitled = made.filter { n, p, _ in all[n].design != nil && p.texts.isEmpty || (n % 2 == 0 && !p.texts.contains { $0.text == "Hello" }) }
        check("video templates carry their title", untitled.isEmpty, untitled.map { all[$0.0].name }.joined(separator: ", "))
        let echo = all.filter { s in
            guard let d = s.design.flatMap(TextTemplates.named) else { return false }
            let t = d.items(in: Project(), at: 0, length: 3, main: s.words).map { $0.text.lowercased() }
            return Set(t).count < t.count
        }
        check("titles don't repeat a line", echo.isEmpty, echo.map(\.name).joined(separator: ", "))
        sheet("videos", made.filter { all[$0.0].category != "Original" }.map { (all[$0.0].name, $0.2) })
    }

    // MARK: Layout

    /// Latest on-screen frames, reported by `probe`.
    static var frames: [String: CGRect] = [:]
    static var owners: [String: UUID] = [:]
    /// Effect and look thumbnails drawn so far.
    static var tiles = 0
    static weak var live: EditorModel?
    private static var keyboard = CGRect.null

    /// Opens the real editor for every shape in the media folder and measures it with each kind of panel up.
    private static func layout(_ store: ProjectStore, _ m: URL, open: @escaping (Project?) -> Void) async throws {
        // The picker route takes longer per file, so it covers the shapes that matter most.
        let picker = ProcessInfo.processInfo.arguments.contains("-viapicker"), few = ["v1080x1920.mp4", "v1920x1080.mp4", "v1080x1080.mp4"]
        let names = try FileManager.default.contentsOfDirectory(atPath: m.path).filter { $0.range(of: #"^v\d+x\d+\.mp4$"#, options: .regularExpression) != nil && (!picker || few.contains($0)) }.sorted()
        let watch = [(UIResponder.keyboardDidShowNotification, true), (UIResponder.keyboardDidHideNotification, false)].map { name, up in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { n in
                let r = up ? n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect ?? .null : .null
                MainActor.assumeIsolated { keyboard = r }
            }
        }
        defer { watch.forEach(NotificationCenter.default.removeObserver) }
        let states: [(String, (EditorModel) -> Void)] = [
            ("tools", { $0.panel = nil }), ("effects", { $0.panel = .effects }), ("adjust", { $0.panel = .adjust }),
            ("templates", { $0.addDesign(TextTemplates.named("Burst percent")!); $0.panel = .designs }), ("style", { $0.panel = .textStyle }),
            ("typing", { $0.addText("Your text"); $0.panel = .text }),
        ]
        var bad: [String] = [], count = 0, typed = 0, sizes: [String] = [], waits: [Double] = [], began = Date()
        func measure(_ n: String) async throws {
            guard let e = live, let w = window() else { bad.append("\(n) didn't open"); return }
            for (state, set) in states {
                tiles = 0
                set(e)
                var last = frames, still = 0
                for _ in 0..<40 where still < 4 { try await Task.sleep(for: .milliseconds(50)); still = frames == last && (state != "typing" || !keyboard.isNull) ? still + 1 : 0; last = frames }
                // A simulator's first video of the day can take seconds; a phone shouldn't.
                if state == "tools" { for _ in 0..<160 where !showing(e, w) { try await Task.sleep(for: .milliseconds(50)) }; waits.append(Date().timeIntervalSince(began)) }
                if state == "effects" { for _ in 0..<60 where tiles < 5 { try await Task.sleep(for: .milliseconds(50)) }; if tiles < 5 { bad.append("\(n): only \(tiles) effect thumbnails") } }
                if state == "typing", !keyboard.isNull { typed += 1 }
                bad += (faults(w) + (showing(e, w) ? [] : ["canvas is blank"])).map { "\(n) \(state): \($0)" }
                if state == "tools", let r = frames["picture"] { sizes.append("\(n) \(Int(r.width))x\(Int(r.height))") }
                count += 1
            }
            e.panel = nil
        }
        for n in names {
            var p = Project(); p.name = "Self test"
            p.clips = [clip(try await MediaKit.add(m.appendingPathComponent(n), to: ProjectStore.folder(p.id)))]
            frames = [:]; live = nil; began = Date()
            open(p)
            for _ in 0..<120 where live == nil || frames["picture"] == nil || frames["bottom"] == nil { try await Task.sleep(for: .milliseconds(50)) }
            try await measure(n)
            open(nil)
            for _ in 0..<60 where live != nil { try await Task.sleep(for: .milliseconds(50)) }
            if live != nil { bad.append("\(n): the editor stayed in memory after closing") }
        }
        for p in store.projects where p.name == "Self test" { store.delete(p) }
        let w = window()
        check("editor fits the screen in all \(count) states", bad.isEmpty && count == names.count * states.count, bad.isEmpty ? "\(names.count) files x \(states.count) states on \(w.map { "\(Int($0.bounds.width))x\(Int($0.bounds.height)), top \(Int($0.safeAreaInsets.top)), bottom \(Int($0.safeAreaInsets.bottom))" } ?? "")" : bad.joined(separator: " | "))
        say(String(format: "INFO  picture and layout settled after %.2fs at the median, %.2fs at most", waits.sorted()[waits.count / 2], waits.max()!))
        say("INFO  keyboard up in \(typed) of \(names.count); picture sizes: " + sizes.joined(separator: ", "))
    }

    /// The rows on the screen from top to bottom. Sliders in a scrolling list only count where they show.
    static func rows(_ frames: [String: CGRect]) -> [(key: String, value: CGRect)] {
        let rows = frames.filter { $0.key.hasPrefix("row ") }.sorted { $0.value.minY < $1.value.minY }
        guard let pane = frames["pane"] else { return rows.map { ($0.key, $0.value) } }
        return rows.compactMap { k, r in
            guard k.hasPrefix("row slider"), pane.insetBy(dx: -1, dy: -400).contains(r) else { return (k, r) }
            let c = r.intersection(pane)
            return c.height > 1 ? (k, c) : nil
        }
    }

    /// Opens every panel in every situation it can appear in and makes sure no row covers another.
    private static func panels(_ store: ProjectStore, _ m: URL, open: @escaping (Project?) -> Void) async throws {
        var p = Project(); p.name = "Self test"; p.ratio = .r9x16
        let f = ProjectStore.folder(p.id)
        func add(_ n: String) async throws -> MediaRef { try await MediaKit.add(m.appendingPathComponent(n), to: f) }
        var plain = clip(try await add("b.mp4")), edited = plain, over = clip(try await add("photo.jpg"))
        let photo = clip(over.media), song = try await add("long.m4a")
        plain.transition = TransitionRef(name: "Dissolve", duration: 0.4)
        edited.id = UUID(); edited.speedCurve = SpeedCurve.presets[0]; edited.mask.shape = .circle; edited.chroma = ChromaKey(); edited.animIn = AnimationRef(name: "Fade")
        edited.keyframes = [Keyframe(t: 0, value: Transform2D()), Keyframe(t: 1, value: Transform2D())]
        p.clips = [plain, edited, photo]
        over.id = UUID(); over.start = 0.5; over.transform.scale = 0.4; p.overlays = [over]
        var title = TextItem(text: "Title", start: 0), sticker = TextItem(text: "😀", start: 0, lane: 1), spoken = TextItem(text: "two words", start: 0, lane: 2)
        title.style.background = .black; title.style.gradient = .yellow; title.animLoop = AnimationRef(name: "Pulse")
        sticker.isSticker = true; spoken.isCaption = true; spoken.words = [CaptionWord(text: "two", start: 0, end: 1), CaptionWord(text: "words", start: 1, end: 2)]
        p.texts = [title, sticker, spoken]
        p.audios = [AudioItem(media: song, start: 0, sourceDuration: min(song.duration, 8))]
        p.effects = [EffectItem(name: "Bloom", start: 0), EffectItem(kind: .adjust, name: "Adjust", start: 0, lane: 1), EffectItem(kind: .look, name: Look.all[3].name, start: 0, lane: 2)]
        live = nil; frames = [:]
        open(p)
        for _ in 0..<120 where live == nil || frames["bottom"] == nil { try await Task.sleep(for: .milliseconds(50)) }
        guard let e = live, let w = window() else { return check("panels: the editor opened", false) }
        let still: [Panel] = [.animate, .styles, .looks, .adjust, .retouch, .chroma, .mask, .crop, .transform, .blend, .keyframes], moving = [.speed, .volume] + still
        let runs: [(String, Selection?, [Panel])] = [
            ("project", nil, [.canvas, .background, .effects, .looks, .adjust, .stickers, .designs, .captions, .transcript, .speech, .sounds, .transition(plain.id)]),
            ("video", .clip(plain.id), moving), ("edited video", .clip(edited.id), moving), ("photo", .clip(photo.id), still), ("overlay", .overlay(over.id), still),
            ("title", .text(title.id), [.text, .textStyle, .designs, .animate, .transform, .keyframes, .speech]), ("sticker", .text(sticker.id), [.text, .animate, .transform]),
            ("caption", .text(spoken.id), [.text, .textStyle, .animate]), ("sound", .audio(p.audios[0].id), [.volume, .speed, .voice]),
            ("effect", .effect(p.effects[0].id), [.effects]), ("adjustment", .effect(p.effects[1].id), [.adjust]), ("look", .effect(p.effects[2].id), [.looks]),
        ]
        var bad: [String] = [], count = 0, seen = 0
        for (what, s, list) in runs {
            for q in list {
                e.panel = nil; e.selection = s
                if let s { e.scrub(to: e.start(of: s.id) + 0.2) }
                // The last panel reports its rows until it has slid away.
                var quiet = 0
                for _ in 0..<60 where quiet < 4 {
                    frames = frames.filter { !$0.key.hasPrefix("row ") && $0.key != "pane" }
                    try await Task.sleep(for: .milliseconds(70))
                    quiet = frames.contains { $0.key.hasPrefix("row ") } ? 0 : quiet + 1
                }
                e.panel = q
                var last = frames, same = 0
                for _ in 0..<40 where same < 5 { try await Task.sleep(for: .milliseconds(50)); same = frames == last ? same + 1 : 0; last = frames }
                let rows = Self.rows(frames)
                for (n, a) in rows.enumerated() {
                    if a.value.minX < -0.5 || a.value.maxX > w.bounds.width + 0.5 { bad.append("\(what) \(q): \(a.key) is wider than the screen") }
                    for b in rows[(n + 1)...] {
                        let x = a.value.intersection(b.value)
                        if x.width > 8, x.height > 4 { bad.append("\(what) \(q): \(a.key) covers \(b.key)") }
                    }
                }
                count += 1; seen += rows.count
                photograph("\(what): \(q)")
            }
        }
        bind("album-panels")
        open(nil)
        for _ in 0..<60 where live != nil { try await Task.sleep(for: .milliseconds(50)) }
        for x in store.projects where x.name == "Self test" { store.delete(x) }
        try? FileManager.default.removeItem(at: f)
        check("no row covers another in \(count) panels", bad.isEmpty && seen > 100, bad.isEmpty ? "\(seen) rows measured" : "\(bad.count) faults, first: " + bad.prefix(8).joined(separator: " | "))
    }

    /// With `-album`, small pictures of every screen a test visits, on sheets to look through afterwards.
    private static var album: [(String, CGImage)] = []
    static func photograph(_ name: String) {
        guard ProcessInfo.processInfo.arguments.contains("-album"), let w = window() else { return }
        let f = UIGraphicsImageRendererFormat(), box = CGRect(x: 0, y: 0, width: w.bounds.width * 0.62, height: w.bounds.height * 0.62)
        f.scale = 1
        if let i = UIGraphicsImageRenderer(bounds: box, format: f).image(actions: { _ in w.drawHierarchy(in: box, afterScreenUpdates: false) }).cgImage { album.append((name, i)) }
    }
    static func bind(_ name: String) {
        for (n, from) in stride(from: 0, to: album.count, by: 14).enumerated() {
            let part = album[from..<min(from + 14, album.count)], w = Double(album[0].1.width) + 6, h = Double(album[0].1.height) + 18, f = UIGraphicsImageRendererFormat()
            f.scale = 1
            let d = UIGraphicsImageRenderer(size: CGSize(width: w * 7, height: h * 2), format: f).jpegData(withCompressionQuality: 0.8) { c in
                UIColor.darkGray.setFill(); c.fill(CGRect(x: 0, y: 0, width: w * 7, height: h * 2))
                for (i, p) in part.enumerated() {
                    let x = Double(i % 7) * w, y = Double(i / 7) * h
                    UIImage(cgImage: p.1).draw(at: CGPoint(x: x, y: y + 16))
                    (p.0 as NSString).draw(at: CGPoint(x: x + 4, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.white])
                }
            }
            try? d.write(to: URL.documentsDirectory.appendingPathComponent("\(name)-\(n + 1).jpg"))
        }
        album = []
    }

    static func window() -> UIWindow? { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first }

    /// Whether a real frame is on screen, filling the picture's place.
    static func showing(_ e: EditorModel, _ w: UIWindow) -> Bool {
        if e.usesPump { return e.frame != nil }
        func find(_ l: CALayer) -> AVPlayerLayer? { (l as? AVPlayerLayer) ?? l.sublayers?.lazy.compactMap(find).first }
        guard let l = find(w.layer), let pic = frames["picture"] else { return false }
        return l.isReadyForDisplay && abs(l.videoRect.width - pic.width) < 3 && abs(l.videoRect.height - pic.height) < 3
    }

    private static func faults(_ w: UIWindow) -> [String] {
        let safe = w.bounds.inset(by: w.safeAreaInsets), low = keyboard.isNull ? safe.maxY : min(safe.maxY, keyboard.minY)
        guard let top = frames["header"], let area = frames["canvas"], let pic = frames["picture"], let bottom = frames["bottom"] else { return ["parts missing"] }
        var out: [String] = []
        func want(_ ok: Bool, _ what: String) { if !ok { out.append(what) } }
        want(top.minY >= safe.minY - 0.5, "header \(Int(safe.minY - top.minY)) pt into the status bar")
        want(bottom.maxY <= low + 0.5, "bottom bar \(Int(bottom.maxY - low)) pt too low")
        want(area.minY >= top.maxY - 0.5 && area.maxY <= bottom.minY + 0.5, "canvas overlaps a bar")
        want(pic.minX >= 12 && pic.maxX <= w.bounds.width - 12, "picture reaches the side, handles cut off")
        want(pic.minY >= area.minY - 0.5 && pic.maxY <= area.maxY + 0.5, "picture leaves the canvas")
        want(min(pic.width, pic.height) >= 40, "picture only \(Int(pic.width))x\(Int(pic.height))")
        want(pic.width >= area.width - 33 || pic.height >= area.height - 21, "picture smaller than it could be")
        want(max(top.width, bottom.width) <= w.bounds.width + 0.5, "wider than the screen")
        return out
    }

    // MARK: Features that need a closer look

    private static func features(_ m: URL) async throws {
        let f = try temp()
        // Auto enhance: a murky picture should come out brighter with more contrast, a good one mostly left alone.
        let good = SceneRenderer.still(try await MediaKit.add(m.appendingPathComponent("subject.jpg"), to: f).file, in: f)!
        let murky = good.apply("CIColorControls", ["inputBrightness": -0.22, "inputContrast": 0.55])
        func shown(_ i: CIImage) -> (CGImage, Double, Double) {
            let cg = SceneRenderer.context.createCGImage(i, from: i.extent)!, p = pixels(cg)
            let y = stride(from: 0, to: p.count, by: 4).map { Double(p[$0]) * 0.3 + Double(p[$0 + 1]) * 0.59 + Double(p[$0 + 2]) * 0.11 }, mean = y.reduce(0, +) / Double(y.count)
            return (cg, mean, (y.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(y.count)).squareRoot())
        }
        func enhanced(_ i: CIImage) -> CIImage {
            let s = AutoTone.measure(shown(i).0)
            var a = Adjustments()
            a[.exposure] = s.exposure; a[.contrast] = s.contrast; a[.temperature] = s.temperature; a[.vibrance] = s.vibrance; a[.shadows] = s.shadows
            return ColorEngine.adjust(i, a, time: 0)
        }
        let before = shown(murky), after = shown(enhanced(murky)), g0 = shown(good), g1 = shown(enhanced(good))
        check("auto enhance lifts a murky photo", after.1 > before.1 + 5 && after.2 > before.2 * 1.05, String(format: "brightness %.0f to %.0f, contrast %.0f to %.0f", before.1, after.1, before.2, after.2))
        check("auto enhance is gentle on a good photo", abs(g1.1 - g0.1) < 30, String(format: "brightness %.0f to %.0f", g0.1, g1.1))
        // Cutout on a still: subject stays, background goes.
        var p = Project(); p.isPhoto = true; p.background.color = RGBA(r: 0, g: 1, b: 0)
        p.clips = [clip(try await MediaKit.add(m.appendingPathComponent("subject.jpg"), to: f))]
        p.clips[0].cutout = true
        let t0 = Date(), cut = try await Exporter.still(p, folder: f, at: 0, short: 720), px = pixels(cut)
        let gone = stride(from: 0, to: px.count, by: 4).filter { px[$0] < 40 && px[$0 + 1] > 215 && px[$0 + 2] < 40 }.count * 4
        let share = Double(gone) / Double(px.count)
        // The owl fills most of the frame: both top corners must go, eyes, beak and chest must stay.
        func split(_ i: CGImage) -> Bool {
            let kept = [(0.3, 0.42), (0.68, 0.42), (0.5, 0.7), (0.5, 0.9)].allSatisfy { x, y in
                let a = pixel(i, x, y), b = pixel(g0.0, x, y)
                return abs(a.0 - b.0) + abs(a.1 - b.1) + abs(a.2 - b.2) < 60
            }
            return kept && [(0.04, 0.04), (0.96, 0.04)].allSatisfy { x, y in isGreen(pixel(i, x, y)) }
        }
        check("cutout removes the background of a photo and keeps the subject", split(cut), String(format: "%.0f%% removed in %.1fs", share * 100, Date().timeIntervalSince(t0)))
        // Grey should stay grey.
        let wall = pixel(after.0, 0.04, 0.04)
        check("auto enhance leaves a grey wall grey", abs(wall.0 - wall.2) < 8, "\(wall)")
        // Video of an animal: nobody in it, so the object is kept instead of the clip going blank.
        let film = try await MediaKit.add(m.appendingPathComponent("subject.mp4"), to: f)
        var looks: [CGImage] = []
        for k in [0.1, 0.5, 0.9] { looks.append(try await MediaKit.frame(film, at: film.duration * k, in: f)) }
        let kind = await PersonCutout.find(in: looks), empty = try await PersonCutout.find(in: [MediaKit.frame(MediaKit.add(m.appendingPathComponent("a.mp4"), to: f), at: 0.5, in: f)])
        check("cutout finds the object in a video, and nothing in plain colour", kind == true && empty == nil, "\(String(describing: kind)) \(String(describing: empty))")
        var q = Project(); q.background.color = RGBA(r: 0, g: 1, b: 0); q.clips = [clip(film)]; q.clips[0].cutout = true; q.clips[0].cutoutObject = kind
        var small = ExportSettings(); small.shortSide = 720
        let t3 = Date(), out = try await Exporter().video(q, folder: f, settings: small) { _ in }, spent = Date().timeIntervalSince(t3)
        var held: [CGImage] = []
        for t in [0.2, 1.0, 1.8] { held.append(try await frame(out, t)) }
        check("cutout holds through a video export", held.allSatisfy { isGreen(pixel($0, 0.04, 0.04)) && isGreen(pixel($0, 0.96, 0.04)) && !isGreen(pixel($0, 0.5, 0.6)) }, String(format: "%.1fs of 720p in %.1fs", film.duration, spent))
        sheet("cutout", [("before", g0.0), ("cutout", cut), ("murky", before.0), ("enhanced", after.0), ("video 0.2", held[0]), ("video 1.0", held[1]), ("video 1.8", held[2])])
        // 4K export.
        var k = Project(); k.ratio = .r16x9; k.clips = [clip(try await MediaKit.add(m.appendingPathComponent("a.mp4"), to: f))]
        k.effects = [EffectItem(name: "Golden dust", start: 0, duration: 4)]; k.texts = TextTemplates.named("Weekend slab")!.items(in: k, at: 0, length: 3)
        var s = ExportSettings(); s.shortSide = 2160
        let t1 = Date(), url = try await Exporter().video(k, folder: f, settings: s) { _ in }, took = Date().timeIntervalSince(t1)
        let v = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)[0], size = try await v.load(.naturalSize)
        check("export 4K", size == CGSize(width: 3840, height: 2160), String(format: "4s of video in %.1fs, %@", took, "\(size)"))
        // Photos leave at full size, and a panorama keeps its shape and detail.
        for n in ["photo.jpg", "pano.jpg", "long.jpg"] {
            let r = try await MediaKit.add(m.appendingPathComponent(n), to: f)
            var ph = Project(); ph.isPhoto = true; ph.clips = [clip(r)]
            let t = Date(), i = try await Exporter.still(ph, folder: f, at: 0, short: Double(ph.photoSide!))
            check("\(n) exports whole", abs(Double(i.width) - r.width) < 3 && abs(Double(i.height) - r.height) < 3 && !isBlack(pixel(i, 0.002, 0.5)) && !isBlack(pixel(i, 0.5, 0.002)), "\(Int(r.width))x\(Int(r.height)) out as \(i.width)x\(i.height)" + String(format: " in %.1fs", Date().timeIntervalSince(t)))
        }
        // The template you see is the template you get.
        let e = try await frame(url, 1.5), live = try await Exporter.still(k, folder: f, at: 1.5, short: 2160)
        check("exported frame matches the editor", diff(e, live) < 6, String(format: "mean difference %.1f of 255", diff(e, live)))
    }

    /// Every canvas shape with both codecs, small and 4K, and every frame rate.
    private static func formats(_ m: URL) async throws {
        let f = try temp(), a = try await MediaKit.add(m.appendingPathComponent("a.mp4"), to: f), wide = try await MediaKit.add(m.appendingPathComponent("v2400x600.mp4"), to: f)
        var bad: [String] = [], count = 0
        func export(_ p: Project, _ s: ExportSettings, _ name: String) async {
            count += 1
            do {
                let url = try await Exporter().video(p, folder: f, settings: s) { _ in }, v = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)[0]
                let (size, fps, long) = try await v.load(.naturalSize, .nominalFrameRate, .timeRange)
                try? FileManager.default.removeItem(at: url)
                if size != p.size(short: Double(s.shortSide)) || abs(Double(fps) - Double(s.fps)) > 1 || abs(long.duration.seconds - p.duration) > 0.1 { bad.append("\(name): \(size) at \(fps)") }
            } catch { bad.append("\(name): \(error.localizedDescription)") }
        }
        for r in CanvasRatio.allCases {
            var p = Project(); p.ratio = r; p.clips = [clip(r == .original ? wide : a)]; p.clips[0].sourceDuration = 0.4
            for side in [480, 2160] { for hevc in [true, false] { var s = ExportSettings(); s.shortSide = side; s.hevc = hevc; await export(p, s, "\(r.rawValue) \(side) \(hevc ? "HEVC" : "H.264")") } }
        }
        var p = Project(); p.clips = [clip(a)]; p.clips[0].sourceDuration = 1
        for rate in ExportSettings.rates { for side in [720, 1080, 1440] { var s = ExportSettings(); s.fps = rate; s.shortSide = side; await export(p, s, "\(rate) fps \(side)") } }
        check("all \(count) export settings work", bad.isEmpty, bad.joined(separator: " | "))
    }

    /// Two minutes, 80 clips, 40 titles, 10 effects.
    private static func long(_ store: ProjectStore, _ m: URL) async throws {
        var p = Project(); p.name = "Self test"; p.ratio = .r9x16
        let f = ProjectStore.folder(p.id)
        defer { try? FileManager.default.removeItem(at: f) }
        var media: [MediaRef] = []
        for n in ["a.mp4", "b.mp4", "photo.jpg"] { media.append(try await MediaKit.add(m.appendingPathComponent(n), to: f)) }
        for n in 0..<80 { var c = clip(media[n % 3]); c.sourceDuration = 1.75; if n % 3 == 1 { c.transition = TransitionRef(name: "Dissolve", duration: 0.4) }; p.clips.append(c) }
        for n in 0..<40 { p.texts.append(TextItem(text: "Title \(n)", start: Double(n) * 3, duration: 2)) }
        for n in 0..<10 { p.effects.append(EffectItem(name: EffectTemplates.all[n * 20].name, start: Double(n) * 12, duration: 4)) }
        let t0 = Date(), e = EditorModel(project: p, store: store)
        for _ in 0..<200 where e.player.currentItem?.status != .readyToPlay && !e.usesPump { try await Task.sleep(for: .milliseconds(20)) }
        let ready = Date().timeIntervalSince(t0), t1 = Date()
        for n in 0..<20 { e.change("drag") { $0.texts[0].transform.x = Double(n) / 100 } }
        let edit = Date().timeIntervalSince(t1) / 20
        check("long project opens and edits quickly", ready < 3 && edit < 0.033, String(format: "%.0fs, 80 clips: ready in %.2fs, %.1f ms an edit", p.duration, ready, edit * 1000))
        e.close()
        var s = ExportSettings(); s.shortSide = 480
        let t2 = Date(), url = try await Exporter().video(p, folder: f, settings: s) { _ in }, d = try await AVURLAsset(url: url).load(.duration).seconds
        check("long project exports whole", abs(d - p.duration) < 0.2, String(format: "%.1f of %.1fs at 480p in %.1fs", d, p.duration, Date().timeIntervalSince(t2)))
    }

    /// Exports while a script puts another app in front. The file must still come out whole, with no blank frames.
    private static func away(_ store: ProjectStore, _ m: URL, open: @escaping (Project?) -> Void) async throws {
        let f = try temp(), v = try await MediaKit.add(m.appendingPathComponent("v1080x1920.mp4"), to: f)
        var p = Project(); p.ratio = .r9x16
        while p.duration < 60 { p.clips.append(clip(v)) }
        p.effects = [EffectItem(name: "Bad tracking", start: 0, duration: 60)]
        let watch = [(UIApplication.didEnterBackgroundNotification, "left the screen"), (UIApplication.didBecomeActiveNotification, "came back")].map { n, what in
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in MainActor.assumeIsolated { say("INFO  \(what)") } }
        }
        defer { watch.forEach(NotificationCenter.default.removeObserver) }
        // The editor is playing at the same time, and should be paused but fine afterwards.
        var q = Project(); q.name = "Self test"
        q.clips = [clip(try await MediaKit.add(m.appendingPathComponent("b.mp4"), to: ProjectStore.folder(q.id)))]
        q.clips = (0..<10).map { _ in var c = q.clips[0]; c.id = UUID(); return c }
        live = nil; frames = [:]
        open(q)
        for _ in 0..<100 where live == nil || !(window().map { showing(live!, $0) } ?? false) { try await Task.sleep(for: .milliseconds(50)) }
        live?.play()
        let e = Exporter(), done = OSAllocatedUnfairLock<Result<URL, Error>?>(initialState: nil), at = OSAllocatedUnfairLock(initialState: 0.0), backs = OSAllocatedUnfairLock(initialState: 0)
        Task {
            do { let u = try await e.video(p, folder: f, settings: ExportSettings()) { x in at.withLock { if x < $0 - 0.05 { backs.withLock { $0 += 1 } }; $0 = x } }; done.withLock { $0 = .success(u) } } catch { done.withLock { $0 = .failure(error) } }
        }
        say("INFO  export started")
        var last = -1.0, stuck = 0
        while done.withLock({ $0 }) == nil, stuck < 30 {
            try await Task.sleep(for: .milliseconds(500))
            let x = at.withLock { $0 }
            stuck = x == last ? stuck + 1 : 0
            last = x
        }
        guard let r = done.withLock({ $0 }) else {
            e.cancel()
            try await Task.sleep(for: .seconds(3))
            check("export survives switching apps", false, String(format: "stopped for good at %.0f%%, and cancel %@", last * 100, done.withLock { $0 } == nil ? "doesn't work either" : "works"))
            return
        }
        let url = try r.get(), length = try await AVURLAsset(url: url).load(.duration).seconds
        // The clip repeats, so the same moment of each repeat has to look the same.
        var worst = 0.0, at0 = 0.0
        for n in 0..<Int(p.duration * 4) {
            let t = Double(n) / 4, d = diff(try await frame(url, t), try await MediaKit.frame(v, at: t.truncatingRemainder(dividingBy: v.duration), in: f))
            if d > worst { worst = d; at0 = t }
        }
        // The export may be done while another app is still in front.
        while UIApplication.shared.applicationState != .active { try await Task.sleep(for: .milliseconds(200)) }
        try await Task.sleep(for: .milliseconds(500))
        if let ed = live, let w = window() {
            let paused = !ed.playing, from = ed.playhead
            ed.play()
            try await Task.sleep(for: .seconds(1.5))
            check("playback stops when leaving and starts again after", paused && ed.playhead - from > 0.7 && showing(ed, w), String(format: "paused %@, then moved %.1f s", paused ? "yes" : "no", ed.playhead - from))
        } else { check("editor is still open after coming back", false) }
        open(nil)
        for _ in 0..<60 where live != nil { try await Task.sleep(for: .milliseconds(50)) }
        for x in store.projects where x.name == "Self test" { store.delete(x) }
        try? FileManager.default.removeItem(at: ProjectStore.folder(q.id))
        check("export survives switching apps", abs(length - p.duration) < 0.2 && worst < 60, String(format: "%.1f of %.1f s, started over %d times, furthest frame off by %.0f of 255 at %.2f s", length, p.duration, backs.withLock { $0 }, worst, at0))
    }

    /// Every effect template has to keep up with playback at full HD.
    private static func speed(_ m: URL) async throws {
        let f = try temp(), i = SceneRenderer.still(try await MediaKit.add(m.appendingPathComponent("p1080x1920.jpg"), to: f).file, in: f)!
        let cg = SceneRenderer.context.createCGImage(i, from: i.extent)!, input = CIImage(cgImage: cg)
        let times = await Task.detached { () -> [(String, Double)] in
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, cg.width, cg.height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &b)
            func cost(_ name: String, _ draw: (Double) -> CIImage) -> (String, Double) {
                var began = Date()
                for n in 0..<3 {
                    // The first frame compiles filters, so it isn't counted.
                    if n == 1 { began = Date() }
                    _ = try? SceneRenderer.context.startTask(toRender: draw(Double(n) / 30), to: CIRenderDestination(pixelBuffer: b!)).waitUntilCompleted()
                }
                return (name, Date().timeIntervalSince(began) / 2 * 1000)
            }
            // Finding people is timed by itself, once per frame is what it costs whatever the effects are.
            let map = BodyMap.make(SampleScene.mask(input.extent.size, at: 0.4), input.extent)
            // Every layer alone, then everything that stacks three or more.
            let layers = Set(EffectTemplates.all.flatMap { $0.steps.map(\.name) }).filter { Look.byName[$0] == nil }.sorted(), stacks = EffectTemplates.all.filter { $0.steps.count > 2 }.map(\.name)
            let effects = (layers + stacks).map { n in cost(n) { Effects.apply(n, to: input, time: 1.02 + $0, amount: 0.7) { _ in map } } }
            let other = input.oriented(.upMirrored)
            let cuts = TransitionTemplates.all.map { t in cost("cut " + t.name) { Transitions.apply(TransitionRef(name: t.name), from: input, to: other, progress: 0.45 + $0, rect: input.extent) } }
            let finder = PersonCutout()
            return effects + cuts + [cost("finding people") { _ in finder.map(input, still: nil) ?? input }]
        }.value.sorted { $0.1 > $1.1 }
        say(String(format: "INFO  finding people in a frame takes %.1f ms", times.first { $0.0 == "finding people" }!.1))
        let slow = times.filter { $0.1 > 33 }
        check("all \(times.count - 1) effects and transitions keep up at 1080p", slow.isEmpty, "median " + String(format: "%.1f ms, slowest ", times[times.count / 2].1) + times.prefix(max(8, slow.count)).map { String(format: "%@ %.1f", $0.0, $0.1) }.joined(separator: ", "))
        let a = MovingPreview.sample, c = MovingPreview.sampleNext, began = Date(), names = ["Bloom", "Push in", "Glitch", "Fireflies"].filter { EffectTemplates.index[$0] != nil }
        let drawn = await Task.detached { names.filter { MovingPreview.effect($0, from: a) != nil }.count + (MovingPreview.cut(TransitionRef(name: "Dissolve"), from: a, to: c) == nil ? 0 : 1) }.value
        check("moving tiles draw", drawn == names.count + 1, String(format: "%.0f ms each", Date().timeIntervalSince(began) * 1000 / Double(drawn)))
    }

    /// Camera and microphone, only if they were already allowed. Takes are deleted without being looked at.
    private static func record(_ store: ProjectStore, _ m: URL) async throws {
        if AVAudioApplication.shared.recordPermission == .granted {
            var p = Project(); p.name = "Self test"
            let f = ProjectStore.folder(p.id)
            defer { try? FileManager.default.removeItem(at: f) }
            p.clips = [clip(try await MediaKit.add(m.appendingPathComponent("a.mp4"), to: f))]
            let e = EditorModel(project: p, store: store), r = VoiceRecorder()
            for _ in 0..<100 where e.player.currentItem?.status != .readyToPlay { try await Task.sleep(for: .milliseconds(50)) }
            _ = try await r.start { e.playhead }; e.player.isMuted = true; e.play(); r.align { e.playhead }
            try await Task.sleep(for: .seconds(1.5))
            let mode = AVAudioSession.sharedInstance().category, shown = e.playhead, take = r.stop()
            e.close()
            var d = 0.0
            if let take { d = try await AVURLAsset(url: take.url).load(.duration).seconds }
            if let take { try? FileManager.default.removeItem(at: take.url) }
            check("voiceover keeps recording while the project plays", mode == .playAndRecord && d > 1.2, String(format: "%.1fs recorded", d))
            let lead = take?.lead ?? 0
            check("speech lands where it was spoken", lead > 0 && lead < 1 && abs(d - lead - shown) < 0.12, String(format: "%.2fs recorded before the picture moved, then %.2fs of picture and %.2fs of sound", lead, shown, d - lead))
        } else { say("SKIP  voiceover: the microphone hasn't been allowed on this device") }
        if AVCaptureDevice.default(for: .video) == nil { say("SKIP  camera: this device has none") } else if AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
            let c = CameraEngine()
            try await c.start(front: false)
            try await Task.sleep(for: .milliseconds(600))
            let take = Task { await withCheckedContinuation { (k: CheckedContinuation<URL?, Never>) in c.record { k.resume(returning: $0) } } }
            try await Task.sleep(for: .seconds(1.5)); c.finish()
            let url = await take.value; c.stop()
            let r = url == nil ? nil : try? await MediaKit.add(url!, to: try temp())
            if let url { try? FileManager.default.removeItem(at: url) }
            check("camera records a clip", (r?.duration ?? 0) > 1 && (r?.width ?? 0) > 0, r.map { String(format: "%.1fs, %.0fx%.0f, sound %@", $0.duration, $0.width, $0.height, $0.hasAudio ? "yes" : "no") } ?? "no file")
        } else { say("SKIP  camera: it hasn't been allowed on this device") }
    }

    /// Puts the editor in a given state for screenshots: `-panel name`, `-design name`, `-effect name`, `-captioned`.
    static func arrange(_ e: EditorModel) {
        live = e
        let args = ProcessInfo.processInfo.arguments
        func value(_ k: String) -> String? { args.firstIndex(of: k).map { args[$0 + 1] } }
        if let n = value("-design"), let d = TextTemplates.named(n) { e.addDesign(d) }
        if let n = value("-effect") { e.addLayer(.effect, n) }
        if args.contains("-captioned") {
            let said = ["Welcome", "to", "um", "my", "channel.", "Today", "we", "are", "making", "a", "short", "video."].enumerated().map { CaptionWord(text: $1, start: 0.3 + Double($0) * 0.4, end: 0.62 + Double($0) * 0.4) }
            e.change { $0.texts += Captioner.lines(said, style: TextStyle()) }
        }
        let panels: [String: Panel] = ["effects": .effects, "designs": .designs, "textStyle": .textStyle, "text": .text, "looks": .looks, "adjust": .adjust, "canvas": .canvas]
        if let n = value("-panel") { e.panel = panels[n] }
    }

    private static func effectTemplates(_ m: URL) async throws {
        let f = try temp(), base = SceneRenderer.still(try await MediaKit.add(m.appendingPathComponent("detail.jpg"), to: f).file, in: f)!
        let z = 240 / base.extent.width, rect = CGRect(x: 0, y: 0, width: 240, height: 240)
        let ref = SceneRenderer.context.createCGImage(base.transformed(by: .init(scaleX: z, y: z)), from: rect)!
        let unknown = EffectTemplates.all.flatMap { t in t.steps.filter { !EffectTemplates.known.contains($0.name) }.map { "\(t.name): \($0.name)" } }
        check("effect templates use real layers", unknown.isEmpty, unknown.joined(separator: ", "))
        check("effect names are all different", EffectTemplates.index.count == EffectTemplates.all.count, twice(EffectTemplates.all.map(\.name)))
        // Effects that follow people are tried on the drawn dancer, everything else on a photo.
        let size = rect.size, dancer = [Effects.bestMoment, 0.4].map { SceneRenderer.context.createCGImage(SampleScene.picture(size, at: $0), from: rect)! }
        let mask = [Effects.bestMoment, 0.4].map { SceneRenderer.context.createCGImage(BodyMap.make(SampleScene.mask(size, at: $0), rect), from: rect)! }
        // The system has to build a new program for every picture that is measured this way, so each kind of layer is measured once.
        var seen: Set<String> = [], measured: Set<String> = []
        for t in EffectTemplates.all where !seen.isSuperset(of: t.steps.map(\.name)) { measured.insert(t.name); seen.formUnion(t.steps.map(\.name)) }
        let made = await spread(EffectTemplates.all) { [measured] t in
            let body = t.steps.contains { EffectTemplates.uses($0.name).contains("m") }, from = body ? dancer : [ref, ref]
            func at(_ time: Double, _ n: Int) -> CGImage { SceneRenderer.context.createCGImage(Effects.apply(t.name, to: CIImage(cgImage: from[n]), time: time, amount: 0.7) { _ in CIImage(cgImage: mask[n]) }, from: rect)! }
            // Endings only happen at the end.
            let v = [at(Effects.bestMoment, 0), at(0.4, 1), at(t.steps.contains { $0.name == "close" } ? 2.6 : 2.2, 0)]
            let flat = v.contains { let p = pixels($0); return stride(from: 0, to: p.count, by: 4).allSatisfy { abs(Int(p[$0]) - Int(p[0])) < 4 } }
            // A round is three seconds, so the first and the last picture must meet.
            let jump = t.steps.contains { EffectTemplates.uses($0.name).contains("t") } ? diff(at(0, 0), at(2.999, 0)) - diff(at(0, 0), at(1.0 / 12, 0)) : 0
            let solid = !measured.contains(t.name) ? 1 : opacity(Effects.apply(t.name, to: CIImage(cgImage: from[0]), time: Effects.bestMoment, amount: 0.7) { _ in CIImage(cgImage: mask[0]) })
            return (name: t.name, solid: solid, frames: v, moved: max(changed(v[0], from[0]), changed(v[1], from[1]), changed(v[2], from[0])), soft: max(diff(v[0], from[0]), diff(v[1], from[1])), flat: flat, mark: v.map { pixels($0, 24) }, jump: jump)
        }
        let dead = made.filter { $0.moved < 0.003 && $0.soft < 0.5 }.map(\.name), flat = made.filter(\.flat).map(\.name), jumps = made.filter { m in m.jump > 6 && EffectTemplates.index[m.name]?.category != "Open and close" }.sorted { $0.jump > $1.jump }
        check("all \(made.count) effect templates change the picture", dead.isEmpty, dead.joined(separator: ", "))
        check("no effect template wipes out the picture", flat.isEmpty, flat.joined(separator: ", "))
        let thin = made.filter { abs($0.solid - 1) > 0.02 }.map { $0.name + String(format: " %.2f", $0.solid) }
        check("effect templates leave the picture solid", thin.isEmpty, thin.isEmpty ? "\(measured.count) measured for \(seen.count) kinds of layers" : thin.joined(separator: ", "))
        say("INFO  \(jumps.count) effects don't come round smoothly in 3 seconds: " + jumps.prefix(150).map { String(format: "%@ %.0f", $0.name, $0.jump) }.joined(separator: ", "))
        strips("fx", made.map { ($0.name, [$0.frames[0]]) }); strips("fx-late", made.map { ($0.name, [$0.frames[1]]) })
        var twins: [String] = []
        for (n, a) in made.enumerated() {
            for b in made[(n + 1)...] where zip(a.mark, b.mark).allSatisfy({ x, y in zip(x, y).allSatisfy { abs(Int($0) - Int($1)) < 10 } }) && zip(a.frames, b.frames).allSatisfy({ diff($0, $1) < 1.2 }) { twins.append("\(a.name) = \(b.name)") }
        }
        check("effect templates all look different", twins.isEmpty, twins.joined(separator: ", "))
    }

    private static func designs() async throws {
        FontLibrary.load()
        let missing = TextTemplates.fonts.values.filter { UIFont(name: $0, size: 10) == nil }
        check("\(TextTemplates.fonts.count) bundled fonts load", missing.isEmpty && FontLibrary.bundled.count == TextTemplates.fonts.count, "\(FontLibrary.bundled.count) registered, missing \(missing)")
        let shapes = [(1080.0, 1920.0), (1920, 1080), (1080, 1080), (600, 2400), (2400, 600)]
        let jobs = shapes.flatMap { s in TextTemplates.all.map { (s, $0) } }
        let found = await spread(jobs) { shape, d in
            var p = Project(); p.isPhoto = true
            p.clips = [Clip(media: MediaRef(kind: .image, file: "x", name: "x", duration: 0, width: shape.0, height: shape.1), sourceDuration: 3)]
            let c = p.size(short: 720)
            var last = -Double.infinity, out = false, order = true
            for (n, t) in d.items(in: p, at: 0, length: 3).enumerated() {
                let s = TextRenderer.size(t, canvas: c), h = s.height * t.transform.scale, w = s.width * t.transform.scale, mid = c.height * (0.5 + t.transform.y)
                // Transparent padding may cross the edge; the words may not.
                let slack = 0.45 * t.style.size * 720 * t.transform.scale
                if mid - h / 2 < -slack || mid + h / 2 > c.height + slack || abs(t.transform.x) * c.width + w / 2 > c.width / 2 + slack { out = true }
                if d.lines[n].offset == nil { if mid <= last { order = false }; last = mid }
            }
            return (name: "\(d.name) \(Int(shape.0))x\(Int(shape.1))", out: out, order: order)
        }
        let outside = found.filter(\.out).map(\.name), mixed = found.filter { !$0.order }.map(\.name)
        check("\(TextTemplates.all.count) text designs stay on screen in \(shapes.count) shapes", outside.isEmpty, outside.joined(separator: ", "))
        check("text design lines keep their order", mixed.isEmpty, mixed.joined(separator: ", "))
        let pictures = await spread(TextTemplates.all) { TemplatePreview.design($0) }
        check("every text design has a preview", pictures.allSatisfy { $0 != nil })
        sheet("designs", zip(TextTemplates.all, pictures).compactMap { d, i in i.map { (d.name, $0) } })
        let cards = await spread(EditStyle.all) { TemplatePreview.style($0) }
        check("every video template has a preview", cards.allSatisfy { $0 != nil })
        sheet("cards", zip(EditStyle.all, cards).compactMap { s, i in i.map { (s.name, $0) } })
    }

    private static func units(_ store: ProjectStore, _ m: URL) async throws {
        let f = try temp()
        // Editing a design as a unit.
        var p = Project(); p.name = "Self test"
        let pf = ProjectStore.folder(p.id)
        defer { try? FileManager.default.removeItem(at: pf) }
        p.clips = [clip(try await MediaKit.add(m.appendingPathComponent("b.mp4"), to: pf))]
        // Temporary files move into the project; everything else is copied.
        let loose = URL.temporaryDirectory.appendingPathComponent("st-loose.mp4"), source = m.appendingPathComponent("a.mp4")
        try? FileManager.default.removeItem(at: loose); try FileManager.default.copyItem(at: source, to: loose)
        let moved = try await MediaKit.add(loose, to: pf)
        check("importing leaves no temporary copy", !FileManager.default.fileExists(atPath: loose.path) && FileManager.default.fileExists(atPath: pf.appendingPathComponent(moved.file).path) && FileManager.default.fileExists(atPath: source.path))
        let e = EditorModel(project: p, store: store)
        e.addDesign(TextTemplates.named("Weekend slab")!)
        let was = e.project.texts, steps = e.undoStack.count
        check("design added in one undo step", was.count == 3 && steps == 1 && Set(was.map(\.group)).count == 1)
        e.place("move") { $0.x += 0.1; $0.scale *= 0.5 }
        let now = e.project.texts, i = was.firstIndex { $0.id == e.selection?.id }!, o = i == 0 ? 1 : 0
        check("design moves and scales as one", abs((now[o].transform.y - now[i].transform.y) - (was[o].transform.y - was[i].transform.y) / 2) < 0.001 && abs(now[o].transform.x - was[o].transform.x - 0.1) < 0.03)
        e.editText { $0.duration -= 0.5 }
        check("design trims as one", zip(e.project.texts, now).allSatisfy { abs($0.end - $1.end + 0.5) < 0.01 })
        let gapBefore = e.project.texts[2].transform.y - e.project.texts[0].transform.y
        e.editText { $0.text = "WEEKEND SALE STARTS ON FRIDAY MORNING" }
        check("longer words push other lines away", e.project.texts[2].transform.y - e.project.texts[0].transform.y > gapBefore + 0.01)
        e.duplicateSelected(); check("design duplicates whole", e.project.texts.count == 6 && Set(e.project.texts.map(\.group)).count == 2)
        e.deleteDesign(); check("design deletes whole", e.project.texts.count == 3)
        for _ in 0..<20 { e.undo() }; check("undo returns to no text", e.project.texts.isEmpty)
        e.close()
        let font = try FontLibrary.add(Bundle.main.url(forResource: "Lobster-Regular", withExtension: "ttf")!)
        check("font import keeps the file", font == "Lobster-Regular" && FontLibrary.imported.contains(font)); try? FileManager.default.removeItem(at: URL.documentsDirectory.appendingPathComponent("Fonts/Lobster-Regular.ttf"))
        do { _ = try FontLibrary.add(m.appendingPathComponent("photo.jpg")); check("bad font refused", false) } catch { check("bad font refused", true) }
        await withTaskGroup(of: (String, Double, Double).self) { g in
            for l in AudioLab.loops { g.addTask { let t = Date(), r = try? await AudioLab.synth(l.name, in: f); return (l.name, r?.duration ?? 0, Date().timeIntervalSince(t)) } }
            for await r in g { check("music \(r.0)", r.1 > 4, String(format: "%.1fs made in %.2fs", r.1, r.2)) }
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
        var p = Project(); p.name = photo ? "Self test demo photo" : "Self test demo"
        for old in store.projects where old.name == p.name { store.delete(old) }
        let f = ProjectStore.folder(p.id)
        // `-file name` opens that one file, for checking layouts at different shapes.
        let args = ProcessInfo.processInfo.arguments
        if let n = args.firstIndex(of: "-file") { p.isPhoto = photo; p.clips = [clip(try await MediaKit.add(m.appendingPathComponent(args[n + 1]), to: f))]; try store.save(p); return p }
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
