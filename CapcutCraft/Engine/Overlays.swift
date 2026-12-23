import CoreImage
import UIKit

extension RGBA {
    /// "ff8800" or "ff8800cc".
    nonisolated init(hex: String) {
        let v = UInt64(hex, radix: 16) ?? 0xffffff, long = hex.count > 6
        func part(_ shift: Int) -> Double { Double((v >> UInt64(shift)) & 255) / 255 }
        self = long ? RGBA(r: part(24), g: part(16), b: part(8), a: part(0)) : RGBA(r: part(16), g: part(8), b: part(0))
    }
    nonisolated func alpha(_ a: Double) -> RGBA { RGBA(r: r, g: g, b: b, a: a) }
}

/// Things drawn on top of the picture: particles, light, frames and colour washes. All procedural.
nonisolated enum Overlays {
    static let particles = ["Snow", "Rain", "Confetti", "Bokeh", "Dust", "Embers", "Hearts", "Twinkle", "Bubbles", "Petals", "Speed lines"]
    static let frames = ["Film frame", "Polaroid", "Viewfinder", "Camcorder", "Border", "Double border", "Rounded frame", "Corners", "Browser", "Story bars"]
    static let washes = ["Wash", "Duotone", "Sun rays", "Edge light", "Colour cycle", "Halftone", "Line print", "Wave", "Tiles", "Thirds", "Push in", "Drift", "Beam"]

    nonisolated(unsafe) private static let cache: NSCache<NSString, CIImage> = { let c = NSCache<NSString, CIImage>(); c.countLimit = 24; return c }()

    /// Returns nil when `name` isn't one of ours.
    static func apply(_ name: String, to i: CIImage, time t: Double, amount k: Double, color: RGBA?, second: RGBA?) -> CIImage? {
        let e = i.extent, c = CIVector(cgPoint: e.mid), side = min(e.width, e.height)
        func screen(_ top: CIImage) -> CIImage { top.cropped(to: e).apply("CIScreenBlendMode", ["inputBackgroundImage": i]).cropped(to: e) }
        if particles.contains(name) {
            guard let p = draw(e, limit: 960, { particle(name, $0, $1, t, k, color) }) else { return i }
            return ["Bokeh", "Embers", "Twinkle", "Dust"].contains(name) ? screen(p) : p.composited(over: i).cropped(to: e)
        }
        if frames.contains(name) {
            let blink = name == "Viewfinder" || name == "Camcorder" ? Int(t * 1.5) % 2 : 0, sec = name == "Camcorder" ? Int(t) : 0
            let key = "\(name)|\(e)|\(color.map { "\($0)" } ?? "")|\(k)|\(blink)|\(sec)" as NSString
            if let hit = cache.object(forKey: key) { return hit.composited(over: i).cropped(to: e) }
            guard let f = draw(e, limit: 1440, { frame(name, $0, $1, k, color ?? .white, blink == 0, sec) }) else { return i }
            cache.setObject(f, forKey: key)
            return f.composited(over: i).cropped(to: e)
        }
        switch name {
        case "Wash":
            let g = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: e.minX, y: e.maxY), "inputPoint1": CIVector(x: e.maxX, y: e.minY),
                "inputColor0": (color ?? RGBA(hex: "ff5f6d")).ci, "inputColor1": (second ?? color ?? RGBA(hex: "ffc371")).ci])!.outputImage!.cropped(to: e)
            return i.mixed(with: g.apply("CISoftLightBlendMode", ["inputBackgroundImage": i]).mixed(with: g, 0.25), k).cropped(to: e)
        case "Duotone":
            let d = i.apply("CIFalseColor", ["inputColor0": (color ?? RGBA(hex: "1b0b4b")).ci, "inputColor1": (second ?? RGBA(hex: "ff9a62")).ci])
            return i.mixed(with: d, min(k * 1.25, 1)).cropped(to: e)
        case "Sun rays":
            guard let rays = draw(e, limit: 480, { rays($0, $1, t, color ?? RGBA(hex: "ffd9a0")) }) else { return i }
            return screen(rays.bounded("CIGaussianBlur", ["inputRadius": side * 0.006]).opacity(k))
        case "Edge light":
            let g = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": c, "inputRadius0": side * 0.42, "inputRadius1": hypot(e.width, e.height) * 0.55,
                "inputColor0": CIColor.clear, "inputColor1": (color ?? RGBA(hex: "ff2fa0")).ci])!.outputImage!
            return screen(g.opacity(k * (0.75 + 0.25 * sin(t * 4))))
        case "Colour cycle": return i.mixed(with: i.apply("CIHueAdjust", ["inputAngle": t * 1.8]), k).cropped(to: e)
        case "Halftone":
            let d = i.bounded("CIDotScreen", ["inputCenter": c, "inputAngle": 0.6, "inputWidth": max(3, side * 0.014), "inputSharpness": 0.75])
            let tone = color.map { d.apply("CIFalseColor", ["inputColor0": $0.ci, "inputColor1": (second ?? .white).ci]) } ?? d.apply("CIOverlayBlendMode", ["inputBackgroundImage": i])
            return i.mixed(with: tone, min(k * 1.2, 1)).cropped(to: e)
        case "Line print":
            let d = i.bounded("CILineScreen", ["inputCenter": c, "inputAngle": 0.8, "inputWidth": max(3, side * 0.012), "inputSharpness": 0.7])
            return i.mixed(with: d.apply("CIFalseColor", ["inputColor0": (color ?? RGBA(hex: "1a1a2e")).ci, "inputColor1": (second ?? RGBA(hex: "f5efe0")).ci]), min(k * 1.2, 1)).cropped(to: e)
        case "Wave":
            var out = i
            let bands = 24, h = e.height / Double(bands)
            for n in 0..<bands {
                let r = CGRect(x: e.minX, y: e.minY + Double(n) * h, width: e.width, height: h + 1)
                out = i.clampedToExtent().moved(sin(Double(n) * 0.5 + t * 5) * side * 0.03 * k, 0).cropped(to: r.intersection(e)).composited(over: out)
            }
            return out
        case "Tiles", "Thirds":
            let n = name == "Tiles" ? 3 : 1, rows = 3
            let w = e.width / Double(n), h = e.height / Double(rows), z = max(w / e.width, h / e.height)
            let small = i.moved(-e.midX, -e.midY).transformed(by: .init(scaleX: z, y: z)).cropped(to: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
            var out = RGBA.black.image(e)
            for x in 0..<n { for y in 0..<rows { out = small.moved(e.minX + (Double(x) + 0.5) * w, e.minY + (Double(y) + 0.5) * h).composited(over: out) } }
            return out.cropped(to: e)
        case "Push in": return i.clampedToExtent().turned(scale: 1 + min(t * 0.05, 0.5) * k * 1.4, about: e.mid).cropped(to: e)
        case "Drift":
            return i.clampedToExtent().turned(scale: 1 + 0.12 * k, about: e.mid).moved(sin(t * 0.8) * side * 0.04 * k, cos(t * 0.6) * side * 0.03 * k).cropped(to: e)
        case "Beam":
            let x = e.minX + e.width * ((t * 0.45).truncatingRemainder(dividingBy: 1.4) - 0.2), w = side * 0.24
            func half(_ from: Double) -> CIImage {
                CIFilter(name: "CISmoothLinearGradient", parameters: ["inputPoint0": CIVector(x: from, y: 0), "inputPoint1": CIVector(x: x, y: 0),
                    "inputColor0": CIColor.clear, "inputColor1": (color ?? .white).ci])!.outputImage!.cropped(to: CGRect(x: min(from, x), y: e.minY - side, width: w, height: e.height + side * 2))
            }
            // Leaning, bright in the middle and soft on both sides.
            let beam = half(x - w).composited(over: half(x + w)).transformed(by: CGAffineTransform(a: 1, b: 0, c: 0.35, d: 1, tx: -0.35 * e.midY, ty: 0))
            return screen(beam.opacity(0.7 * k))
        default: return nil
        }
    }

    /// Draws at a capped size and scales up, so particles cost the same at 720p and 4K. The context is y-down.
    private static func draw(_ e: CGRect, limit: Double, _ f: (CGContext, CGSize) -> Void) -> CIImage? {
        let z = min(1, limit / max(e.width, e.height)), size = CGSize(width: max(2, (e.width * z).rounded()), height: max(2, (e.height * z).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = false; format.preferredRange = .standard
        guard let cg = UIGraphicsImageRenderer(size: size, format: format).image(actions: { f($0.cgContext, size) }).cgImage else { return nil }
        return CIImage(cgImage: cg).transformed(by: .init(scaleX: e.width / size.width, y: e.height / size.height)).moved(e.minX, e.minY)
    }

    /// Shafts of light fanning out from the top right corner.
    private static func rays(_ g: CGContext, _ s: CGSize, _ t: Double, _ c: RGBA) {
        let far = hypot(s.width, s.height) * 1.05, sun = CGPoint(x: s.width * 0.88, y: -s.height * 0.05), space = CGColorSpace(name: CGColorSpace.sRGB)!
        let fade = CGGradient(colorsSpace: space, colors: [c.alpha(0.9).cg, c.alpha(0.32).cg, c.alpha(0).cg] as CFArray, locations: [0, 0.35, 1])!
        for n in 0..<12 {
            let v = Double(n), a = Double.pi * (0.5 + 0.043 * v) + sin(t * 0.25 + v * 1.7) * 0.02
            let half = 0.014 + 0.034 * (Effects.noise(v * 3.3) * 0.5 + 0.5), on = 0.4 + 0.6 * (0.5 + 0.5 * sin(t * 0.7 + v * 2.1))
            g.saveGState()
            g.setAlpha(on)
            g.move(to: sun)
            g.addLine(to: CGPoint(x: sun.x + cos(a - half) * far, y: sun.y + sin(a - half) * far))
            g.addLine(to: CGPoint(x: sun.x + cos(a + half) * far, y: sun.y + sin(a + half) * far))
            g.closePath(); g.clip()
            g.drawRadialGradient(fade, startCenter: sun, startRadius: 0, endCenter: sun, endRadius: far, options: [])
            g.restoreGState()
        }
        let glow = CGGradient(colorsSpace: space, colors: [c.alpha(0.9).cg, c.alpha(0).cg] as CFArray, locations: [0, 1])!
        g.drawRadialGradient(glow, startCenter: sun, startRadius: 0, endCenter: sun, endRadius: far * 0.45, options: [])
    }

    private static func heart(_ s: Double) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 0, y: s * 0.45))
        p.addCurve(to: CGPoint(x: 0, y: -s * 0.2), control1: CGPoint(x: -s * 0.75, y: -s * 0.05), control2: CGPoint(x: -s * 0.35, y: -s * 0.65))
        p.addCurve(to: CGPoint(x: 0, y: s * 0.45), control1: CGPoint(x: s * 0.35, y: -s * 0.65), control2: CGPoint(x: s * 0.75, y: -s * 0.05))
        return p
    }

    private static func particle(_ name: String, _ g: CGContext, _ s: CGSize, _ t: Double, _ k: Double, _ color: RGBA?) {
        let side = min(s.width, s.height), area = s.width * s.height / (side * side)
        func r(_ n: Int, _ m: Double) -> Double { Effects.noise(Double(n) * 1.37 + m * 91.7) * 0.5 + 0.5 }
        func wrap(_ v: Double) -> Double { v - v.rounded(.down) }
        let base = ["Snow": 90, "Rain": 130, "Confetti": 130, "Bokeh": 22, "Dust": 110, "Embers": 80, "Hearts": 24, "Twinkle": 50, "Bubbles": 26, "Petals": 44, "Speed lines": 70][name] ?? 40
        let count = Int(Double(base) * min(area, 2.5) * (0.35 + k))
        let party = ["ff4d6d", "ffd166", "06d6a0", "4cc9f0", "b388ff", "ff9f1c"].map { RGBA(hex: $0) }
        for n in 0..<count {
            let a = r(n, 1), b = r(n, 2), d = r(n, 3), q = r(n, 4)
            g.saveGState()
            defer { g.restoreGState() }
            switch name {
            case "Snow":
                let z = side * (0.004 + 0.012 * d), x = wrap(a + sin(t * 0.9 + b * 6) * 0.03) * s.width, y = wrap(b + t * (0.07 + 0.12 * d)) * (s.height + z * 4) - z * 2
                g.setFillColor((color ?? .white).alpha(0.45 + 0.5 * d).cg); g.fillEllipse(in: CGRect(x: x, y: y, width: z * 2, height: z * 2))
            case "Rain":
                let l = side * (0.05 + 0.08 * d), y = wrap(b + t * (1.1 + d)) * (s.height + l) - l, x = wrap(a) * s.width * 1.1
                g.setStrokeColor((color ?? RGBA(hex: "cfe3ff")).alpha(0.3 + 0.45 * d).cg); g.setLineWidth(max(1, side * 0.0035)); g.move(to: CGPoint(x: x, y: y)); g.addLine(to: CGPoint(x: x - l * 0.15, y: y + l)); g.strokePath()
            case "Confetti", "Petals":
                let petal = name == "Petals", z = side * (petal ? 0.024 : 0.017) * (0.7 + d), y = wrap(b + t * (petal ? 0.1 : 0.22) * (0.6 + d)) * (s.height + z * 6) - z * 3
                g.translateBy(x: wrap(a + sin(t * 1.3 + b * 9) * 0.04) * s.width, y: y); g.rotate(by: t * (q - 0.5) * 6 + a * 6); g.scaleBy(x: 1, y: max(0.15, abs(cos(t * (2 + 3 * q) + b * 5))))
                g.setFillColor((color ?? (petal ? RGBA(hex: "ffb7c5") : party[n % party.count])).alpha(0.95).cg)
                if petal { g.fillEllipse(in: CGRect(x: -z, y: -z * 0.55, width: z * 2, height: z * 1.1)) } else if n % 3 == 0 { g.fillEllipse(in: CGRect(x: -z / 2, y: -z / 2, width: z, height: z)) } else { g.fill(CGRect(x: -z * 0.4, y: -z * 0.8, width: z * 0.8, height: z * 1.6)) }
            case "Bokeh":
                let z = side * (0.03 + 0.09 * d), x = wrap(a + t * 0.012 * (q - 0.5)) * s.width, y = wrap(b - t * 0.02 * d) * s.height, glow = 0.12 + 0.22 * (0.5 + 0.5 * sin(t * (0.6 + q) + a * 6)) * k * 1.4
                let c = color ?? [RGBA(hex: "ffd9a0"), RGBA(hex: "ff9ecb"), RGBA(hex: "a0d8ff")][n % 3]
                g.setFillColor(c.alpha(glow).cg); g.fillEllipse(in: CGRect(x: x - z, y: y - z, width: z * 2, height: z * 2)); g.setStrokeColor(c.alpha(glow * 1.3).cg); g.setLineWidth(side * 0.002); g.strokeEllipse(in: CGRect(x: x - z, y: y - z, width: z * 2, height: z * 2))
            case "Dust", "Twinkle", "Embers":
                let ember = name == "Embers", star = name == "Twinkle", z = side * (star ? 0.012 : ember ? 0.0055 : 0.005) * (0.5 + d * 1.3)
                let x = wrap(a + (ember ? sin(t * 1.5 + b * 9) * 0.02 : t * 0.01 * (q - 0.5))) * s.width, y = wrap(b - t * (ember ? 0.12 + 0.2 * d : 0.012 * d)) * s.height
                let on = star ? pow(0.5 + 0.5 * sin(t * (1.5 + 3 * q) + a * 20), 3) : ember ? 0.5 + 0.5 * sin(t * 9 * q + a * 8) : 0.45 + 0.5 * d
                g.setFillColor((color ?? (ember ? RGBA(hex: "ff8a30") : star ? .white : RGBA(hex: "fff2d8"))).alpha(on * min(1, 0.4 + k)).cg)
                if star {
                    g.translateBy(x: x, y: y)
                    let p = CGMutablePath()
                    for m in 0..<8 { let l = m % 2 == 0 ? z * 2 : z * 0.35, w = Double(m) * .pi / 4; let pt = CGPoint(x: cos(w) * l, y: sin(w) * l); if m == 0 { p.move(to: pt) } else { p.addLine(to: pt) } }
                    p.closeSubpath(); g.addPath(p); g.fillPath()
                } else {
                    g.fillEllipse(in: CGRect(x: x, y: y, width: z * 2, height: z * 2))
                    if ember { g.setFillColor((color ?? RGBA(hex: "ff5a10")).alpha(on * 0.22).cg); g.fillEllipse(in: CGRect(x: x - z * 2.2, y: y - z * 2.2, width: z * 6.4, height: z * 6.4)) }
                }
            case "Hearts":
                let life = wrap(b + t * (0.1 + 0.12 * d)), z = side * (0.03 + 0.05 * d)
                g.translateBy(x: (a + sin(t * 1.2 + q * 9) * 0.03) * s.width, y: (1.08 - life * 1.2) * s.height); g.setFillColor((color ?? RGBA(hex: n % 2 == 0 ? "ff4d6d" : "ff8fa3")).alpha(min(1, (1 - life) * 2)).cg); g.addPath(heart(z)); g.fillPath()
            case "Bubbles":
                let z = side * (0.015 + 0.04 * d), y = (1.1 - wrap(b + t * (0.06 + 0.1 * d)) * 1.2) * s.height, x = (a + sin(t + q * 9) * 0.02) * s.width, c = color ?? .white
                g.setStrokeColor(c.alpha(0.6).cg); g.setLineWidth(max(1, side * 0.003)); g.strokeEllipse(in: CGRect(x: x - z, y: y - z, width: z * 2, height: z * 2)); g.setFillColor(c.alpha(0.55).cg); g.fillEllipse(in: CGRect(x: x - z * 0.55, y: y - z * 0.6, width: z * 0.35, height: z * 0.35))
            default:
                let step = (t * 14).rounded(.down), w = r(n, step + 5) * 2 * .pi, far = hypot(s.width, s.height) / 2, from = far * (0.62 + 0.25 * r(n, step + 9)), half = 0.006 + 0.012 * d
                g.translateBy(x: s.width / 2, y: s.height / 2); g.rotate(by: w); g.setFillColor((color ?? .white).alpha(min(1, k + 0.2)).cg)
                g.move(to: CGPoint(x: from, y: 0)); g.addLine(to: CGPoint(x: far * 1.1, y: -far * half)); g.addLine(to: CGPoint(x: far * 1.1, y: far * half)); g.closePath(); g.fillPath()
            }
        }
    }

    private static func frame(_ name: String, _ g: CGContext, _ s: CGSize, _ k: Double, _ c: RGBA, _ on: Bool, _ sec: Int) {
        let side = min(s.width, s.height), all = CGRect(origin: .zero, size: s), w = side * 0.05 * (0.4 + k)
        func hole(_ r: CGRect, _ radius: Double) { let p = CGMutablePath(); p.addRect(all); p.addRoundedRect(in: r, cornerWidth: radius, cornerHeight: radius); g.addPath(p); g.fillPath(using: .evenOdd) }
        func label(_ t: String, _ x: Double, _ y: Double, _ size: Double, right: Bool = false, _ color: RGBA) {
            let a = NSAttributedString(string: t, attributes: [.font: UIFont.monospacedSystemFont(ofSize: size, weight: .bold), .foregroundColor: UIColor(cgColor: color.cg)])
            a.draw(at: CGPoint(x: right ? x - a.size().width : x, y: y))
        }
        g.setFillColor(c.cg); g.setStrokeColor(c.cg)
        switch name {
        case "Border": hole(all.insetBy(dx: w, dy: w), 0)
        case "Rounded frame": hole(all.insetBy(dx: w, dy: w), side * 0.08)
        case "Double border":
            g.setLineWidth(side * 0.006); g.stroke(all.insetBy(dx: w, dy: w)); g.setLineWidth(side * 0.002); g.stroke(all.insetBy(dx: w * 1.45, dy: w * 1.45))
        case "Polaroid": hole(CGRect(x: w * 1.2, y: w * 1.2, width: s.width - w * 2.4, height: s.height - w * 5), side * 0.006)
        case "Film frame":
            g.setFillColor(RGBA(r: 0.03, g: 0.03, b: 0.03).cg)
            let b = side * 0.09, tall = s.height >= s.width, long = tall ? s.height : s.width, across = tall ? s.width : s.height
            g.fill(tall ? CGRect(x: 0, y: 0, width: b, height: s.height) : CGRect(x: 0, y: 0, width: s.width, height: b)); g.fill(tall ? CGRect(x: across - b, y: 0, width: b, height: s.height) : CGRect(x: 0, y: across - b, width: s.width, height: b))
            g.setFillColor(c.alpha(0.92).cg)
            let step = side * 0.085
            for v in stride(from: step * 0.3, to: long, by: step) { for q in [b * 0.28, across - b * 0.72] {
                let r = tall ? CGRect(x: q, y: v, width: b * 0.44, height: step * 0.5) : CGRect(x: v, y: q, width: step * 0.5, height: b * 0.44)
                g.addPath(CGPath(roundedRect: r, cornerWidth: b * 0.08, cornerHeight: b * 0.08, transform: nil)); g.fillPath() } }
        case "Viewfinder", "Corners", "Camcorder":
            let r = all.insetBy(dx: side * 0.06, dy: side * 0.07), l = side * 0.1
            g.setLineWidth(side * 0.007)
            if name != "Camcorder" {
                for (x, y, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1, 1), (r.minX, r.maxY, 1, -1), (r.maxX, r.maxY, -1, -1)] { g.move(to: CGPoint(x: x + dx * l, y: y)); g.addLine(to: CGPoint(x: x, y: y)); g.addLine(to: CGPoint(x: x, y: y + dy * l)) }
                g.strokePath()
            }
            if name == "Viewfinder" {
                g.move(to: CGPoint(x: r.midX - l / 3, y: r.midY)); g.addLine(to: CGPoint(x: r.midX + l / 3, y: r.midY)); g.move(to: CGPoint(x: r.midX, y: r.midY - l / 3)); g.addLine(to: CGPoint(x: r.midX, y: r.midY + l / 3)); g.setLineWidth(side * 0.003); g.strokePath()
                if on { g.setFillColor(RGBA(hex: "ff3b30").cg); g.fillEllipse(in: CGRect(x: r.minX + l * 0.3, y: r.minY + l * 0.3, width: side * 0.03, height: side * 0.03)) }
                label("REC", r.minX + l * 0.75, r.minY + l * 0.24, side * 0.035, c); label("4K  60", r.maxX - l * 0.3, r.minY + l * 0.24, side * 0.035, right: true, c)
            } else if name == "Camcorder" {
                label(on ? "PLAY ▶" : "PLAY", r.minX, r.minY, side * 0.055, c); label(String(format: "00:%02d:%02d", sec / 60, sec % 60), r.maxX, r.minY, side * 0.045, right: true, c); label("SP", r.minX, r.maxY - side * 0.06, side * 0.05, c)
            }
        case "Browser":
            let b = side * 0.1; g.fill(CGRect(x: 0, y: 0, width: s.width, height: b))
            for (n, h) in ["ff5f57", "febc2e", "28c840"].enumerated() { g.setFillColor(RGBA(hex: h).cg); g.fillEllipse(in: CGRect(x: b * (0.35 + 0.4 * Double(n)), y: b * 0.38, width: b * 0.24, height: b * 0.24)) }
            g.setFillColor(CGColor(gray: 0.9, alpha: 1)); g.addPath(CGPath(roundedRect: CGRect(x: b * 1.8, y: b * 0.24, width: s.width - b * 2.2, height: b * 0.52), cornerWidth: b * 0.26, cornerHeight: b * 0.26, transform: nil)); g.fillPath()
        default:
            let gap = side * 0.012, n = 4, one = (s.width - gap * Double(n + 1)) / Double(n)
            for q in 0..<n { g.setFillColor(c.alpha(q < 2 ? 1 : 0.4).cg); g.addPath(CGPath(roundedRect: CGRect(x: gap + Double(q) * (one + gap), y: side * 0.03, width: one, height: side * 0.008), cornerWidth: side * 0.004, cornerHeight: side * 0.004, transform: nil)); g.fillPath() }
        }
    }
}
