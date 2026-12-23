import CoreGraphics
import CoreImage

/// A small drawn scene that moves: evening light, hills and someone dancing.
/// Effect lists show it when there is no clip yet, or when a clip has nobody in it for the body effects.
nonisolated enum SampleScene {
    /// The dance repeats after this many seconds, twice in one round of an effect.
    static let length = 1.5

    static func picture(_ size: CGSize, at t: Double) -> CIImage { image(size) { scene($0, size, t); person($0, size, t) } }
    /// White where the person is, for effects that treat people and background differently.
    static func mask(_ size: CGSize, at t: Double) -> CIImage {
        image(size) { g in
            g.setFillColor(CGColor(gray: 0, alpha: 1)); g.fill(CGRect(origin: .zero, size: size))
            person(g, size, t, plain: CGColor(gray: 1, alpha: 1))
        }
    }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static func rgb(_ hex: Int, _ alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha)
    }
    private static func image(_ size: CGSize, _ draw: (CGContext) -> Void) -> CIImage {
        let g = CGContext(data: nil, width: max(Int(size.width), 1), height: max(Int(size.height), 1), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(g)
        return CIImage(cgImage: g.makeImage()!)
    }

    private static func scene(_ g: CGContext, _ s: CGSize, _ t: Double) {
        let w = s.width, h = s.height, side = min(w, h), turn = t / length * 2 * .pi, ground = h * 0.3
        let sky = CGGradient(colorsSpace: space, colors: [rgb(0xffc27a), rgb(0xf77f7f), rgb(0x9a4f96), rgb(0x35306f)] as CFArray, locations: [0, 0.28, 0.62, 1])!
        g.drawLinearGradient(sky, start: CGPoint(x: 0, y: ground), end: CGPoint(x: 0, y: h), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        let sun = CGPoint(x: w * 0.72, y: ground + h * 0.2), glow = CGGradient(colorsSpace: space, colors: [rgb(0xfff2c8, 0.75), rgb(0xffd08a, 0)] as CFArray, locations: [0, 1])!
        g.drawRadialGradient(glow, startCenter: sun, startRadius: 0, endCenter: sun, endRadius: side * 0.5, options: [])
        g.setFillColor(rgb(0xfff6d8)); g.fillEllipse(in: CGRect(x: sun.x - side * 0.11, y: sun.y - side * 0.11, width: side * 0.22, height: side * 0.22))
        for n in 0..<3 {
            let x = w * (0.1 + 0.36 * Double(n)) + sin(turn + Double(n)) * side * 0.02, y = h * (0.83 - 0.07 * Double(n % 2)), r = side * 0.05
            g.setFillColor(rgb(0xffe3d3, 0.5))
            for m in 0..<4 { g.fillEllipse(in: CGRect(x: x + Double(m) * r * 0.9, y: y - r * (m % 2 == 0 ? 0.5 : 0.8), width: r * 1.8, height: r * (m % 2 == 0 ? 1 : 1.6))) }
        }
        for (n, c) in [0x7b4a8c, 0x4d3a78].enumerated() {
            let base = ground + h * (0.13 - 0.07 * Double(n)), p = CGMutablePath()
            p.move(to: .zero)
            for x in stride(from: 0, through: w + 4, by: 4) { p.addLine(to: CGPoint(x: x, y: base + sin(x / side * (3.2 + 2 * Double(n)) + Double(n) * 2 + 0.6) * h * 0.055)) }
            p.addLine(to: CGPoint(x: w + 4, y: 0)); p.closeSubpath()
            g.setFillColor(rgb(c)); g.addPath(p); g.fillPath()
        }
        // A town with lit windows, so effects that work on bright spots have something to catch.
        for n in 0..<Int(w / side * 9) {
            let x = (Double(n) + 0.15) * side / 9, tall = h * (0.06 + 0.11 * abs(sin(Double(n) * 2.7 + 1)))
            g.setFillColor(rgb(0x2a2350)); g.fill(CGRect(x: x, y: ground - 1, width: side * 0.088, height: tall))
            for m in 0..<Int(tall / (side * 0.034)) where (n * 3 + m * 5) % 4 != 0 {
                let on = 0.65 + 0.35 * sin(turn * 2 + Double(n * 5 + m))
                g.setFillColor(rgb(0xffe9a8, on)); g.fill(CGRect(x: x + side * (m % 2 == 0 ? 0.018 : 0.05), y: ground + side * (0.012 + 0.034 * Double(m)), width: side * 0.018, height: side * 0.016))
            }
        }
        let floor = CGGradient(colorsSpace: space, colors: [rgb(0x57407f), rgb(0x1c1838)] as CFArray, locations: [0, 1])!
        g.saveGState(); g.clip(to: CGRect(x: 0, y: 0, width: w, height: ground)); g.drawLinearGradient(floor, start: CGPoint(x: 0, y: ground), end: .zero, options: []); g.restoreGState()
        g.setFillColor(rgb(0xffc27a, 0.35))
        for n in 0..<5 { let l = side * (0.24 - 0.035 * Double(n)); g.fill(CGRect(x: sun.x - l / 2 + sin(turn * 2 + Double(n)) * side * 0.01, y: ground * (0.86 - 0.17 * Double(n)), width: l, height: side * 0.011)) }
    }

    private static func person(_ g: CGContext, _ s: CGSize, _ t: Double, plain: CGColor? = nil) {
        let k = min(s.height * 0.86, s.width * 1.15), turn = t / length * 2 * .pi, x0 = s.width * 0.46, y0 = s.height * 0.04
        let hop = abs(sin(turn)) * 0.03, sway = sin(turn) * 0.045
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x0 + (x + sway * y) * k, y: y0 + (y + hop * min(y * 6, 1)) * k) }
        func limb(_ points: [CGPoint], _ width: Double, _ color: Int) {
            g.setStrokeColor(plain ?? rgb(color)); g.setLineWidth(width * k); g.setLineCap(.round); g.setLineJoin(.round)
            g.addLines(between: points); g.strokePath()
        }
        func ball(_ c: CGPoint, _ rx: Double, _ ry: Double, _ color: Int) {
            g.setFillColor(plain ?? rgb(color)); g.fillEllipse(in: CGRect(x: c.x - rx * k, y: c.y - ry * k, width: rx * 2 * k, height: ry * 2 * k))
        }
        let step = sin(turn), skin = 0xd9986b, shirt = 0xffd23f, jeans = 0x2f8fa3, hair = 0x33203a
        // Behind the body: hair and the far arm.
        ball(at(-0.005, 0.86), 0.108, 0.115, hair)
        limb([at(-0.085, 0.67), at(-0.2, 0.62 + 0.09 * step), at(-0.25, 0.77 + 0.1 * step)], 0.052, skin)
        limb([at(-0.085, 0.67), at(-0.15, 0.64 + 0.05 * step)], 0.07, shirt)
        // Legs and shoes.
        limb([at(0.035, 0.38), at(0.09 + 0.03 * step, 0.2), at(0.085, 0.045)], 0.082, 0x27788a)
        limb([at(-0.035, 0.38), at(-0.1 + 0.03 * step, 0.21), at(-0.09, 0.045)], 0.082, jeans)
        limb([at(-0.09, 0.02), at(-0.14, 0.015)], 0.046, 0xffffff); limb([at(0.085, 0.02), at(0.14, 0.015)], 0.046, 0xffffff)
        // Body, near arm, head.
        limb([at(0, 0.44), at(0, 0.64)], 0.19, shirt)
        limb([at(0.09, 0.67), at(0.2, 0.7 - 0.08 * step), at(0.19, 0.86 - 0.09 * step)], 0.052, skin)
        limb([at(0.09, 0.67), at(0.16, 0.685 - 0.05 * step)], 0.07, shirt)
        limb([at(0, 0.72), at(0, 0.78)], 0.055, skin)
        ball(at(0.004, 0.845), 0.078, 0.092, skin)
        guard plain == nil else { return }
        ball(at(0, 0.915), 0.085, 0.045, hair)
        ball(at(-0.026, 0.85), 0.009, 0.013, hair); ball(at(0.034, 0.85), 0.009, 0.013, hair)
        g.setStrokeColor(rgb(0x8a3b3b)); g.setLineWidth(0.011 * k); g.setLineCap(.round)
        g.addArc(center: at(0.004, 0.822), radius: 0.028 * k, startAngle: .pi * 1.15, endAngle: .pi * 1.85, clockwise: false); g.strokePath()
        g.setFillColor(rgb(0xffffff, 0.22)); g.fill(CGRect(x: at(-0.06, 0.5).x, y: at(0, 0.53).y, width: 0.12 * k, height: 0.018 * k))
    }
}
