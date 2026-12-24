#if DEBUG
import CoreImage
import os
import UIKit

/// Checks for what came with AdjustKit and CraftKit: the added sliders, looks and effects, retouching, depth, straightening and local areas.
extension SelfTest {
    static func craft(_ m: URL) async throws {
        let f = try temp(), context = SceneRenderer.context
        let owl = try await MediaKit.add(m.appendingPathComponent("subject.jpg"), to: f), scene = try await MediaKit.add(m.appendingPathComponent("detail.jpg"), to: f)
        let painting = try await MediaKit.add(m.appendingPathComponent("portrait.jpg"), to: f), square = CGRect(x: 0, y: 0, width: 480, height: 480)
        func fitted(_ r: MediaRef) -> CIImage { var c = clip(r); c.fill = true; return SceneRenderer.shaped(SceneRenderer.still(r.file, in: f)!, c, SceneRenderer.fitSize(c, in: square.size)).cropped(to: square) }
        func made(_ i: CIImage) -> CGImage { context.createCGImage(i, from: square)! }
        // An owl in front of a street, so there is something near and something far.
        let back = fitted(scene), body = PersonCutout().cut(fitted(owl), still: "owl", object: true).turned(scale: 0.62, about: CGPoint(x: 240, y: 0))
        // Small lamps give the glints something to sit on.
        let lamps = CIImage(cgImage: UIGraphicsImageRenderer(size: square.size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { c in
            UIColor.white.setFill(); for n in 0..<60 { c.cgContext.fillEllipse(in: CGRect(x: Double(n * 97 % 470), y: Double(n * 53 % 200), width: 5, height: 5)) }
        }.cgImage!)
        let both = CIImage(cgImage: made(body.composited(over: lamps.composited(over: back)))), ref = made(both)

        // Cut out of a green wall and put on white, the owl should look as if the wall had never been there.
        let white = CIImage(color: .white).cropped(to: square), wall = CIImage(cgImage: made(body.composited(over: CIImage(color: CIColor(red: 0.05, green: 0.75, blue: 0.2)).cropped(to: square))))
        func green(_ i: CGImage) -> Double {
            let p = pixels(i); var sum = 0.0, n = 0.0
            for k in stride(from: 0, to: p.count, by: 4) { let over = Double(p[k + 1]) - Double(max(p[k], p[k + 2])); if over > 12 { sum += over; n += 1 } }
            return sum / Double(p.count / 4)
        }
        let cutter = PersonCutout(), clean = made(cutter.cut(wall, still: "wall", object: true).composited(over: white)), unfinished = made(cutter.cut(wall, still: nil, object: true).composited(over: white))
        check("a cutout carries no rim of its old background", green(clean) < 0.15 && green(clean) <= green(unfinished), String(format: "green left %.3f, without the finish %.3f", green(clean), green(unfinished)))
        sheet("cutout", [("on green", made(wall)), ("before", unfinished), ("now", clean), ("once more", made(cutter.cut(wall, still: "wall", object: true).composited(over: white)))])

        // Adjustments, both ways where they go both ways.
        let depth = Craft.Depth.read(both, file: nil)
        check("a subject is found for depth", depth.hasSubject)
        var tiles: [(String, CGImage)] = [], dead: [String] = [], numb: [String] = []
        for k in AdjustKey.allCases {
            for v in k.isPositiveOnly ? [0.6] : [0.6, -0.6] {
                var a = Adjustments(); a[k] = v
                if k == .focusPoint || k == .focusRange { a[.blurAmount] = 0.7; a[k] = 0.9 }
                let i = made(ColorEngine.adjust(both, a, time: 0.3) { depth })
                tiles.append(("\(k.title)\(v < 0 ? " -" : "")", i))
                if diff(i, ref) < 0.3 { dead.append("\(k.rawValue) \(v)") }
                var tiny = Adjustments(); tiny[k] = k.neutral + 0.006
                // Pixels start with their smallest blocks.
                if k != .pixelation, diff(made(ColorEngine.adjust(both, tiny, time: 0.3) { depth }), ref) > 2 { numb.append(k.rawValue) }
            }
        }
        check("all \(tiles.count) adjustments change the picture", dead.isEmpty, dead.joined(separator: ", ")); sheet("adjust", tiles)
        check("a touch of anything changes next to nothing", numb.isEmpty, numb.joined(separator: ", "))
        check("no slider moved leaves the picture alone", diff(made(ColorEngine.adjust(both, Adjustments(), time: 0)), ref) == 0)

        // Lens blur: the street goes soft and the owl stays sharp.
        func edges(_ i: CGImage, _ r: CGRect) -> Double {
            let e = CIImage(cgImage: i).apply("CIEdges", ["inputIntensity": 4]).cropped(to: r).apply("CIAreaAverage", ["inputExtent": CIVector(cgRect: r)])
            var p = [UInt8](repeating: 0, count: 4)
            context.render(e, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            return Double(Int(p[0]) + Int(p[1]) + Int(p[2]))
        }
        var a = Adjustments(); a[.blurAmount] = 1; a[.focusRange] = 0.1
        let near = CGRect(x: 190, y: 90, width: 100, height: 90), far = CGRect(x: 10, y: 380, width: 460, height: 90), blurred = made(ColorEngine.adjust(both, a, time: 0) { depth })
        check("lens blur keeps the subject and softens the rest", edges(blurred, near) > edges(ref, near) * 0.75 && edges(blurred, far) < edges(ref, far) * 0.6,
              String(format: "subject %.0f of %.0f, background %.0f of %.0f", edges(blurred, near), edges(ref, near), edges(blurred, far), edges(ref, far)))

        // Looks and effects.
        tiles = Look.all.map { ($0.name, made(ColorEngine.look(both, $0.name, 1, time: 0.2))) }
        dead = tiles.filter { diff($0.1, ref) < 0.5 }.map(\.0)
        check("all \(tiles.count) looks change the picture", dead.isEmpty && Set(Look.all.map(\.name)).count == Look.all.count, dead.joined(separator: ", ")); sheet("looks", tiles)
        tiles = []; dead = []; numb = []
        for n in Craft.effectNames {
            let v = [0.2, 1.1, 2.3].map { made(Effects.apply(n, to: both, time: $0, amount: 0.8)) }
            if v.contains(where: { diff($0, ref) < 0.4 }) { dead.append(n) }
            if Craft.moves(n), diff(v[0], v[1]) < 0.05 { numb.append(n) }
            tiles += zip(["", " later", " end"], v).map { (n + $0, $1) }
        }
        check("all \(Craft.effectNames.count) added effects change the picture", dead.isEmpty, dead.joined(separator: ", ")); sheet("craftfx", tiles)
        // Small lights leave the rest of the picture as bright as it was.
        let quiet = CGRect(x: 0, y: 220, width: 480, height: 200)
        func light(_ i: CIImage) -> Double { var p = [Float](repeating: 0, count: 4); context.render(i.apply("CIAreaAverage", ["inputExtent": CIVector(cgRect: quiet)]), toBitmap: &p, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil); return Double(p[0] + p[1] + p[2]) / 3 }
        let loud = ["Star sparkle", "Gold sparkle", "Rainbow sparkle", "Soft snow"].map { ($0, light(Effects.apply($0, to: both, time: 1.1, amount: 0.8)) - light(both)) }.filter { $0.1 > 0.08 || $0.1 < -0.005 }
        check("glints and snow don't brighten the whole picture", loud.isEmpty, loud.map { String(format: "%@ %.2f", $0.0, $0.1) }.joined(separator: ", "))
        let thin = (Craft.effectNames.map { ($0, opacity(Effects.apply($0, to: both, time: 1.1, amount: 0.8))) }).filter { abs($0.1 - 1) > 0.02 }
        check("added effects leave the picture solid", thin.isEmpty, thin.map { String(format: "%@ %.2f", $0.0, $0.1) }.joined(separator: ", "))
        check("the ones that move do move", numb.isEmpty, numb.joined(separator: ", "))
        let ready = Set(EffectTemplates.all.flatMap { $0.steps.map(\.name) }), missing = Craft.effectNames.filter { !ready.contains($0) || EffectTemplates.index[$0] == nil }
        check("every added effect is in the library", missing.isEmpty, missing.joined(separator: ", "))

        // Retouching, on a painting: nobody's real face is changed.
        let face = fitted(painting), plain = made(face), faces = Craft.Faces.find(in: face)
        check("a face is found", !faces.isEmpty, "\(faces.count)")
        tiles = [("Original", plain)]; dead = []
        for k in BeautyKey.allCases {
            var b = Beauty(); b[k] = 1
            let i = made(Craft.beauty(face, b, faces))
            tiles.append((k.title, i))
            // Eyes are small, the lips in this picture are closed, and its skin is already smooth.
            if diff(i, plain) < (k == .teeth ? 0 : 0.003) { dead.append(k.rawValue) }
        }
        // Uneven in brightness and a little coarser than a pixel, as skin is.
        let g = UIGraphicsImageRendererFormat(); g.scale = 1; g.opaque = true
        var seed: UInt64 = 7
        let specks = UIGraphicsImageRenderer(size: face.extent.size, format: g).image { c in
            for y in stride(from: 0, to: face.extent.height, by: 2) { for x in stride(from: 0, to: face.extent.width, by: 2) {
                seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
                c.cgContext.setFillColor(CGColor(gray: 0.42 + 0.16 * Double(seed % 1000) / 1000, alpha: 1)); c.cgContext.fill(CGRect(x: x, y: y, width: 2, height: 2))
            } }
        }.cgImage!
        let rough = CIImage(cgImage: made(CIImage(cgImage: specks).apply("CIOverlayBlendMode", ["inputBackgroundImage": face]))), cheek = CGRect(x: 180, y: 290, width: 45, height: 45)
        var soft = Beauty(); soft[.smooth] = 1
        let calm = made(Craft.beauty(rough, soft, faces)), before = edges(made(rough), cheek), after = edges(calm, cheek)
        tiles += [("Rough", made(rough)), ("Rough, smoothed", calm)]
        check("smoothing calms rough skin", after < before * 0.7, String(format: "%.0f of %.0f", after, before))
        check("retouching changes the face", dead.isEmpty, dead.joined(separator: ", ")); sheet("beauty", tiles)
        check("retouching a picture without a face does nothing", { var b = Beauty(); b[.smooth] = 1; return diff(made(Craft.beauty(back, b, Craft.Faces.find(in: back))), made(back)) == 0 }())

        // Through a project: turned, straightened, cropped, on part of the picture.
        let four = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 200), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).pngData { c in
            for (n, k) in [UIColor.red, .green, .blue, .white].enumerated() { k.setFill(); c.fill(CGRect(x: Double(n % 2) * 200, y: Double(n / 2) * 100, width: 200, height: 100)) }
        }
        let file = f.appendingPathComponent("four.png"); try four.write(to: file)
        var p = Project(isPhoto: true); p.clips = [clip(try await MediaKit.add(file, to: f))]
        func shot(_ q: Project, _ short: Double = 300) async throws -> CGImage { try await Exporter.still(q, folder: f, at: 0, short: short) }
        p.clips[0].turns = 1
        var i = try await shot(p)
        // A clockwise turn brings the bottom left corner to the top left.
        check("a quarter turn is clockwise and swaps the sides", i.height == i.width * 2 && pixel(i, 0.2, 0.2).2 > 200 && pixel(i, 0.2, 0.2).0 < 60 && isRed(pixel(i, 0.8, 0.2)), "\(i.width)x\(i.height) \(pixel(i, 0.2, 0.2)) \(pixel(i, 0.8, 0.2))")
        p.clips[0].crop = [0, 0, 1, 0.5]
        i = try await shot(p); check("the crop counts in the turned picture", i.width == i.height && isRed(pixel(i, 0.8, 0.9)), "\(i.width)x\(i.height) \(pixel(i, 0.8, 0.9))")
        p.clips[0].turns = nil; p.clips[0].crop = [0, 0, 1, 1]; p.clips[0].straighten = 12
        i = try await shot(p)
        let corners = [(0.005, 0.01), (0.995, 0.01), (0.005, 0.99), (0.995, 0.99)].map { pixel(i, $0.0, $0.1) }
        check("straightening leaves no empty corners", i.width == i.height * 2 && corners.allSatisfy { $0.0 + $0.1 + $0.2 > 150 }, "\(corners)")
        check("straightening turns clockwise", isRed(pixel(i, 0.49, 0.25)) || pixel(i, 0.52, 0.12).0 > 180, "\(pixel(i, 0.52, 0.12))")
        p.clips[0] = clip(owl); p.clips[0].fill = true
        let whole = try await shot(p)
        dead = []; tiles = [("whole", whole)]
        for kind in AreaMask.Kind.allCases {
            var e = EffectItem(kind: .adjust, name: "Adjust", start: 0); e.adjust[.exposure] = -1; e.duration = 3; e.area = AreaMask(kind: kind)
            if kind == .gradient { e.area!.shape.y = 0 }
            if kind == .brush { e.area!.strokes = [BrushStroke(points: [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.9, y: 0.1)], width: 0.12)] }
            var q = p; q.effects = [e]
            let v = try await shot(q); tiles.append((kind.title, v))
            let part = changed(v, whole)
            if part < 0.01 || part > 0.985 { dead.append(kind.rawValue + String(format: " %.3f", part)) }
        }
        check("local adjustments change only their part", dead.isEmpty, dead.joined(separator: ", ")); sheet("areas", tiles)

        // Time per full HD frame, for what someone would really use together.
        let big = CGRect(x: 0, y: 0, width: 1080, height: 1920), hd = SceneRenderer.shaped(SceneRenderer.still(painting.file, in: f)!, { var c = clip(painting); c.fill = true; return c }(), SceneRenderer.fitSize({ var c = clip(painting); c.fill = true; return c }(), in: big.size)).cropped(to: big)
        let input = CIImage(cgImage: context.createCGImage(hd, from: big)!)
        var times: [(String, Double)] = []
        func time(_ n: String, _ work: () -> CIImage) {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 1080, 1920, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &made)
            let to = CIRenderDestination(pixelBuffer: made!)
            var all: [Double] = []
            for _ in 0..<7 { let t = Date(); _ = try? context.startTask(toRender: work(), from: big, to: to, at: .zero).waitUntilCompleted(); all.append(Date().timeIntervalSince(t) * 1000) }
            times.append((n, all.sorted()[3]))
        }
        for k in AdjustKey.allCases where k != .focusPoint && k != .focusRange {
            var a = Adjustments(); a[k] = 0.6
            time(k.title) { ColorEngine.adjust(input, a, time: 0.4) { .guess(CIImage(color: .white).cropped(to: CGRect(x: 300, y: 0, width: 480, height: 1200)).composited(over: CIImage(color: .black).cropped(to: big)), over: big) } }
        }
        for l in ["Amber 200", "Charcoal"] { time(l) { ColorEngine.look(input, l, 1) } }
        for n in Craft.effectNames { time(n) { Effects.apply(n, to: input, time: 0.4, amount: 0.7) } }
        let small = PersonCutout.small(input, side: 720)!, t0 = Date()
        for _ in 0..<5 { _ = Craft.Faces.find(in: small) }
        let find = Date().timeIntervalSince(t0) * 200, hdFaces = Craft.Faces.find(in: small)
        for k in [BeautyKey.smooth, .eyes, .slim] { var b = Beauty(); b[k] = 0.7; time("Retouch \(k.title)") { Craft.beauty(input, b, hdFaces) } }
        times.sort { $0.1 > $1.1 }
        say(String(format: "INFO  finding faces %.1f ms; slowest at 1080x1920: ", find) + times.prefix(12).map { String(format: "%@ %.1f", $0.0, $0.1) }.joined(separator: ", "))
        let slow = times.filter { $0.1 > 33 }.map(\.0)
        check("everything keeps up with 30 fps at full HD", slow.isEmpty, slow.joined(separator: ", "))
    }
}
#endif
