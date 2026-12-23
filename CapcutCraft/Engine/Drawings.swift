import CoreGraphics
import UIKit

/// The larger overlays, drawn by hand: balloons, butterflies, lanterns, doodles, countdowns.
/// Everything here is a path or the system font, and depends only on the time, so preview and export agree.
nonisolated enum Drawings {
    static let names = ["Confetti cannon", "Balloons", "Leaves", "Butterflies", "Stars", "Lanterns", "Music notes", "Paper planes", "Coins", "Emoji rain", "Floating shapes",
                        "Doodles", "Dancing bars", "Pulse line", "Countdown", "Date stamp", "Doodle frame"]
    private static let party = ["ff4d6d", "ffd166", "06d6a0", "4cc9f0", "b388ff", "ff9f1c"].map { RGBA(hex: $0) }
    private static let round = 2 * Double.pi

    private static func r(_ n: Int, _ m: Double) -> Double { Effects.noise(Double(n) * 1.37 + m * 91.7) * 0.5 + 0.5 }
    private static func wrap(_ v: Double) -> Double { v - v.rounded(.down) }
    /// Turns `n` whole times in three seconds.
    private static func cycle(_ t: Double, _ n: Double) -> Double { t * round / 3 * n }

    private static func shape(_ points: [(Double, Double)], closed: Bool = true) -> CGPath {
        let p = CGMutablePath()
        for (n, q) in points.enumerated() { n == 0 ? p.move(to: CGPoint(x: q.0, y: q.1)) : p.addLine(to: CGPoint(x: q.0, y: q.1)) }
        if closed { p.closeSubpath() }
        return p
    }
    static func star(_ z: Double, inner: Double = 0.45, points: Int = 5) -> CGPath {
        shape((0..<points * 2).map { n in
            let a = Double(n) * .pi / Double(points) - .pi / 2, l = n % 2 == 0 ? z : z * inner
            return (cos(a) * l, sin(a) * l)
        })
    }
    static func heart(_ s: Double) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 0, y: s * 0.45))
        p.addCurve(to: CGPoint(x: 0, y: -s * 0.2), control1: CGPoint(x: -s * 0.75, y: -s * 0.05), control2: CGPoint(x: -s * 0.35, y: -s * 0.65))
        p.addCurve(to: CGPoint(x: 0, y: s * 0.45), control1: CGPoint(x: s * 0.35, y: -s * 0.65), control2: CGPoint(x: s * 0.75, y: -s * 0.05))
        return p
    }
    private static func leaf(_ z: Double) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: -z, y: 0))
        p.addQuadCurve(to: CGPoint(x: z, y: 0), control: CGPoint(x: -z * 0.1, y: -z * 0.95))
        p.addQuadCurve(to: CGPoint(x: -z, y: 0), control: CGPoint(x: -z * 0.1, y: z * 0.95))
        return p
    }

    /// The context is y-down.
    static func draw(_ name: String, _ g: CGContext, _ s: CGSize, _ t: Double, _ k: Double, _ color: RGBA?) {
        let side = min(s.width, s.height), wide = min(s.width * s.height / (side * side), 2.5)
        func many(_ base: Double) -> Int { max(1, Int(base * wide * (0.35 + k * 0.93))) }
        func fill(_ p: CGPath, _ c: RGBA) { g.addPath(p); g.setFillColor(c.cg); g.fillPath() }
        func line(_ p: CGPath, _ w: Double, _ c: RGBA) {
            g.addPath(p); g.setLineCap(.round); g.setLineJoin(.round); g.setLineWidth(w); g.setStrokeColor(c.cg); g.strokePath()
        }
        func each(_ count: Int, _ f: (Int) -> Void) { for n in 0..<count { g.saveGState(); f(n); g.restoreGState() } }
        func write(_ text: String, _ size: Double, _ weight: UIFont.Weight, _ c: RGBA, at p: CGPoint, mono: Bool = false) {
            let font = mono ? UIFont.monospacedSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight)
            let a = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor(cgColor: c.cg)]), b = a.size()
            a.draw(at: CGPoint(x: p.x - b.width / 2, y: p.y - b.height / 2))
        }

        switch name {
        case "Confetti cannon":
            // Two bursts from the bottom corners, once every three seconds.
            let age = wrap(t / 3) * 3
            each(many(120)) { n in
                let left = n % 2 == 0, a = 0.75 + 0.75 * r(n, 1), v = side * (1.5 + 1.5 * r(n, 2)), drag = 1 - exp(-age * 1.7)
                let x = (left ? 0 : s.width) + (left ? 1 : -1) * cos(a) * v * drag * 0.62, y = s.height * 1.02 - sin(a) * v * drag * 0.62 + side * 0.17 * age * age
                let z = side * (0.012 + 0.012 * r(n, 3)), c = color ?? party[n % party.count]
                g.translateBy(x: x + sin(age * 4 + r(n, 5) * 9) * side * 0.01, y: y); g.rotate(by: age * (r(n, 4) - 0.5) * 12); g.scaleBy(x: 1, y: max(0.15, abs(cos(age * (3 + 4 * r(n, 6)) + r(n, 7) * 6))))
                g.setFillColor(c.alpha(min(1, (3 - age) * 1.6)).cg)
                n % 3 == 0 ? g.fillEllipse(in: CGRect(x: -z / 2, y: -z / 2, width: z, height: z)) : g.fill(CGRect(x: -z * 0.4, y: -z * 0.8, width: z * 0.8, height: z * 1.6))
            }
        case "Balloons":
            each(many(9)) { n in
                let z = side * (0.07 + 0.05 * r(n, 3)), y = (1.25 - wrap(r(n, 2) + t * (0.09 + 0.06 * r(n, 4))) * 1.6) * s.height, x = r(n, 1) * s.width + sin(cycle(t, 1) + r(n, 5) * 6) * side * 0.02, c = color ?? party[n % party.count]
                g.translateBy(x: x, y: y); g.rotate(by: sin(cycle(t, 1) + r(n, 6) * 6) * 0.08)
                let cord = CGMutablePath(); cord.move(to: CGPoint(x: 0, y: z * 1.2))
                cord.addCurve(to: CGPoint(x: 0, y: z * 3), control1: CGPoint(x: z * 0.3, y: z * 1.8), control2: CGPoint(x: -z * 0.3, y: z * 2.4))
                line(cord, side * 0.0025, RGBA.white.alpha(0.6)); fill(shape([(0, z * 1.1), (-z * 0.13, z * 1.3), (z * 0.13, z * 1.3)]), c)
                let body = CGMutablePath(); body.move(to: CGPoint(x: 0, y: z * 1.18))
                body.addCurve(to: CGPoint(x: 0, y: -z * 1.1), control1: CGPoint(x: -z * 1.35, y: z * 0.45), control2: CGPoint(x: -z * 1.15, y: -z * 1.1))
                body.addCurve(to: CGPoint(x: 0, y: z * 1.18), control1: CGPoint(x: z * 1.15, y: -z * 1.1), control2: CGPoint(x: z * 1.35, y: z * 0.45))
                fill(body, c.alpha(0.93)); g.setFillColor(RGBA.white.alpha(0.5).cg); g.fillEllipse(in: CGRect(x: -z * 0.55, y: -z * 0.72, width: z * 0.3, height: z * 0.48))
            }
        case "Leaves":
            let tones = ["d9822b", "c8502a", "e9b44c", "8a9a3b"].map { RGBA(hex: $0) }
            each(many(34)) { n in
                let z = side * (0.016 + 0.02 * r(n, 3)), fall = r(n, 2) + t * (0.07 + 0.08 * r(n, 4)), y = wrap(fall) * (s.height + z * 6) - z * 3
                g.translateBy(x: wrap(r(n, 1) + sin(cycle(t, 1) + r(n, 5) * 6) * 0.045) * s.width, y: y); g.rotate(by: sin(cycle(t, 1) + r(n, 6) * 6) * 0.9 + r(n, 7) * 6); g.scaleBy(x: 1, y: 0.35 + 0.65 * abs(cos(cycle(t, 1) + r(n, 8) * 6)))
                let c = color ?? tones[n % tones.count]
                fill(leaf(z), c.alpha(0.95)); line(shape([(-z * 1.35, 0), (z * 0.7, 0)], closed: false), side * 0.0018, RGBA.black.alpha(0.3))
            }
        case "Butterflies":
            let tones = ["ff9f1c", "4cc9f0", "ff6fae", "ffe066", "b388ff"].map { RGBA(hex: $0) }
            each(many(9)) { n in
                let a = cycle(t, 1) + r(n, 5) * 6, x = (r(n, 1) + 0.09 * sin(a)) * s.width, y = (0.08 + 0.84 * r(n, 2)) * s.height + 0.05 * side * sin(a * 2 + 1), z = side * (0.03 + 0.03 * r(n, 3)), flap = 0.25 + 0.75 * abs(sin(cycle(t, 6) + r(n, 6) * 6)), c = color ?? tones[n % tones.count]
                g.translateBy(x: x, y: y); g.rotate(by: cos(a) * 0.5)
                for q in [-1.0, 1] {
                    g.saveGState(); g.scaleBy(x: q * flap, y: 1)
                    let w = CGMutablePath(); w.move(to: .zero)
                    w.addCurve(to: CGPoint(x: z * 0.9, y: -z * 0.05), control1: CGPoint(x: z * 0.25, y: -z * 1.3), control2: CGPoint(x: z * 1.35, y: -z * 1.05)); w.addQuadCurve(to: .zero, control: CGPoint(x: z * 0.5, y: z * 0.12))
                    w.addCurve(to: CGPoint(x: z * 0.42, y: z * 0.85), control1: CGPoint(x: z * 0.85, y: z * 0.1), control2: CGPoint(x: z * 0.95, y: z * 0.75)); w.addQuadCurve(to: .zero, control: CGPoint(x: z * 0.12, y: z * 0.5))
                    fill(w, c.alpha(0.95)); g.setFillColor(RGBA.white.alpha(0.6).cg); g.fillEllipse(in: CGRect(x: z * 0.55, y: -z * 0.72, width: z * 0.26, height: z * 0.26)); g.restoreGState()
                }
                line(shape([(0, -z * 0.45), (0, z * 0.5)], closed: false), z * 0.13, RGBA(hex: "2a1d2e")); line(shape([(-z * 0.2, -z * 0.75), (0, -z * 0.42), (z * 0.2, -z * 0.75)], closed: false), z * 0.04, RGBA(hex: "2a1d2e"))
            }
        case "Stars":
            each(many(30)) { n in
                let z = side * (0.014 + 0.028 * r(n, 3)), y = (1.1 - wrap(r(n, 2) + t * (0.06 + 0.08 * r(n, 4))) * 1.2) * s.height
                g.translateBy(x: (r(n, 1) + 0.02 * sin(cycle(t, 1) + r(n, 5) * 6)) * s.width, y: y); g.rotate(by: cycle(t, n % 2 == 0 ? 0.5 : -0.5) + r(n, 6) * 6)
                fill(star(z * (0.85 + 0.15 * sin(cycle(t, 2) + r(n, 7) * 6))), (color ?? (n % 3 == 0 ? .white : RGBA(hex: "ffe066"))).alpha(0.95))
            }
        case "Lanterns":
            let c = color ?? RGBA(hex: "ffa03c")
            each(many(13)) { n in
                let z = side * (0.022 + 0.045 * r(n, 3)), y = (1.2 - wrap(r(n, 2) + t * (0.035 + 0.05 * r(n, 3))) * 1.4) * s.height, x = r(n, 1) * s.width + sin(cycle(t, 1) + r(n, 5) * 6) * side * 0.012, on = 0.82 + 0.18 * sin(cycle(t, 5) + r(n, 6) * 6)
                g.translateBy(x: x, y: y)
                let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [c.alpha(0.55 * on).cg, c.alpha(0).cg] as CFArray, locations: [0, 1])!
                g.drawRadialGradient(glow, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: z * 3.4, options: [])
                let b = CGMutablePath(); b.move(to: CGPoint(x: -z * 0.62, y: z * 1.05))
                b.addCurve(to: CGPoint(x: 0, y: -z * 1.15), control1: CGPoint(x: -z * 1.05, y: z * 0.1), control2: CGPoint(x: -z * 0.95, y: -z * 1.1)); b.addCurve(to: CGPoint(x: z * 0.62, y: z * 1.05), control1: CGPoint(x: z * 0.95, y: -z * 1.1), control2: CGPoint(x: z * 1.05, y: z * 0.1)); b.closeSubpath()
                g.addPath(b); g.clip()
                let paper = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [RGBA(hex: "fff3c9").alpha(on).cg, c.cg, c.alpha(0.92).cg] as CFArray, locations: [0, 0.55, 1])!
                g.drawRadialGradient(paper, startCenter: CGPoint(x: 0, y: z * 0.7), startRadius: 0, endCenter: CGPoint(x: 0, y: 0), endRadius: z * 1.9, options: [.drawsAfterEndLocation])
            }
        case "Music notes":
            each(many(18)) { n in
                let z = side * (0.03 + 0.03 * r(n, 3)), life = wrap(r(n, 2) + t * (0.1 + 0.08 * r(n, 4))), c = (color ?? party[n % party.count]).alpha(min(1, (1 - life) * 3))
                g.translateBy(x: (r(n, 1) + 0.03 * sin(cycle(t, 1) + r(n, 5) * 6)) * s.width, y: (1.1 - life * 1.2) * s.height); g.rotate(by: sin(cycle(t, 1) + r(n, 6) * 6) * 0.25)
                func head(_ x: Double) { g.saveGState(); g.translateBy(x: x, y: z * 0.75); g.rotate(by: -0.35); g.setFillColor(c.cg); g.fillEllipse(in: CGRect(x: -z * 0.32, y: -z * 0.23, width: z * 0.64, height: z * 0.46)); g.restoreGState() }
                if n % 2 == 0 { head(0); line(shape([(z * 0.27, z * 0.65), (z * 0.27, -z * 0.85), (z * 0.75, -z * 0.35)], closed: false), z * 0.1, c) } else {
                    head(-z * 0.45); head(z * 0.45); line(shape([(-z * 0.18, z * 0.65), (-z * 0.18, -z * 0.7)], closed: false), z * 0.1, c); line(shape([(z * 0.72, z * 0.65), (z * 0.72, -z * 0.9)], closed: false), z * 0.1, c); line(shape([(-z * 0.18, -z * 0.65), (z * 0.72, -z * 0.85)], closed: false), z * 0.24, c)
                }
            }
        case "Paper planes":
            each(many(4)) { n in
                // Each one crosses once in three seconds, some of them the other way.
                let u = wrap(t / 3 + r(n, 2)), way = n % 2 == 0 ? 1.0 : -1.0, z = side * (0.05 + 0.03 * r(n, 3)), high = 0.15 + 0.7 * r(n, 1)
                func at(_ u: Double) -> CGPoint { CGPoint(x: (way > 0 ? -0.2 + u * 1.4 : 1.2 - u * 1.4) * s.width, y: (high + 0.1 * sin(u * round * 1.0 + r(n, 5) * 6)) * s.height) }
                let trail = CGMutablePath()
                for m in 0...16 { let q = at(u - 0.3 + 0.28 * Double(m) / 16); m == 0 ? trail.move(to: q) : trail.addLine(to: q) }
                g.saveGState(); g.setLineDash(phase: 0, lengths: [side * 0.014, side * 0.018]); line(trail, side * 0.004, (color ?? .white).alpha(0.7)); g.restoreGState()
                let a = at(u), b = at(u + 0.01); g.translateBy(x: a.x, y: a.y); g.rotate(by: atan2(b.y - a.y, b.x - a.x)); if way < 0 { g.scaleBy(x: 1, y: -1) }
                fill(shape([(z, 0), (-z, -z * 0.62), (-z * 0.55, 0)]), color ?? .white); fill(shape([(z, 0), (-z * 0.55, 0), (-z * 0.75, z * 0.5)]), RGBA(hex: "c9d3e6")); fill(shape([(z, 0), (-z * 0.55, 0), (-z * 0.6, z * 0.18)]), RGBA(hex: "95a3bd"))
            }
        case "Coins":
            let c = color ?? RGBA(hex: "ffc93c")
            each(many(30)) { n in
                let z = side * (0.02 + 0.018 * r(n, 3)), y = wrap(r(n, 2) + t * (0.3 + 0.2 * r(n, 4))) * (s.height + z * 6) - z * 3, turn = cos(cycle(t, 2 + Double(n % 3)) + r(n, 6) * 6)
                g.translateBy(x: r(n, 1) * s.width, y: y); g.rotate(by: (r(n, 7) - 0.5) * 0.9)
                g.setFillColor(RGBA(r: c.r * 0.72, g: c.g * 0.6, b: c.b * 0.45).cg); g.fillEllipse(in: CGRect(x: -z * max(abs(turn), 0.14) - z * 0.07, y: -z, width: z * 2 * max(abs(turn), 0.14) + z * 0.14, height: z * 2))
                g.scaleBy(x: max(abs(turn), 0.1), y: 1); g.setFillColor(c.cg); g.fillEllipse(in: CGRect(x: -z, y: -z, width: z * 2, height: z * 2)); g.setStrokeColor(RGBA.white.alpha(0.7).cg); g.setLineWidth(z * 0.12); g.strokeEllipse(in: CGRect(x: -z * 0.72, y: -z * 0.72, width: z * 1.44, height: z * 1.44)); fill(star(z * 0.45), RGBA.white.alpha(0.75))
            }
        case "Emoji rain":
            let set = ["😂", "😍", "🔥", "🎉", "💯", "✨", "🥳", "👏"]
            each(many(22)) { n in
                let z = side * (0.06 + 0.05 * r(n, 3)), y = wrap(r(n, 2) + t * (0.14 + 0.14 * r(n, 4))) * (s.height + z * 2) - z
                g.translateBy(x: r(n, 1) * s.width, y: y); g.rotate(by: sin(cycle(t, 1) + r(n, 5) * 6) * 0.4); write(set[n % set.count], z, .regular, .white, at: .zero)
            }
        case "Floating shapes":
            each(many(20)) { n in
                let z = side * (0.02 + 0.03 * r(n, 3)), a = cycle(t, 1) + r(n, 5) * 6, c = (color ?? party[n % party.count]).alpha(0.95), w = z * 0.28
                g.translateBy(x: r(n, 1) * s.width + sin(a) * side * 0.03, y: r(n, 2) * s.height + cos(a) * side * 0.03); g.rotate(by: cycle(t, n % 2 == 0 ? 1 : -1) / 3 * 3 + r(n, 6) * 6)
                switch n % 5 {
                case 0: g.setStrokeColor(c.cg); g.setLineWidth(w); g.strokeEllipse(in: CGRect(x: -z, y: -z, width: z * 2, height: z * 2))
                case 1: line(star(z * 1.1, inner: 0.5, points: 3), w, c)
                case 2: line(shape([(-z, -z), (z, -z), (z, z), (-z, z)]), w, c)
                case 3: line(shape([(-z * 1.5, 0), (-z * 0.75, -z * 0.7), (0, 0), (z * 0.75, -z * 0.7), (z * 1.5, 0)], closed: false), w, c)
                default: line(shape([(-z, 0), (z, 0)], closed: false), w, c); line(shape([(0, -z), (0, z)], closed: false), w, c)
                }
            }
        case "Doodles", "Doodle frame":
            // The lines are drawn anew four times a second, like a hand-made cartoon.
            let take = (t * 4).rounded(.down).truncatingRemainder(dividingBy: 3), c = color ?? .white, w = side * 0.007
            func shaky(_ p: [(Double, Double)], _ seed: Double, closed: Bool = false) -> CGPath {
                shape(p.enumerated().map { n, q in (q.0 + Effects.noise(Double(n) * 3.1 + seed + take * 17) * side * 0.004, q.1 + Effects.noise(Double(n) * 5.3 + seed + take * 29) * side * 0.004) }, closed: closed)
            }
            if name == "Doodle frame" {
                for m in 0..<2 {
                    let i = side * (0.035 + 0.025 * Double(m)) * (0.6 + k * 0.6), steps = 14
                    let ring = [(i, i), (s.width - i, i), (s.width - i, s.height - i), (i, s.height - i)]
                    var p: [(Double, Double)] = []
                    for q in 0..<4 { let a = ring[q], b = ring[(q + 1) % 4]; for n in 0..<steps { let u = Double(n) / Double(steps); p.append((a.0 + (b.0 - a.0) * u, a.1 + (b.1 - a.1) * u)) } }
                    line(shaky(p, Double(m) * 40, closed: true), w * (m == 0 ? 1.3 : 0.7), c)
                }
                for (n, q) in [(0.0, 0.0), (1, 0), (0, 1), (1, 1)].enumerated() { g.saveGState(); g.translateBy(x: side * 0.075 + q.0 * (s.width - side * 0.15), y: side * 0.075 + q.1 * (s.height - side * 0.15)); g.rotate(by: take * 0.08 + Double(n)); fill(star(side * 0.03), c); g.restoreGState() }
                return
            }
            let spots = [(0.14, 0.12), (0.86, 0.1), (0.1, 0.42), (0.9, 0.36), (0.12, 0.74), (0.88, 0.68), (0.2, 0.92), (0.8, 0.91), (0.5, 0.06), (0.5, 0.95)]
            each(min(spots.count, 4 + Int(k * 7))) { n in
                let z = side * 0.055, seed = Double(n) * 13, bob = sin(cycle(t, 1) + Double(n)) * side * 0.008
                g.translateBy(x: spots[n].0 * s.width, y: spots[n].1 * s.height + bob); g.rotate(by: Effects.noise(seed) * 0.3 + take * 0.03)
                switch n % 7 {
                case 0: g.addPath(star(z)); g.setLineWidth(w); g.setLineJoin(.round); g.setStrokeColor(c.cg); g.strokePath()
                case 1: line(shaky([(-z, z * 0.6), (-z * 0.3, z * 0.1), (z * 0.5, -z * 0.5)], seed), w, c); line(shaky([(z * 0.02, -z * 0.6), (z * 0.62, -z * 0.62), (z * 0.52, 0)], seed + 1), w, c)
                case 2: g.addPath(heart(z * 1.6)); g.setLineWidth(w); g.setStrokeColor(c.cg); g.strokePath()
                case 3: line(shaky((0..<26).map { let a = Double($0) * 0.55, l = z * Double($0) / 26; return (cos(a) * l, sin(a) * l) }, seed), w, c)
                case 4: line(shaky([(-z, z * 0.5), (-z * 1.05, -z * 0.5), (-z * 0.45, 0), (0, -z * 0.75), (z * 0.45, 0), (z * 1.05, -z * 0.5), (z, z * 0.5)], seed, closed: true), w, c)
                case 5: line(shaky([(z * 0.15, -z), (-z * 0.5, z * 0.15), (z * 0.02, z * 0.12), (-z * 0.2, z), (z * 0.5, -z * 0.2), (z * 0.02, -z * 0.15)], seed, closed: true), w, c)
                default: for m in 0..<3 { let y = z * (Double(m) - 1) * 0.55; line(shaky((0..<9).map { (z * (Double($0) / 4 - 1), y + sin(Double($0) * 1.6) * z * 0.16) }, seed + Double(m)), w, c) }
                }
            }
        case "Dancing bars":
            let count = max(16, Int(24 * s.width / side)), gap = s.width / Double(count), c = color ?? .white
            for n in 0..<count {
                let v = Double(n), beat = pow(1 - wrap(t * 2), 2)
                let h = s.height * 0.2 * (0.3 + k * 0.9) * (0.18 + 0.42 * abs(sin(cycle(t, 2 + Double(n % 3)) + v * 1.9)) + 0.4 * beat * (0.4 + 0.6 * r(n, 2)))
                g.setFillColor(c.alpha(0.92).cg); g.addPath(CGPath(roundedRect: CGRect(x: (v + 0.18) * gap, y: s.height - h - side * 0.04, width: gap * 0.64, height: h), cornerWidth: min(gap * 0.3, h / 2), cornerHeight: min(gap * 0.3, h / 2), transform: nil)); g.fillPath()
            }
        case "Pulse line":
            // One heartbeat runs across every one and a half seconds and fades behind itself.
            let c = color ?? RGBA(hex: "ff3b5c"), now = wrap(t / 1.5), steps = 220, y = s.height * 0.8, tall = side * 0.17 * (0.4 + k * 0.85)
            func height(_ u: Double) -> Double {
                let q = wrap(u * 2) - 0.5
                return -tall * (0.18 * exp(-pow((q + 0.2) * 22, 2)) - 0.22 * exp(-pow((q + 0.045) * 50, 2)) + exp(-pow(q * 48, 2)) - 0.42 * exp(-pow((q - 0.05) * 46, 2)) + 0.26 * exp(-pow((q - 0.23) * 15, 2)))
            }
            for n in 0..<steps {
                let u = Double(n) / Double(steps), v = Double(n + 1) / Double(steps), behind = wrap(now - u), on = pow(1 - behind, 1.6)
                guard on > 0.03 else { continue }
                let p = shape([(u * s.width, y + height(u)), (v * s.width, y + height(v))], closed: false)
                line(p, side * 0.022, c.alpha(on * 0.22)); line(p, side * 0.0075, c.alpha(on))
            }
            let dot = CGPoint(x: now * s.width, y: y + height(now)); g.setFillColor(RGBA.white.cg); g.fillEllipse(in: CGRect(x: dot.x - side * 0.011, y: dot.y - side * 0.011, width: side * 0.022, height: side * 0.022))
        case "Countdown":
            let left = 3 - Int(wrap(t / 3) * 3 + 0.0001), u = wrap(t), c = color ?? .white, z = side * 0.2, mid = CGPoint(x: s.width / 2, y: s.height / 2)
            g.setFillColor(RGBA.black.alpha(0.28 * min(1, k * 1.4)).cg); g.fillEllipse(in: CGRect(x: mid.x - z, y: mid.y - z, width: z * 2, height: z * 2))
            g.setStrokeColor(c.alpha(0.3).cg); g.setLineWidth(side * 0.012); g.strokeEllipse(in: CGRect(x: mid.x - z, y: mid.y - z, width: z * 2, height: z * 2))
            g.setStrokeColor(c.cg); g.setLineCap(.round); g.addArc(center: mid, radius: z, startAngle: -.pi / 2, endAngle: -.pi / 2 + round * max(1 - u, 0.001), clockwise: false); g.strokePath()
            let pop = 1 + 0.45 * pow(1 - min(u * 4, 1), 2); g.translateBy(x: mid.x, y: mid.y); g.scaleBy(x: pop, y: pop); write("\(max(left, 1))", z * 1.25, .heavy, c, at: .zero)
        default:
            // The orange date that compact cameras burned into prints. A decoration, so always the same one.
            let c = color ?? RGBA(hex: "ff8a2b"), z = side * 0.052
            g.setShadow(offset: .zero, blur: z * 0.5, color: c.alpha(0.9).cg); write("'98  7 14", z, .bold, c.alpha(min(1, 0.45 + k * 0.7)), at: CGPoint(x: s.width - z * 4, y: s.height - z * 2), mono: true)
        }
    }
}
