import CoreImage
import UIKit

nonisolated enum TextRenderer {
    static let fonts = ["System", "Rounded", "Serif", "Mono", "AvenirNext-Bold", "Futura-CondensedExtraBold", "Didot-Bold",
                        "AmericanTypewriter-Bold", "MarkerFelt-Wide", "ChalkboardSE-Bold", "Copperplate-Bold", "Noteworthy-Bold",
                        "SnellRoundhand-Bold", "Baskerville-BoldItalic", "GillSans-UltraBold", "HelveticaNeue-CondensedBlack",
                        "PartyLetPlain", "SavoyeLetPlain", "Papyrus", "Rockwell-Bold", "Optima-ExtraBlack", "BradleyHandITCTT-Bold"]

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

    static func size(_ item: TextItem, canvas: CGSize) -> CGSize {
        image(item, canvas: canvas, at: 0, reveal: 1, detail: 1)?.extent.size ?? .zero
    }

    private static func draw(_ item: TextItem, _ size: Double, maxWidth: Double, shown: Int, active: Int?) -> CGImage? {
        let s = item.style
        let text = attributed(item, size, shown: shown, active: active)
        let opts: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        var box = text.boundingRect(with: CGSize(width: maxWidth, height: 20000), options: opts, context: nil).size
        box = CGSize(width: ceil(box.width) + 2, height: ceil(box.height) + 2)
        let pad = size * (0.28 + s.strokeWidth * 0.3 + max(s.shadow, s.glow) * 0.6)
        let arc = abs(s.curve) > 2 && !item.text.contains("\n")
        let radius = arc ? box.width / (abs(s.curve) * .pi / 180) : 0
        let rise = arc ? radius * (1 - cos(min(abs(s.curve), 360) * .pi / 360)) : 0
        var full = CGSize(width: box.width + pad * 2, height: box.height + rise + pad * 2)
        if arc { full.width = max(min(full.width, 2 * radius + box.height * 2 + pad * 2), size) }
        full = CGSize(width: min(ceil(full.width), 8000), height: min(ceil(full.height), 8000))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard

        func paint(_ a: NSAttributedString, _ ctx: CGContext) {
            guard arc else {
                a.draw(with: CGRect(x: pad, y: pad, width: box.width, height: box.height), options: opts, context: nil)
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
                ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: size * 0.22).cgPath)
                ctx.fillPath()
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
            paint(text, ctx)
            ctx.restoreGState()
        }.cgImage
    }
}
