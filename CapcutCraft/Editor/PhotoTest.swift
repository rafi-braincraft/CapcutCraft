#if DEBUG
import CoreImage
import os
import SwiftUI
import UIKit
import Vision

/// Checks of the photo editor: its engine, its screen in every mode, and how fast it follows a finger.
extension SelfTest {
    static weak var desk: PhotoDesk?

    private static func drawn(_ i: CIImage) -> CGImage { SceneRenderer.context.createCGImage(i, from: i.extent)! }
    private static func paint(_ w: Int, _ h: Int, _ f: @escaping (CGContext) -> Void) -> CGImage {
        let g = UIGraphicsImageRendererFormat(); g.scale = 1; g.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: g).image { f($0.cgContext) }.cgImage!
    }
    private static func grey(_ p: (Int, Int, Int)) -> Int { max(p.0, p.1, p.2) - min(p.0, p.1, p.2) }

    /// Lens blur on a photo and on a video of the same scene: a figure in front of a landscape with small lights.
    static func refocus(_ m: URL) async throws {
        let f = try temp()
        var tiles: [(String, CGImage)] = []
        for (kind, file) in [("photo", "scene.jpg"), ("video", "person.mp4")] {
            let c = clip(try await MediaKit.add(m.appendingPathComponent(file), to: f))
            func shot(_ name: String, _ blur: Double, _ focus: Double, _ range: Double) async throws -> CGImage {
                var p = Project(isPhoto: kind == "photo"); p.clips = [c]
                p.clips[0].adjust[.blurAmount] = blur; p.clips[0].adjust[.focusPoint] = focus; p.clips[0].adjust[.focusRange] = range
                let i = try await Exporter.still(p, folder: f, at: kind == "photo" ? 0 : 0.6, short: 1080)
                tiles.append(("\(kind) \(name)", i)); return i
            }
            let plain = try await shot("plain", 0, 0.5, 0.2), on = try await shot("blur 100, focus on the figure", 1, 0.5, 0), behind = try await shot("blur 100, focus far", 1, 1, 0)
            _ = try await shot("blur 100, focus near", 1, 0, 0); _ = try await shot("blur 50, range 20", 0.5, 0.5, 0.2); _ = try await shot("blur 100, range 60", 1, 0.5, 0.6)
            let w = Double(plain.width), face = CGRect(x: w * 0.41, y: w * 0.42, width: w * 0.12, height: w * 0.18), road = CGRect(x: w * 0.06, y: w * 0.56, width: w * 0.22, height: w * 0.12)
            func left(_ i: CGImage, _ r: CGRect) -> Double { edges(i, r) / max(edges(plain, r), 0.01) }
            check("\(kind): the figure stays sharp and what is behind it blurs", left(on, face) > 0.85 && left(on, road) < 0.4, String(format: "%.2f and %.2f", left(on, face), left(on, road)))
            check("\(kind): with the focus far away the figure blurs", left(behind, face) < 0.4 && left(behind, road) > left(on, road) * 1.5, String(format: "%.2f and %.2f", left(behind, face), left(behind, road)))
        }
        let w = 440.0, r = UIGraphicsImageRenderer(size: CGSize(width: w * 4, height: (w + 18) * 3), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
        try r.jpegData(withCompressionQuality: 0.9) { c in
            UIColor.black.setFill(); c.fill(r.format.bounds)
            for (n, t) in tiles.enumerated() {
                let x = Double(n % 4) * w, y = Double(n / 4) * (w + 18)
                UIImage(cgImage: t.1).draw(in: CGRect(x: x, y: y, width: w - 3, height: w - 3))
                (t.0 as NSString).draw(at: CGPoint(x: x + 3, y: y + w - 1), withAttributes: [.font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor.white])
            }
        }.write(to: URL.documentsDirectory.appendingPathComponent("refocus.jpg"))
        for (name, n) in [("refocus-photo", 1), ("refocus-video", 7)] { try UIImage(cgImage: tiles[n].1).jpegData(compressionQuality: 0.92)?.write(to: URL.documentsDirectory.appendingPathComponent("\(name).jpg")) }
    }

    static func photoTools(_ m: URL) async throws {
        let f = try temp(), owl = try await MediaKit.add(m.appendingPathComponent("subject.jpg"), to: f), raw = SceneRenderer.still(owl.file, in: f)!
        let k = 480 / raw.extent.width, small = CIImage(cgImage: drawn(raw.transformed(by: .init(scaleX: k, y: k)))), plain = drawn(small)

        // Black and white, with the colours still deciding how bright each part gets.
        var a = Adjustments(); a.mono = true
        let bw = drawn(ColorEngine.adjust(small, a, time: 0))
        check("black and white leaves no colour", stride(from: 0.1, to: 1, by: 0.2).allSatisfy { grey(pixel(bw, $0, 0.5)) <= 2 })
        let red = RGBA(r: 0.8, g: 0.2, b: 0.2).image(CGRect(x: 0, y: 0, width: 8, height: 8))
        var b = a; b.hsl[0].lightness = 0.8
        check("the colour mix works in black and white", pixel(drawn(ColorEngine.adjust(red, b, time: 0)), 0.5, 0.5).0 > pixel(drawn(ColorEngine.adjust(red, a, time: 0)), 0.5, 0.5).0 + 12)

        // Grading moves only its own part of the range.
        let steps = paint(300, 100) { c in for (n, v) in [0.15, 0.5, 0.85].enumerated() { c.setFillColor(CGColor(srgbRed: v, green: v, blue: v, alpha: 1)); c.fill(CGRect(x: n * 100, y: 0, width: 100, height: 100)) } }
        var graded: [[Int]] = []
        for n in 0..<3 {
            var g = Adjustments(); g.grade = Array(repeating: ColorPush(), count: 3); g.grade![n] = ColorPush(hue: 0.6, strength: 1)
            let i = drawn(ColorEngine.adjust(CIImage(cgImage: steps), g, time: 0))
            graded.append([1.0 / 6, 0.5, 5.0 / 6].map { let p = pixel(i, $0, 0.5); return p.2 - p.0 })
        }
        check("each grading wheel colours its own part", (0..<3).allSatisfy { n in graded[n][n] == graded[n].max()! && graded[n][n] > 12 }, "\(graded)")

        // Lens shapes: lights in the dark take the shape and stay about as bright.
        let lights = paint(600, 600) { c in
            c.setFillColor(CGColor(gray: 0.04, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
            c.setFillColor(CGColor(gray: 1, alpha: 1)); for x in 0..<4 { for y in 0..<4 { c.fillEllipse(in: CGRect(x: 60 + x * 150, y: 60 + y * 150, width: 14, height: 14)) } }
        }
        let far = CIImage(cgImage: lights), nobody = Craft.Depth.guess(RGBA.black.image(far.extent), over: far.extent)
        var shapes: [(String, CGImage)] = []
        for s in LensShape.allCases { var l = Adjustments(); l[.blurAmount] = 0.8; l[.focusPoint] = 0; l.lens = s; shapes.append((s.title, drawn(ColorEngine.adjust(far, l, time: 0) { nobody }))) }
        let light = shapes.map { s in Double(pixels(s.1).enumerated().reduce(0) { $1.offset % 4 == 0 ? $0 + Int($1.element) : $0 }) / 57600 }
        var same: [String] = []
        for i in 0..<shapes.count { for j in (i + 1)..<shapes.count where diff(shapes[i].1, shapes[j].1) < 0.4 { same.append("\(shapes[i].0)=\(shapes[j].0)") } }
        check("the five lens shapes differ", same.isEmpty, same.joined(separator: ", ")); check("no lens shape makes lights brighter or darker", light.max()! < light.min()! * 1.35, light.map { String(format: "%.1f", $0) }.joined(separator: ", "))

        // Focus where the finger points: on the owl it is the subject, on the ground behind it further away.
        let c = clip(owl)
        let onIt = await PhotoTools.focus(c, at: CGPoint(x: 0.5, y: 0.5), in: f) ?? -1, behind = await PhotoTools.focus(c, at: CGPoint(x: 0.04, y: 0.08), in: f) ?? -1
        func sharp(_ i: CGImage, _ r: CGRect) -> Double { edges(i, r) }
        var p = Project(isPhoto: true); p.clips = [c]; p.clips[0].adjust[.blurAmount] = 0.7; p.clips[0].adjust[.focusPoint] = behind
        let back = try await Exporter.still(p, folder: f, at: 0, short: 480)
        p.clips[0].adjust[.focusPoint] = onIt
        let front = try await Exporter.still(p, folder: f, at: 0, short: 480), mid = CGRect(x: Double(front.width) * 0.4, y: Double(front.height) * 0.4, width: Double(front.width) * 0.2, height: Double(front.height) * 0.2)
        p.clips[0].adjust = Adjustments()
        let all = try await Exporter.still(p, folder: f, at: 0, short: 480)
        check("the place that was tapped stays sharp", sharp(front, mid) > sharp(all, mid) * 0.85, String(format: "%.0f of %.0f, focus at %.2f", sharp(front, mid), sharp(all, mid), onIt))
        check("focusing behind the subject blurs it", behind > onIt + 0.1 && sharp(back, mid) < sharp(front, mid) * 0.7, String(format: "%.0f and %.0f, focus at %.2f", sharp(back, mid), sharp(front, mid), behind))

        // The grey picker takes a colour cast away.
        var worst = 0
        for (r, g, b) in [(0.62, 0.5, 0.36), (0.4, 0.48, 0.62), (0.46, 0.55, 0.45)] {
            let card = paint(200, 200) { c in c.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 200, height: 200)) }
            let one = clip(try MediaKit.add(card, to: f, name: "card"))
            guard let n = await PhotoTools.neutral(one, at: CGPoint(x: 0.5, y: 0.5), in: f) else { worst = 255; break }
            var q = Project(isPhoto: true); q.clips = [one]; q.clips[0].adjust[.temperature] = n.temperature; q.clips[0].adjust[.tint] = n.tint
            worst = max(worst, grey(pixel(try await Exporter.still(q, folder: f, at: 0, short: 100), 0.5, 0.5)))
        }
        check("the grey picker makes the spot grey", worst <= 12, "off by \(worst) of 255")

        // A tilted horizon is found, and straightening by that makes it level.
        let sea = paint(900, 600) { c in
            c.setFillColor(CGColor(srgbRed: 0.62, green: 0.78, blue: 0.95, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
            c.translateBy(x: 450, y: 330); c.rotate(by: 6 * .pi / 180); c.setFillColor(CGColor(srgbRed: 0.1, green: 0.25, blue: 0.4, alpha: 1)); c.fill(CGRect(x: -900, y: 0, width: 1800, height: 900))
            // Waves and clouds: Vision doesn't take two flat colours for a landscape.
            var s: UInt64 = 9
            func r() -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Double(s % 10000) / 10000 }
            for _ in 0..<2600 { let y = pow(r(), 1.6) * 420, v = r(); c.setFillColor(CGColor(srgbRed: 0.1 + 0.15 * v, green: 0.25 + 0.3 * v, blue: 0.4 + 0.3 * v, alpha: 0.8)); c.fill(CGRect(x: r() * 1500 - 750, y: y + 2, width: 6 + y * 0.25 * r(), height: 1 + y * 0.012)) }
            for _ in 0..<40 { c.setFillColor(CGColor(gray: 1, alpha: 0.25)); c.fillEllipse(in: CGRect(x: r() * 1200 - 600, y: -60 - r() * 220, width: 60 + r() * 160, height: 14 + r() * 26)) }
        }
        var tilted = clip(try MediaKit.add(sea, to: f, name: "sea"))
        if let found = await PhotoTools.level(tilted, in: f) {
            tilted.straighten = found
            var q = Project(isPhoto: true); q.clips = [tilted]
            let i = try await Exporter.still(q, folder: f, at: 0, short: 400)
            // The row where the sea begins, on both sides.
            func edge(_ x: Double) -> Int { (0..<200).first { pixel(i, x, (Double($0) + 0.5) / 200).0 < 90 } ?? 200 }
            check("a tilted horizon becomes level", abs(edge(0.1) - edge(0.9)) <= 5 && (40..<160).contains(edge(0.5)), String(format: "%.1f°, sea begins at %d and %d of 200", found, edge(0.1), edge(0.9)))
        } else { check("a tilted horizon becomes level", false, "nothing found") }

        // Erasing finds the right spot on the photo however it is turned, cropped, mirrored and moved, and leaves the rest alone.
        let dot = CGPoint(x: 260, y: 420), field = paint(1200, 900) { c in
            for y in 0..<90 { for x in 0..<120 { let v = 0.35 + 0.12 * Double((x &* 73_856_093 ^ y &* 19_349_663) & 255) / 255; c.setFillColor(CGColor(srgbRed: v * 0.7, green: v * 1.3, blue: v * 0.5, alpha: 1)); c.fill(CGRect(x: x * 10, y: y * 10, width: 10, height: 10)) } }
            c.setFillColor(CGColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)); c.fillEllipse(in: CGRect(x: dot.x - 45, y: dot.y - 45, width: 90, height: 90))
        }
        let place = clip(try MediaKit.add(field, to: f, name: "field"))
        func reds(_ i: CGImage) -> Int { let p = pixels(i); return stride(from: 0, to: p.count, by: 4).filter { p[$0] > 170 && p[$0 + 1] < 70 }.count }
        var missed: [String] = []
        for (name, change) in [("plain", { _ in }), ("turned", { $0.turns = 1 }), ("mirrored and straightened", { $0.flipH = true; $0.straighten = 8 }), ("cropped", { $0.crop = [0.05, 0.2, 0.5, 0.6] }),
                               ("moved", { $0.transform = Transform2D(x: 0.1, y: -0.05, scale: 0.7, rotation: 20) }), ("all of it", { $0.turns = 3; $0.flipV = true; $0.straighten = -5; $0.crop = [0.1, 0.1, 0.8, 0.85]; $0.transform = Transform2D(x: -0.05, y: 0.04, scale: 0.9, rotation: -10) })] as [(String, (inout Clip) -> Void)] {
            var q = Project(isPhoto: true); q.ratio = .r1x1; q.clips = [place]; change(&q.clips[0])
            let before = try await Exporter.still(q, folder: f, at: 0, short: 600), px = pixels(before, 600)
            // Paint where the dot is on the canvas.
            var sx = 0, sy = 0, n = 0
            for i in stride(from: 0, to: px.count, by: 4) where px[i] > 170 && px[i + 1] < 70 { sx += (i / 4) % 600; sy += (i / 4) / 600; n += 1 }
            guard n > 50 else { missed.append("\(name): no dot"); continue }
            let at = CGPoint(x: Double(sx) / Double(n) / 600, y: Double(sy) / Double(n) / 600), wide = 2.5 * (Double(n) / .pi).squareRoot() / 600
            let made = try await PhotoTools.erase([BrushStroke(points: [at], width: wide)], from: q.clips[0], canvas: q.size(short: 2000), in: f) { _ in }
            q.clips[0].original = q.clips[0].media; q.clips[0].media = try await MediaKit.keep(made, in: f, name: "field")
            let left = reds(try await Exporter.still(q, folder: f, at: 0, short: 600)), corner = abs(pixel(made, 0.95, 0.95).1 - pixel(field, 0.95, 0.95).1)
            if left > 0 || corner > 6 { missed.append("\(name): \(left) left, corner off by \(corner)") }
        }
        check("the eraser hits the right spot in every position", missed.isEmpty, missed.joined(separator: "; "))
        let t0 = Date(), big = clip(owl)
        _ = try await PhotoTools.erase([BrushStroke(points: [CGPoint(x: 0.3, y: 0.2), CGPoint(x: 0.4, y: 0.25)], width: 0.08)], from: big, canvas: CGSize(width: 2000, height: 2000 / owl.aspect), in: f) { _ in }
        say(String(format: "INFO  erasing from %.0fx%.0f took %.1fs", owl.width, owl.height, Date().timeIntervalSince(t0)))

        // Styles: every line of the table is understood, and each one shows.
        let typos = PhotoStyle.all.filter { s in s.look.map { Look.byName[$0] == nil } ?? false }.map(\.name)
        check("styles use real looks and sliders", typos.isEmpty && PhotoStyle.unread.isEmpty && Set(PhotoStyle.all.map(\.id)).count == PhotoStyle.all.count, (typos + PhotoStyle.unread).joined(separator: ", "))
        var tiles: [(String, CGImage)] = [("Original", plain)], faint: [String] = []
        for s in PhotoStyle.all { let i = drawn(StylesPanel.show(s, on: small)); tiles.append((s.name, i)); if diff(i, plain) < 2 { faint.append(s.name) } }
        check("all \(PhotoStyle.all.count) styles can be seen", faint.isEmpty, faint.joined(separator: ", ")); sheet("photostyles", tiles); sheet("lenses", shapes)
        let shelf = StyleShelf.shared, had = shelf.mine
        var mine = clip(owl); mine.look = "Clean"; mine.adjust[.exposure] = 0.2
        shelf.add("Self test", from: mine); let kept = shelf.mine.first
        check("own styles are kept", kept?.look == "Clean" && kept?.adjust[.exposure] == 0.2 && shelf.mine.count == had.count + 1)
        if let kept { shelf.remove(kept) }
        check("own styles can be removed", shelf.mine == had)

        // Files: full size, solid ones as JPEG, see-through ones as PNG, and never with the place it was taken.
        var q = Project(isPhoto: true); q.clips = [clip(owl)]
        let one = try await Exporter.photo(q, folder: f)
        q.clips[0].cutout = true; q.background.color = .clear
        let two = try await Exporter.photo(q, folder: f)
        func about(_ u: URL) -> [CFString: Any] { CGImageSourceCreateWithURL(u as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:] }
        let one1 = about(one), two2 = about(two), wide = min(Double(one1[kCGImagePropertyPixelWidth] as? Int ?? 0), Double(one1[kCGImagePropertyPixelHeight] as? Int ?? 0))
        check("a photo is saved at its full size as JPEG", one.pathExtension == "jpg" && abs(wide - Double(q.photoSide ?? 0)) <= 2 && one1[kCGImagePropertyGPSDictionary] == nil, "\(Int(wide)) of \(q.photoSide ?? 0)")
        check("a see-through photo is saved as PNG", two.pathExtension == "png" && two2[kCGImagePropertyHasAlpha] as? Bool == true)
        for u in [one, two] { try? FileManager.default.removeItem(at: u) }
        try? FileManager.default.removeItem(at: f)
    }

    /// How much neighbouring pixels differ inside part of a picture.
    private static func edges(_ i: CGImage, _ r: CGRect) -> Double {
        guard let cut = i.cropping(to: r.integral) else { return 0 }
        let n = 96, p = pixels(cut, n)
        var sum = 0
        for y in 0..<n { for x in 1..<n { sum += abs(Int(p[(y * n + x) * 4 + 1]) - Int(p[(y * n + x - 1) * 4 + 1])) } }
        return Double(sum) / Double(n)
    }

    // MARK: The screen

    /// Opens the photo editor for every shape in the media folder and measures it in every mode.
    static func photoScreens(_ store: ProjectStore, _ m: URL, open: @escaping (Project?) -> Void) async throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: m.path).filter { $0.range(of: #"^p\d+x\d+\.jpg$"#, options: .regularExpression) != nil }.sorted()
        guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        var bad: [String] = [], count = 0, seen = 0, waits: [Double] = []
        func settle() async throws { var last = frames, same = 0; for _ in 0..<40 where same < 3 { try await Task.sleep(for: .milliseconds(30)); same = frames == last ? same + 1 : 0; last = frames } }
        /// Changes something without animation, so what was there before is gone at once.
        func go(_ f: () -> Void) async throws { var t = Transaction(animation: nil); t.disablesAnimations = true; withTransaction(t, f); try await settle() }
        func measure(_ n: String, crop: Bool = false) {
            let safe = w.bounds.inset(by: w.safeAreaInsets)
            guard let top = frames["header"], let pic = frames["picture"], let low = frames["bottom"] else { bad.append("\(n): parts missing"); return }
            func want(_ ok: Bool, _ what: String) { if !ok { bad.append("\(n): \(what)") } }
            want(top.minY >= safe.minY - 0.5, "header in the status bar"); want(low.maxY <= safe.maxY + 0.5, "bottom \(Int(low.maxY - safe.maxY)) pt too low")
            want(pic.minY >= top.maxY - 1, "photo under the header"); want(pic.minX >= -0.5 && pic.maxX <= w.bounds.width + 0.5, "photo wider than the screen")
            // Only a tall photo may reach under the panel, and only a little.
            want(pic.maxY - low.minY <= pic.height * 0.21 + 1, "\(Int(pic.maxY - low.minY)) of \(Int(pic.height)) pt hidden"); want(min(pic.width, pic.height) >= 40, "photo only \(Int(pic.width))x\(Int(pic.height))")
            if crop { want(pic.minX >= 26 && pic.maxY <= low.minY - 8, "no room for the crop handles") }
            let rows = Self.rows(frames)
            for (i, a) in rows.enumerated() { for b in rows[(i + 1)...] { let x = a.value.intersection(b.value); if x.width > 8, x.height > 4 { bad.append("\(n): \(a.key) covers \(b.key)") } } }
            count += 1; seen += rows.count
            if n.hasPrefix(names[0]) { photograph(n.replacingOccurrences(of: names[0] + " ", with: "")) }
        }
        func visit(_ n: String) async throws {
            var p = Project(); p.name = "Self test"; p.isPhoto = true
            p.clips = [clip(try await MediaKit.add(m.appendingPathComponent(n), to: ProjectStore.folder(p.id)))]
            frames = [:]; live = nil; desk = nil
            StageArtist.times.withLock { $0 = [] }
            let began = Date()
            open(p)
            for _ in 0..<200 where live == nil || desk == nil || StageArtist.times.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(15)) }
            waits.append(Date().timeIntervalSince(began))
            guard let e = live, let d = desk else { bad.append("\(n) didn't open"); return }
            if e.selectedClip == nil { bad.append("\(n): nothing is selected, so sliders do nothing") }
            for mode in PhotoMode.allCases {
                try await go { d.choose(mode, e) }; measure("\(n) \(mode.rawValue)", crop: mode == .crop)
            }
            // A few shapes also go through every page, sub-screen and mask.
            if n == names.first || n == "p1080x1440.jpg" {
                try await go { d.choose(.adjust, e) }
                for q in AdjustPage.allCases { try await go { d.page = q }; measure("\(n) \(q.rawValue)") }
                for s in [PhotoSub.curve, .grading, .mix, .lens] { try await go { d.open(s, e) }; measure("\(n) \(s.rawValue)"); try await go { d.shut(e, keep: false) } }
                try await go { d.choose(.masking, e) }
                for k in AreaMask.Kind.allCases { try await go { e.addArea(k); d.maskPage = .depth }; measure("\(n) mask \(k.rawValue)"); try await go { d.maskPage = .light }; measure("\(n) mask light") }
                // Whichever mask is chosen, its button is in view.
                for (i, x) in Array(e.areas.enumerated()).reversed() + Array(e.areas.enumerated()) {
                    try await go { e.selection = .effect(x.id) }; try await Task.sleep(for: .milliseconds(500))
                    guard let chip = frames["mask button \(i)"], let row = frames["row masks"] else { bad.append("\(n): no mask is chosen"); break }
                    if chip.minX < row.minX + 63 || chip.maxX > row.maxX - 111 { bad.append("\(n): the button of \(x.area?.kind.rawValue ?? "a mask") is cut off, \(Int(chip.minX - row.minX - 64)) and \(Int(row.maxX - 112 - chip.maxX))") }
                }
                try await go { e.addText("Your text") }; measure("\(n) text chosen")
                if d.mode != .text { bad.append("\(n): a new text doesn't open the text tools") }
                for q in [Panel.textStyle, .designs, .transform] { try await go { e.panel = q }; measure("\(n) \(q)") }
                e.panel = nil
            }
        }
        for n in names {
            try await visit(n)
            open(nil)
            for _ in 0..<60 where live != nil { try await Task.sleep(for: .milliseconds(50)) }
            if live != nil { bad.append("\(n): the editor stayed in memory after closing") }
        }
        bind("album-photo")
        for p in store.projects where p.name == "Self test" { store.delete(p) }
        try? bad.joined(separator: "\n").write(to: URL.documentsDirectory.appending(path: "faults.txt"), atomically: true, encoding: .utf8)
        check("photo editor fits in all \(count) states", bad.isEmpty && count >= names.count * PhotoMode.allCases.count, bad.isEmpty ? "\(names.count) shapes, \(seen) rows measured" : "\(bad.count) faults, first: " + bad.prefix(8).joined(separator: " | "))
        say(String(format: "INFO  photo on screen after %.2fs at the median, %.2fs at most", waits.sorted()[waits.count / 2], waits.max()!))
    }

    /// Slides, zooms and paints on a large photo while every screen refresh is timed.
    static func photoSpeed(_ store: ProjectStore, _ m: URL, open: @escaping (Project?) -> Void) async throws {
        var p = Project(); p.name = "Self test"; p.isPhoto = true
        // Twelve megapixels, like a camera's.
        let f = ProjectStore.folder(p.id), src = CIImage(contentsOf: m.appendingPathComponent("p1080x1440.jpg"))!, k = 3024 / src.extent.width
        p.clips = [clip(try await MediaKit.keep(drawn(src.transformed(by: .init(scaleX: k, y: k))), in: f, name: "large"))]
        live = nil; desk = nil
        open(p)
        for _ in 0..<200 where live == nil || desk == nil { try await Task.sleep(for: .milliseconds(15)) }
        guard let e = live, let d = desk else { return check("the large photo opened", false) }
        try await Task.sleep(for: .milliseconds(900))
        var slow: [String] = []
        func note(_ n: String, _ seconds: Double = 1.6, _ step: @escaping (Double) -> Void) async {
            StageArtist.times.withLock { $0 = [] }
            let r = await FrameMeter.run(seconds, step), t = StageArtist.times.withLock { $0 }.sorted()
            say("INFO  \(n.padding(toLength: 26, withPad: " ", startingAt: 0)) \(String(format: "%3.0f pictures a second, %.1f ms each at the median, %.1f at most", Double(t.count) / seconds, t.isEmpty ? 0 : t[t.count / 2], t.last ?? 0)); screen \(r.text)")
            if Double(t.count) / seconds < 30 { slow.append(n) }
        }
        await note("exposure slider") { t in e.setAdjust("x") { $0[.exposure] = 0.5 * sin(t * 4) } }
        await note("clarity slider") { t in e.setAdjust("c") { $0[.clarity] = 0.5 + 0.5 * sin(t * 4) } }
        e.setAdjust(nil) { $0 = Adjustments() }
        d.open(.lens, e); e.setAdjust(nil) { $0[.blurAmount] = 0.5 }; try await Task.sleep(for: .milliseconds(900))
        await note("lens blur slider") { t in e.setAdjust("l") { $0[.blurAmount] = 0.5 + 0.4 * sin(t * 4) } }
        d.shut(e, keep: false)
        e.editClip { PhotoStyle.all.first { $0.name == "Old lens" }!.put(on: &$0) }
        await note("eight sliders and a look") { t in e.setAdjust("x") { $0[.exposure] = 0.3 * sin(t * 4) } }
        await note("zooming") { t in d.stage.zoom = 1 + 1.5 * (1 - cos(t * 3)) / 2 }
        d.stage.reset()
        d.choose(.crop, e)
        await note("straightening") { t in e.editClip("s") { $0.straighten = 10 * sin(t * 3) } }
        d.choose(.masking, e); e.addArea(.brush); d.maskPage = .depth
        await note("painting a mask") { t in
            let q = CGPoint(x: 0.5 + 0.3 * cos(t * 5), y: 0.5 + 0.3 * sin(t * 4))
            if d.stroke == nil { d.stroke = BrushStroke(points: [q], width: 0.12) } else { d.stroke!.points.append(q) }
        }
        d.stroke = nil
        check("the photo follows the finger", slow.isEmpty, slow.joined(separator: ", "))
        say("INFO  memory with a 12 megapixel photo open: \(FrameMeter.megabytes()) MB")
        open(nil)
        for _ in 0..<60 where live != nil { try await Task.sleep(for: .milliseconds(50)) }
        for p in store.projects where p.name == "Self test" { store.delete(p) }
        try? FileManager.default.removeItem(at: f)
    }
}
#endif
