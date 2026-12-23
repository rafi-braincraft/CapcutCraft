import CoreImage
import UIKit

nonisolated enum TextRenderer {
    private static let system = ["System", "Rounded", "Serif", "Mono", "AvenirNext-Bold", "Futura-CondensedExtraBold", "Didot-Bold",
                                 "AmericanTypewriter-Bold", "MarkerFelt-Wide", "ChalkboardSE-Bold", "Copperplate-Bold", "Noteworthy-Bold",
                                 "SnellRoundhand-Bold", "Baskerville-BoldItalic", "GillSans-UltraBold", "HelveticaNeue-CondensedBlack",
                                 "Papyrus", "Rockwell-Bold", "Optima-ExtraBlack", "BradleyHandITCTT-Bold"]
    /// The user's own fonts first, then bundled ones, then the system's.
    static var fonts: [String] { FontLibrary.imported + FontLibrary.bundled + system }

    static func forget() { cache.removeAllObjects() }
    nonisolated(unsafe) private static let cache: NSCache<NSString, CIImage> = {
        let c = NSCache<NSString, CIImage>()
        c.countLimit = 160
        return c
    }()

    static func font(_ s: TextStyle, _ size: Double) -> UIFont {
        let weight: UIFont.Weight = s.bold ? .bold : .regular
        var f: UIFont
        switch s.font {
        case "System": f = .systemFont(ofSize: size, weight: weight)
        case "Rounded", "Serif":
            let d = UIFont.systemFont(ofSize: size, weight: weight).fontDescriptor
            f = UIFont(descriptor: d.withDesign(s.font == "Serif" ? .serif : .rounded) ?? d, size: size)
        case "Mono": f = .monospacedSystemFont(ofSize: size, weight: weight)
        default: f = UIFont(name: s.font, size: size) ?? .systemFont(ofSize: size, weight: weight)
        }
        if s.italic, let d = f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(.traitItalic)) {
            f = UIFont(descriptor: d, size: size)
        }
        return f
    }

    private static func attributed(_ item: TextItem, _ size: Double, shown: Int, active: Int?) -> NSMutableAttributedString {
        let s = item.style, para = NSMutableParagraphStyle()
        para.alignment = s.align == .left ? .left : s.align == .right ? .right : .center
        para.lineSpacing = s.lineSpacing * size
        let out = NSMutableAttributedString(string: item.text, attributes: [
            .font: font(s, size), .foregroundColor: UIColor(cgColor: s.color.cg), .paragraphStyle: para, .kern: s.letterSpacing * size])
        if s.underline { out.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: out.length)) }
        if let active, let color = s.highlight, item.words.indices.contains(active) {
            var from = 0
            let ns = item.text as NSString
            for (i, w) in item.words.enumerated() {
                let r = ns.range(of: w.text, range: NSRange(location: from, length: ns.length - from))
                guard r.location != NSNotFound else { continue }
                if i == active { out.addAttribute(.foregroundColor, value: UIColor(cgColor: color.cg), range: r); break }
                from = r.upperBound
            }
        }
        // Hidden characters stay in the layout so typed text does not reflow.
        if shown < item.text.count {
            let head = String(item.text.prefix(shown)).utf16.count
            out.addAttribute(.foregroundColor, value: UIColor.clear, range: NSRange(location: head, length: out.length - head))
        }
        return out
    }

    /// `canvas` is in pixels. The result is centred on the origin at transform scale 1.
    static func image(_ item: TextItem, canvas: CGSize, at t: Double, reveal: Double, detail: Double) -> CIImage? {
        FontLibrary.load()
        let s = item.style
        let k = min(max((detail * 2).rounded(.up) / 2, 0.5), 4)
        let base = s.size * min(canvas.width, canvas.height)
        let shown = Int((Double(item.text.count) * reveal).rounded(.down))
        let active = s.highlight == nil ? nil : item.words.lastIndex { t >= $0.start }
        let hash = "\(item.text)|\(s.hashValue)|\(Int(canvas.width))x\(Int(canvas.height))|\(k)|\(shown)|\(active ?? -1)" as NSString
        if let hit = cache.object(forKey: hash) { return hit }
        guard !item.text.isEmpty, let cg = draw(item, base * k, maxWidth: canvas.width * 0.92 * k, shown: shown, active: active) else { return nil }
        let raw = CIImage(cgImage: cg)
        let out = raw.moved(-raw.extent.width / 2, -raw.extent.height / 2).transformed(by: .init(scaleX: 1 / k, y: 1 / k))
        cache.setObject(out, forKey: hash)
        return out
    }

    /// Clear space drawn around the words for outlines, glow and shadow.
    static func padding(_ s: TextStyle, _ size: Double) -> Double { size * (0.28 + s.strokeWidth * 0.3 + max(s.shadow, s.glow) * 0.6) }

    static func size(_ item: TextItem, canvas: CGSize) -> CGSize {
        image(item, canvas: canvas, at: 0, reveal: 1, detail: 1)?.extent.size ?? .zero
    }

    private static func draw(_ item: TextItem, _ size: Double, maxWidth: Double, shown: Int, active: Int?) -> CGImage? {
        let s = item.style
        let text = attributed(item, size, shown: shown, active: active)
        let opts: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let arc = abs(s.curve) > 2 && !item.text.contains("\n")
        // Curved text runs in one line, so it's measured without wrapping and shrunk if the arc is too wide.
        var box = text.boundingRect(with: CGSize(width: arc ? 100_000 : maxWidth, height: 20000), options: opts, context: nil).size
        box = CGSize(width: ceil(box.width) + 2, height: ceil(box.height) + 2)
        let pad = padding(s, size)
        if arc {
            let turn = min(abs(s.curve), 180) * .pi / 180, across = 2 * box.width / (abs(s.curve) * .pi / 180) * sin(turn / 2) + box.height + pad * 2
            if across > maxWidth * 1.02 { return draw(item, size * maxWidth / across, maxWidth: maxWidth, shown: shown, active: active) }
        }
        let radius = arc ? box.width / (abs(s.curve) * .pi / 180) : 0
        let rise = arc ? radius * (1 - cos(min(abs(s.curve), 360) * .pi / 360)) : 0
        var full = CGSize(width: box.width + pad * 2, height: box.height + rise + pad * 2)
        if arc { full.width = max(min(full.width, 2 * radius + box.height * 2 + pad * 2), size) }
        // Shapes need more room around the words than a plain box.
        switch s.background.a > 0 ? s.backdrop : nil {
        case .circle, .ring: let d = hypot(box.width, box.height) + size * 0.7; full = CGSize(width: d, height: d)
        case .burst: let d = hypot(box.width, box.height) * 1.22 + size; full = CGSize(width: d, height: d)
        case .ribbon: full.width += size * 1.7
        case .bubble: full.height += size * 0.9
        case .slant, .brush, .ticket, .pill: full.width += size * 0.9
        case .outline, .corners: full.width += size * 0.7; full.height += size * 0.35
        case .bar: full.width += size * 0.9
        default: break
        }
        full = CGSize(width: min(ceil(full.width), 8000), height: min(ceil(full.height), 8000))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard

        func paint(_ a: NSAttributedString, _ ctx: CGContext) {
            guard arc else {
                a.draw(with: CGRect(x: (full.width - box.width) / 2, y: (full.height - box.height) / 2, width: box.width, height: box.height), options: opts, context: nil)
                return
            }
            let up = s.curve > 0
            var x = 0.0
            (a.string as NSString).enumerateSubstrings(in: NSRange(location: 0, length: a.length), options: .byComposedCharacterSequences) { _, r, _, _ in
                let glyph = a.attributedSubstring(from: r)
                let w = glyph.size().width
                let angle = (x + w / 2 - box.width / 2) / radius * (up ? 1 : -1)
                ctx.saveGState()
                ctx.translateBy(x: full.width / 2, y: up ? pad + radius + box.height / 2 : full.height - pad - radius - box.height / 2)
                ctx.rotate(by: angle)
                glyph.draw(at: CGPoint(x: -w / 2, y: (up ? -radius : radius) - box.height / 2))
                ctx.restoreGState()
                x += w
            }
        }

        return UIGraphicsImageRenderer(size: full, format: format).image { r in
            let ctx = r.cgContext
            if s.background.a > 0 {
                ctx.setFillColor(s.background.cg)
                let rect = CGRect(origin: .zero, size: full).insetBy(dx: pad * 0.35, dy: pad * 0.55)
                if let b = s.backdrop { backdrop(b, ctx, full, box, size, s.background) } else {
                    ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: size * 0.22).cgPath)
                    ctx.fillPath()
                }
            }
            if s.glow > 0 {
                ctx.saveGState()
                for _ in 0..<2 {
                    ctx.setShadow(offset: .zero, blur: size * 0.45 * s.glow, color: s.glowColor.cg)
                    paint(text, ctx)
                }
                ctx.restoreGState()
            }
            ctx.saveGState()
            if s.shadow > 0 {
                ctx.setShadow(offset: CGSize(width: size * 0.05 * s.shadow, height: size * 0.07 * s.shadow), blur: size * 0.14 * s.shadow,
                              color: CGColor(gray: 0, alpha: 0.75))
            }
            if s.strokeWidth > 0 {
                let line = NSMutableAttributedString(attributedString: text)
                let all = NSRange(location: 0, length: line.length)
                line.addAttribute(.strokeWidth, value: s.strokeWidth * 34, range: all)
                line.addAttribute(.strokeColor, value: UIColor(cgColor: s.strokeColor.cg), range: all)
                if shown < item.text.count {
                    let head = String(item.text.prefix(shown)).utf16.count
                    line.addAttribute(.strokeColor, value: UIColor.clear, range: NSRange(location: head, length: line.length - head))
                }
                ctx.setLineJoin(.round)
                paint(line, ctx)
                ctx.setShadow(offset: .zero, blur: 0, color: nil)
            }
            if let end = s.gradient, let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [s.color.cg, end.cg] as CFArray, locations: [0, 1]) {
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                paint(text, ctx)
                ctx.setBlendMode(.sourceAtop)
                ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: (full.height - box.height) / 2), end: CGPoint(x: 0, y: (full.height + box.height) / 2), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                ctx.endTransparencyLayer()
            } else { paint(text, ctx) }
            ctx.restoreGState()
        }.cgImage
    }

    private static func backdrop(_ b: Backdrop, _ c: CGContext, _ full: CGSize, _ box: CGSize, _ u: Double, _ color: RGBA) {
        let mid = CGPoint(x: full.width / 2, y: full.height / 2), padX = u * 0.42, padY = u * 0.16
        let r = CGRect(x: mid.x - box.width / 2 - padX, y: mid.y - box.height / 2 - padY, width: box.width + padX * 2, height: box.height + padY * 2)
        func poly(_ p: [CGPoint]) { c.addLines(between: p); c.closePath(); c.fillPath() }
        c.setFillColor(color.cg); c.setStrokeColor(color.cg); c.setLineWidth(max(1, u * 0.055))
        switch b {
        case .box: c.fill(r)
        case .pill: c.addPath(CGPath(roundedRect: r.insetBy(dx: -u * 0.16, dy: 0), cornerWidth: r.height / 2, cornerHeight: r.height / 2, transform: nil)); c.fillPath()
        case .circle: c.fillEllipse(in: CGRect(origin: .zero, size: full).insetBy(dx: u * 0.08, dy: u * 0.08))
        case .ring: c.strokeEllipse(in: CGRect(origin: .zero, size: full).insetBy(dx: u * 0.1, dy: u * 0.1)); c.setLineWidth(u * 0.02); c.strokeEllipse(in: CGRect(origin: .zero, size: full).insetBy(dx: u * 0.22, dy: u * 0.22))
        case .burst:
            let big = full.width / 2 - u * 0.05, n = 18
            poly((0..<(n * 2)).map { let a = Double($0) * .pi / Double(n), l = $0 % 2 == 0 ? big : big * 0.86; return CGPoint(x: mid.x + cos(a) * l, y: mid.y + sin(a) * l) })
        case .ribbon:
            let t = u * 0.5, low = u * 0.16, dark = RGBA(r: color.r * 0.6, g: color.g * 0.6, b: color.b * 0.6, a: color.a)
            c.setFillColor(dark.cg)
            poly([CGPoint(x: r.minX - t, y: r.minY + low), CGPoint(x: r.minX + t * 0.4, y: r.minY + low), CGPoint(x: r.minX + t * 0.4, y: r.maxY + low), CGPoint(x: r.minX - t, y: r.maxY + low), CGPoint(x: r.minX - t * 0.45, y: r.midY + low)])
            poly([CGPoint(x: r.maxX + t, y: r.minY + low), CGPoint(x: r.maxX - t * 0.4, y: r.minY + low), CGPoint(x: r.maxX - t * 0.4, y: r.maxY + low), CGPoint(x: r.maxX + t, y: r.maxY + low), CGPoint(x: r.maxX + t * 0.45, y: r.midY + low)])
            c.setFillColor(color.cg); c.fill(r)
        case .bubble:
            c.addPath(CGPath(roundedRect: r, cornerWidth: min(u * 0.4, r.height / 2), cornerHeight: min(u * 0.4, r.height / 2), transform: nil)); c.fillPath()
            poly([CGPoint(x: r.minX + r.width * 0.2, y: r.maxY - 1), CGPoint(x: r.minX + r.width * 0.2 + u * 0.5, y: r.maxY - 1), CGPoint(x: r.minX + r.width * 0.16, y: r.maxY + u * 0.4)])
        case .ticket:
            let q = r.insetBy(dx: -u * 0.2, dy: 0), n = min(r.height * 0.2, u * 0.25), p = CGMutablePath()
            p.addRect(q); p.addEllipse(in: CGRect(x: q.minX - n, y: q.midY - n, width: n * 2, height: n * 2)); p.addEllipse(in: CGRect(x: q.maxX - n, y: q.midY - n, width: n * 2, height: n * 2))
            // Clip first: clipping empties the current path.
            c.saveGState(); c.clip(to: q); c.addPath(p); c.fillPath(using: .evenOdd); c.restoreGState()
        case .slant: let k = min(r.height * 0.25, u * 0.4); poly([CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX + k, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX - k, y: r.maxY)])
        case .brush:
            // Overlapping uneven strokes with ragged ends.
            let n = max(5, Int(r.height / (u * 0.16)))
            for i in 0...n {
                let y = r.minY + r.height * Double(i) / Double(n), a = Effects.noise(Double(i) * 3.1) * u * 0.32, z = Effects.noise(Double(i) * 7.7) * u * 0.32
                c.setLineCap(.round); c.setLineWidth(r.height / Double(n) * 1.5); c.move(to: CGPoint(x: r.minX + a, y: y)); c.addLine(to: CGPoint(x: r.maxX + z, y: y + Effects.noise(Double(i)) * u * 0.03)); c.strokePath()
            }
        case .outline: c.stroke(r.insetBy(dx: -u * 0.12, dy: -u * 0.06))
        case .underline: c.setLineCap(.round); c.setLineWidth(u * 0.09); c.move(to: CGPoint(x: r.minX + padX, y: r.maxY - u * 0.02)); c.addLine(to: CGPoint(x: r.maxX - padX, y: r.maxY - u * 0.02)); c.strokePath()
        case .bar: c.fill(CGRect(x: r.minX - u * 0.1, y: r.minY + u * 0.1, width: u * 0.14, height: r.height - u * 0.2))
        case .corners:
            let q = r.insetBy(dx: -u * 0.14, dy: -u * 0.08), l = min(q.width, q.height) * 0.3
            for (x, y, dx, dy) in [(q.minX, q.minY, 1.0, 1.0), (q.maxX, q.minY, -1, 1), (q.minX, q.maxY, 1, -1), (q.maxX, q.maxY, -1, -1)] { c.move(to: CGPoint(x: x + dx * l, y: y)); c.addLine(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x, y: y + dy * l)) }
            c.strokePath()
        }
    }
}
