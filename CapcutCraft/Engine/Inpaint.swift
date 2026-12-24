import CoreGraphics
import CoreImage
import Foundation

/// Fills an area of a photo with texture from the rest of the photo, on the device. It works from a small version up:
/// every square around the hole looks for its best match in the known picture (PatchMatch), and the matches vote on
/// the new pixels. Good for objects on ground, walls, water, sky and other textures; it can't invent new things.
nonisolated enum Inpaint {
    private static let r = 3
    /// How far a copied square may change its colour to fit in, so that light and shadow carry on smoothly. A change has its price: a square that already fits is better.
    private static let shift: Float = 40
    private static let price: Float = 0.12
    /// How much the light around the hole, spread evenly into it, decides what fits, and how many pixels deep that reaches.
    private static let lead: Float = 1
    private static let reach: Float = 48
    /// Where the colours around the hole differ by more than about this, in steps of 255, they say nothing about what lies between them.
    private static let agree: Float = 16
    /// How many first guesses compete for the best start.
    private static let starts = 16
    /// What it costs to fill a hole with colours that are nowhere to be seen around it.
    private static let foreign: Float = 1
    /// The longest side the search runs at. Detail is then copied from the full picture.
    private static let workSide = 900.0

    /// `mask` is white where the picture should be filled and is stretched over it.
    static func fill(_ image: CGImage, mask: CGImage, progress: (@Sendable (Double) -> Void)? = nil) throws -> CGImage {
        let W = image.width, H = image.height
        guard let holes = grey(mask, W, H), var full = pixels(image, W, H) else { throw EngineError("This picture could not be read.") }
        var minX = W, minY = H, maxX = -1, maxY = -1
        for y in 0..<H { for x in 0..<W where holes[y * W + x] > 40 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
        guard maxX >= minX else { return image }
        // Only the neighbourhood of the hole is searched.
        let room = max(max(maxX - minX, maxY - minY), 160), l = max(minX - room, 0), t = max(minY - room, 0), w = min(maxX + room, W - 1) - l + 1, h = min(maxY + room, H - 1) - t + 1
        let k = max(1, Double(max(w, h)) / workSide), sw = max(Int((Double(w) / k).rounded()), 2 * r + 2), sh = max(Int((Double(h) / k).rounded()), 2 * r + 2)

        // The small version: known pixels averaged, a pixel is a hole if any part of it is.
        let base = Grid(sw, sh)
        for y in 0..<sh {
            let y0 = t + y * h / sh, y1 = max(t + (y + 1) * h / sh, y0 + 1)
            for x in 0..<sw {
                let x0 = l + x * w / sw, x1 = max(l + (x + 1) * w / sw, x0 + 1)
                var sum = SIMD4<Float>.zero, n: Float = 0, hole = false
                for yy in y0..<min(y1, H) { for xx in x0..<min(x1, W) { let i = yy * W + xx; if holes[i] > 40 { hole = true } else { sum += SIMD4<Float>(full[i]); n += 1 } } }
                base.color[y * sw + x] = n > 0 ? sum / n : .zero
                base.hole[y * sw + x] = hole
            }
        }
        var levels = [base]
        while min(levels.last!.w, levels.last!.h) / 2 >= 24, levels.count < 7 { levels.append(levels.last!.half()) }
        // A hole can swallow every source square at a small size. Start at the smallest size that still has some.
        for (n, g) in levels.enumerated() { g.prepare(reach / Float(1 << n)) }
        while levels.count > 1, levels.last!.sources.count < 40 { levels.removeLast() }
        guard levels.last!.sources.count >= 20 else { throw EngineError("There isn't enough of the picture left to copy from. Paint over a smaller area.") }

        let count = levels.count
        for n in levels.indices.reversed() { levels[n].spread(n + 1 < count ? levels[n + 1] : nil) }
        for (n, g) in levels.reversed().enumerated() {
            // What the smaller size found is drawn with this size's detail before anything is compared with it.
            if n == 0 {
                // The smallest size is quick and decides over all the others, so several starts compete there.
                var best = Float.infinity, kept: Grid.State?
                g.question()
                for k in 0..<Inpaint.starts {
                    if k % 2 == 0 { g.smooth() } else { g.guess() }
                    g.scatter(UInt64(k))
                    for i in 0..<12 { g.search(UInt64(k * 1000 + i + 1)); g.vote() }
                    let c = g.misfit()
                    if c < best { best = c; kept = g.state }
                }
                if let kept { g.state = kept }
                progress?(1 / Double(count))
                continue
            }
            g.inherit(levels[count - n]); g.vote()
            let rounds = max(8 - n, 2)
            for i in 0..<rounds {
                g.search(UInt64(n * 100 + i + 1))
                g.vote()
                progress?((Double(n) + Double(i + 1) / Double(rounds)) / Double(count))
            }
        }

        // Back at full size: each new pixel is copied from where its small neighbours found their match.
        let g = levels[0], fx = Double(w) / Double(sw), fy = Double(h) / Double(sh)
        let out = UnsafeMutableBufferPointer<SIMD4<UInt8>>.allocate(capacity: W * H)
        defer { out.deallocate() }
        _ = out.initialize(from: full)
        nonisolated(unsafe) let to = out.baseAddress!
        full.withUnsafeBufferPointer { f in
            nonisolated(unsafe) let src = f.baseAddress!
            holes.withUnsafeBufferPointer { m in
                nonisolated(unsafe) let hole = m.baseAddress!
                DispatchQueue.concurrentPerform(iterations: maxY - minY + 1) { row in
                    let y = minY + row
                    for x in minX...maxX where hole[y * W + x] > 0 {
                        let gx = (Double(x - l) + 0.5) / fx - 0.5, gy = (Double(y - t) + 0.5) / fy - 0.5, ix = Int(floor(gx)), iy = Int(floor(gy)), ax = gx - Double(ix), ay = gy - Double(iy)
                        var sum = SIMD4<Float>.zero, all: Float = 0
                        for n in 0..<4 {
                            let cx = min(max(ix + n % 2, r), sw - 1 - r), cy = min(max(iy + n / 2, r), sh - 1 - r), i = cy * sw + cx
                            guard g.target[i] else { continue }
                            let s = g.from[i], sx = x + Int((Double(Int(s.x) - cx) * fx).rounded()), sy = y + Int((Double(Int(s.y) - cy) * fy).rounded())
                            guard (0..<W).contains(sx), (0..<H).contains(sy), hole[sy * W + sx] <= 40 else { continue }
                            let weight = Float((n % 2 == 0 ? 1 - ax : ax) * (n / 2 == 0 ? 1 - ay : ay)) + 0.001
                            sum += (SIMD4<Float>(src[sy * W + sx]) + g.change[i]) * weight; all += weight
                        }
                        let small = g.color[min(max(Int(gy.rounded()), 0), sh - 1) * sw + min(max(Int(gx.rounded()), 0), sw - 1)]
                        // Colours follow the small picture, detail the full one.
                        let new = all > 0 ? sum / all : small, a = Float(hole[y * W + x]) / 255
                        var c = SIMD4<Float>(src[y * W + x]) * (1 - a) + new * a
                        c.w = Float(src[y * W + x].w)
                        c.clamp(lowerBound: .zero, upperBound: SIMD4(repeating: 255))
                        to[y * W + x] = SIMD4<UInt8>(c, rounding: .toNearestOrEven)
                    }
                }
            }
        }
        full = Array(out)
        guard let ctx = canvas(W, H), let data = ctx.data else { throw EngineError("There isn't enough memory for this picture.") }
        full.withUnsafeBytes { p in for y in 0..<H { data.advanced(by: y * ctx.bytesPerRow).copyMemory(from: p.baseAddress! + y * W * 4, byteCount: W * 4) } }
        guard let made = ctx.makeImage() else { throw EngineError("There isn't enough memory for this picture.") }
        return made
    }

    private static func canvas(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func pixels(_ image: CGImage, _ w: Int, _ h: Int) -> [SIMD4<UInt8>]? {
        guard let ctx = canvas(w, h) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        return [SIMD4<UInt8>](unsafeUninitializedCapacity: w * h) { b, n in
            for y in 0..<h { UnsafeMutableRawPointer(b.baseAddress! + y * w).copyMemory(from: data.advanced(by: y * ctx.bytesPerRow), byteCount: w * 4) }
            n = w * h
        }
    }
    private static func grey(_ mask: CGImage, _ w: Int, _ h: Int) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: w * h)
        let ok = out.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.interpolationQuality = .high
            c.draw(mask, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? out : nil
    }

    /// The picture at one size, with the best match found for every square that touches the hole.
    private final class Grid: @unchecked Sendable {
        let w: Int, h: Int
        /// Colour, and in `w` how much the pixel can be trusted: 1 when known, less the deeper it is in the hole.
        let color: UnsafeMutablePointer<SIMD4<Float>>, next: UnsafeMutablePointer<SIMD4<Float>>
        let hole: UnsafeMutablePointer<Bool>, target: UnsafeMutablePointer<Bool>, source: UnsafeMutablePointer<Bool>
        let from: UnsafeMutablePointer<SIMD2<Int32>>, cost: UnsafeMutablePointer<Float>
        /// What is added to the colours of the matching square, and how much all pixels of a square can be trusted together.
        let change: UnsafeMutablePointer<SIMD4<Float>>, trust: UnsafeMutablePointer<Float>
        /// The colours around the hole spread evenly into it, and in `w` how much they agree there: 1 inside a wall or sky, 0 among leaves or where the sky meets the sea.
        /// Then how much each pixel should follow them, both added up over a square, and how freely the square may change its colour.
        let light: UnsafeMutablePointer<SIMD4<Float>>, pull: UnsafeMutablePointer<Float>, wish: UnsafeMutablePointer<SIMD4<Float>>, pulls: UnsafeMutablePointer<Float>, ease: UnsafeMutablePointer<Float>, same: UnsafeMutablePointer<Float>
        /// What a square costs extra because its colours don't occur around the hole. Only the smallest size has it; the others follow that one.
        private var odd: UnsafeMutablePointer<Float>?
        private(set) var sources: [SIMD2<Int32>] = []
        private var rows = 0..<0

        init(_ w: Int, _ h: Int) {
            self.w = w; self.h = h
            let n = w * h
            color = .allocate(capacity: n); color.initialize(repeating: .zero, count: n)
            next = .allocate(capacity: n); next.initialize(repeating: .zero, count: n)
            hole = .allocate(capacity: n); hole.initialize(repeating: false, count: n)
            target = .allocate(capacity: n); target.initialize(repeating: false, count: n)
            source = .allocate(capacity: n); source.initialize(repeating: false, count: n)
            from = .allocate(capacity: n); from.initialize(repeating: .zero, count: n)
            cost = .allocate(capacity: n); cost.initialize(repeating: .infinity, count: n)
            change = .allocate(capacity: n); change.initialize(repeating: .zero, count: n)
            trust = .allocate(capacity: n); trust.initialize(repeating: 1, count: n)
            light = .allocate(capacity: n); light.initialize(repeating: .zero, count: n)
            pull = .allocate(capacity: n); pull.initialize(repeating: 0, count: n)
            wish = .allocate(capacity: n); wish.initialize(repeating: .zero, count: n)
            pulls = .allocate(capacity: n); pulls.initialize(repeating: 0, count: n)
            ease = .allocate(capacity: n); ease.initialize(repeating: 0, count: n)
            same = .allocate(capacity: n); same.initialize(repeating: 0, count: n)
        }
        deinit { odd?.deallocate(); color.deallocate(); next.deallocate(); hole.deallocate(); target.deallocate(); source.deallocate(); from.deallocate(); cost.deallocate(); change.deallocate(); trust.deallocate(); light.deallocate(); pull.deallocate(); wish.deallocate(); pulls.deallocate(); ease.deallocate(); same.deallocate() }

        func half() -> Grid {
            let g = Grid(w / 2, h / 2)
            for y in 0..<g.h { for x in 0..<g.w {
                var sum = SIMD4<Float>.zero, n: Float = 0
                for i in [(y * 2) * w + x * 2, (y * 2) * w + x * 2 + 1, (y * 2 + 1) * w + x * 2, (y * 2 + 1) * w + x * 2 + 1] where !hole[i] { sum += color[i]; n += 1 }
                g.color[y * g.w + x] = n > 0 ? sum / n : .zero
                g.hole[y * g.w + x] = n < 4
            } }
            return g
        }

        func prepare(_ reach: Float) {
            // How deep each hole pixel is, from two passes over the picture.
            var deep = [Float](repeating: 0, count: w * h)
            for y in 0..<h { for x in 0..<w where hole[y * w + x] { deep[y * w + x] = min(x > 0 ? deep[y * w + x - 1] : 99, y > 0 ? deep[(y - 1) * w + x] : 99) + 1 } }
            for y in (0..<h).reversed() { for x in (0..<w).reversed() where hole[y * w + x] { deep[y * w + x] = min(deep[y * w + x], min(x < w - 1 ? deep[y * w + x + 1] : 99, y < h - 1 ? deep[(y + 1) * w + x] : 99) + 1) } }
            for i in 0..<w * h { color[i].w = hole[i] ? max(pow(1.3, -deep[i]), 0.05) : 1; pull[i] = hole[i] ? Inpaint.lead * exp(-deep[i] / reach) : 0 }
            var first = h, last = -1
            sources = []
            for y in r..<h - r { for x in r..<w - r {
                var touches = false
                scan: for dy in -r...r { for dx in -r...r where hole[(y + dy) * w + x + dx] { touches = true; break scan } }
                target[y * w + x] = touches; source[y * w + x] = !touches
                if touches {
                    first = min(first, y); last = max(last, y)
                    var all: Float = 0
                    for dy in -r...r { for dx in -r...r { all += color[(y + dy) * w + x + dx].w } }
                    trust[y * w + x] = all
                } else { sources.append(SIMD2(Int32(x), Int32(y))) }
            } }
            rows = first <= last ? first..<last + 1 : 0..<0
        }

        /// A smooth first guess from the edges inwards.
        func smooth() {
            var sum = SIMD4<Float>.zero, n: Float = 0
            for i in 0..<w * h where !hole[i] { sum += color[i]; n += 1 }
            let mean = sum / max(n, 1)
            for i in 0..<w * h where hole[i] { let t = color[i].w; color[i] = mean; color[i].w = t }
            for _ in 0..<160 { for y in 0..<h { for x in 0..<w where hole[y * w + x] {
                let i = y * w + x, t = color[i].w
                var c = (color[x > 0 ? i - 1 : i] + color[x < w - 1 ? i + 1 : i] + color[y > 0 ? i - w : i] + color[y < h - 1 ? i + w : i]) / 4
                c.w = t; color[i] = c
            } } }
        }

        /// Spreads the colours around the hole into it. The next smaller size has done most of the way.
        func spread(_ g: Grid?) {
            // `w` spreads the squares of the colours the same way. What they are more than the square of the spread colour is how much the colours differ.
            var sum = SIMD4<Float>.zero, n: Float = 0
            for i in 0..<w * h where !hole[i] { light[i] = color[i]; light[i].w = 0; light[i].w = (light[i] * light[i]).sum(); sum += light[i]; n += 1 }
            for y in 0..<h { for x in 0..<w where hole[y * w + x] { light[y * w + x] = g.map { $0.light[min(y / 2, $0.h - 1) * $0.w + min(x / 2, $0.w - 1)] } ?? sum / max(n, 1) } }
            for _ in 0..<(g == nil ? 200 : 24) { for y in 0..<h { for x in 0..<w where hole[y * w + x] {
                let i = y * w + x
                light[i] = (light[x > 0 ? i - 1 : i] + light[x < w - 1 ? i + 1 : i] + light[y > 0 ? i - w : i] + light[y < h - 1 ? i + w : i]) / 4
            } } }
            for i in 0..<w * h where hole[i] {
                var c = light[i]; c.w = 0
                same[i] = exp(-max(light[i].w - (c * c).sum(), 0) / (3 * Inpaint.agree * Inpaint.agree))
            }
            for y in r..<h - r { for x in r..<w - r where target[y * w + x] {
                var a = SIMD4<Float>.zero, b: Float = 0, c: Float = 0, k: Float = 0
                for dy in -r...r { for dx in -r...r { let i = (y + dy) * w + x + dx, f = pull[i] * same[i]; a += light[i] * f; b += f; if hole[i] { c += same[i]; k += 1 } } }
                a.w = 0
                wish[y * w + x] = a; pulls[y * w + x] = b; ease[y * w + x] = c / max(k, 1)
            } }
            for i in 0..<w * h { pull[i] *= same[i] }
        }

        /// Starts from what the border suggests.
        /// Where they disagree, their mean is a colour that may exist nowhere, so the nearest real one is the better start.
        func guess() {
            var from = [Int](repeating: -1, count: w * h), line: [Int] = [], n = 0
            for y in 0..<h { for x in 0..<w where !hole[y * w + x] {
                let i = y * w + x
                if (x > 0 && hole[i - 1]) || (x < w - 1 && hole[i + 1]) || (y > 0 && hole[i - w]) || (y < h - 1 && hole[i + w]) { from[i] = i; line.append(i) }
            } }
            while n < line.count {
                let i = line[n], x = i % w; n += 1
                func reach(_ j: Int) { if hole[j], from[j] < 0 { from[j] = from[i]; line.append(j) } }
                if x > 0 { reach(i - 1) }; if x < w - 1 { reach(i + 1) }; if i >= w { reach(i - w) }; if i < w * (h - 1) { reach(i + w) }
            }
            for i in 0..<w * h where hole[i] {
                let t = color[i].w, k = from[i] < 0 ? 1 : same[i]
                color[i] = light[i] * k + (k < 1 ? color[from[i]] * (1 - k) : .zero); color[i].w = t
            }
        }

        typealias State = (from: [SIMD2<Int32>], color: [SIMD4<Float>])
        /// What has been found so far.
        var state: State {
            get { (Array(UnsafeBufferPointer(start: from, count: w * h)), Array(UnsafeBufferPointer(start: color, count: w * h))) }
            set { from.update(from: newValue.from, count: w * h); color.update(from: newValue.color, count: w * h) }
        }
        /// How badly all squares together fit now.
        /// Whatever goes on through a hole can be seen at its border. So a colour that is nowhere to be seen there is probably wrong,
        /// like the light floor behind a chair showing up in the middle of its seat.
        func question() {
            var rim: [SIMD4<Float>] = []
            for y in 0..<h { for x in 0..<w where !hole[y * w + x] {
                let by = (max(y - 2, 0)...min(y + 2, h - 1)).contains { v in (max(x - 2, 0)...min(x + 2, w - 1)).contains { u in hole[v * w + u] } }
                if by { var c = color[y * w + x]; c.w = 0; rim.append(c) }
            } }
            guard !rim.isEmpty, w > 2 * r, h > 2 * r else { return }
            // Differences this small are only grain.
            let grain: Float = 300
            let far = (0..<w * h).map { i -> Float in
                guard !hole[i] else { return 0 }
                var c = color[i], best = Float.infinity; c.w = 0
                for p in rim { let d = c - p; best = min(best, (d * d).sum()) }
                return max(best - grain, 0)
            }
            let all = odd ?? .allocate(capacity: w * h); all.initialize(repeating: 0, count: w * h); odd = all
            for y in r..<h - r { for x in r..<w - r {
                var sum: Float = 0
                for v in y - r...y + r { for u in x - r...x + r { sum += far[v * w + u] } }
                all[y * w + x] = sum * Inpaint.foreign
            } }
        }
        func misfit() -> Float { measure(); return (0..<w * h).reduce(0) { target[$1] ? $0 + cost[$1] : $0 } }

        func scatter(_ seed: UInt64 = 0) {
            var s: UInt64 = 88_172_645_463_325_252 &+ seed &* 7_046_029_254_386_353_087
            for i in 0..<w * h where target[i] { s ^= s << 13; s ^= s >> 7; s ^= s << 17; from[i] = sources[Int(s % UInt64(sources.count))] }
            measure()
        }

        /// Starts from the matches and colours of the next smaller size.
        func inherit(_ g: Grid) {
            var s: UInt64 = 362_436_069_362_436_069
            for y in 0..<h { for x in 0..<w {
                let i = y * w + x, sx = min(x / 2, g.w - 1), sy = min(y / 2, g.h - 1)
                if hole[i] { let t = color[i].w; color[i] = g.color[sy * g.w + sx]; color[i].w = t }
                guard target[i] else { continue }
                let q = min(max(sy, r), g.h - 1 - r) * g.w + min(max(sx, r), g.w - 1 - r), f = g.from[q], x2 = Int(f.x) * 2 + x % 2, y2 = Int(f.y) * 2 + y % 2
                if g.target[q], x2 >= r, y2 >= r, x2 < w - r, y2 < h - r, source[y2 * w + x2] { from[i] = SIMD2(Int32(x2), Int32(y2)) } else {
                    // No match below: the square straight across, or any.
                    s ^= s << 13; s ^= s >> 7; s ^= s << 17
                    from[i] = sources[Int(s % UInt64(sources.count))]
                }
            } }
            measure()
        }

        /// How badly a square fits after the best change of its colour.
        private func distance(_ t: Int, _ s: Int, _ best: Float) -> (Float, SIMD4<Float>) {
            var one = SIMD4<Float>.zero, two = SIMD4<Float>.zero, seen: Float = 0, mean = SIMD4<Float>.zero
            for dy in -r...r {
                let a = color + t + dy * w - r, b = color + s + dy * w - r, f = pull + t + dy * w - r
                for x in 0...2 * r { let p = a[x], q = b[x]; var d = p - q; d.w = 0; let e = d * p.w; one += e; two += e * d; seen += p.w; mean += q * f[x] }
                // Whatever the rest is like, it can't get better than this.
                if dy == -1 || dy == 1, (two - one * one / seen).sum() >= best { return (.infinity, .zero) }
            }
            mean.w = 0
            let all = trust[t] * (1 + Inpaint.price), follow = pulls[t], off = wish[t] - mean
            let most = Inpaint.shift * ease[t], c = ((one + off) / (all + follow)).clamped(lowerBound: SIMD4(repeating: -most), upperBound: SIMD4(repeating: most))
            var cost = two - c * (2 * one - c * all)
            if follow > 0 { let rest = off / follow - c; cost += rest * rest * follow }
            return (max(cost.sum(), 0) + (odd?[s] ?? 0), c)
        }
        private func measure() {
            bands { ys, _ in for y in ys { for x in r..<self.w - r where self.target[y * self.w + x] {
                let i = y * self.w + x, f = self.from[i]
                (self.cost[i], self.change[i]) = self.distance(i, Int(f.y) * self.w + Int(f.x), .infinity)
            } } }
        }
        private func bands(_ work: @Sendable (Range<Int>, Int) -> Void) {
            let n = min(max(rows.count / 12, 1), ProcessInfo.processInfo.activeProcessorCount), rows = rows
            DispatchQueue.concurrentPerform(iterations: n) { b in work(rows.lowerBound + rows.count * b / n..<rows.lowerBound + rows.count * (b + 1) / n, b) }
        }

        func search(_ seed: UInt64) {
            measure()
            for pass in 0..<2 {
                let step = pass == 0 ? 1 : -1
                bands { ys, band in
                    let w = self.w, h = self.h, from = self.from, cost = self.cost, change = self.change, target = self.target, source = self.source
                    var s = seed &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(band + 1) &* 0xBF58_476D_1CE4_E5B9 ^ UInt64(pass) | 1
                    func random(_ n: Int) -> Int { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Int(s % UInt64(max(n, 1))) }
                    for y in pass == 0 ? stride(from: ys.lowerBound, to: ys.upperBound, by: 1) : stride(from: ys.upperBound - 1, to: ys.lowerBound - 1, by: -1) {
                        for x in pass == 0 ? stride(from: r, to: w - r, by: 1) : stride(from: w - r - 1, to: r - 1, by: -1) {
                            let i = y * w + x
                            guard target[i] else { continue }
                            var best = cost[i], at = from[i], to = change[i]
                            func look(_ sx: Int, _ sy: Int) {
                                guard sx >= r, sy >= r, sx < w - r, sy < h - r, source[sy * w + sx] else { return }
                                let (d, c) = self.distance(i, sy * w + sx, best)
                                if d < best { best = d; to = c; at = SIMD2(Int32(sx), Int32(sy)) }
                            }
                            // What the neighbours found, moved along by one.
                            if x - step >= r, x - step < w - r, target[i - step] { look(Int(from[i - step].x) + step, Int(from[i - step].y)) }
                            if ys.contains(y - step), target[i - step * w] { look(Int(from[i - step * w].x), Int(from[i - step * w].y) + step) }
                            var reach = max(w, h)
                            while reach >= 1 { look(Int(at.x) + random(reach * 2 + 1) - reach, Int(at.y) + random(reach * 2 + 1) - reach); reach /= 2 }
                            cost[i] = best; change[i] = to; from[i] = at
                        }
                    }
                }
            }
        }

        /// Every square that covers a hole pixel suggests a colour. Good matches count more.
        func vote() {
            var seen: [Float] = []
            for y in stride(from: rows.lowerBound, to: rows.upperBound, by: 3) { for x in stride(from: r, to: w - r, by: 3) where target[y * w + x] && cost[y * w + x].isFinite { seen.append(cost[y * w + x]) } }
            guard !seen.isEmpty else { return }
            seen.sort()
            let spread = max(seen[seen.count * 3 / 4], 1), w = w, h = h
            let me = self
            DispatchQueue.concurrentPerform(iterations: h) { y in
                for x in 0..<w where me.hole[y * w + x] {
                    var sum = SIMD4<Float>.zero, all: Float = 0
                    for cy in max(y - r, r)...max(min(y + r, h - 1 - r), max(y - r, r)) { for cx in max(x - r, r)...max(min(x + r, w - 1 - r), max(x - r, r)) {
                        let q = cy * w + cx
                        guard me.target[q], abs(cx - x) <= r, abs(cy - y) <= r else { continue }
                        let f = me.from[q], k = exp(-me.cost[q] / spread * 1.5) * me.color[q].w + 1e-6
                        sum += (me.color[(Int(f.y) + y - cy) * w + Int(f.x) + x - cx] + me.change[q]) * k; all += k
                    } }
                    let i = y * w + x, t = me.color[i].w
                    var c = all > 0 ? sum / all : me.color[i]
                    c.w = t; me.next[i] = c
                }
            }
            for i in 0..<w * h where hole[i] { color[i] = next[i] }
        }
    }
}
