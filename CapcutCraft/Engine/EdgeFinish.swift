import CoreGraphics
import Foundation

/// Vision looks for a subject on a grid of 512 by 512 cells, so in a large photo its outline has steps several pixels wide. Here the photo itself
/// decides where the outline runs, and the old background's colour is taken out of the pixels along it.
nonisolated enum EdgeFinish {
    /// Only tiles with an edge in them are worked on, which is a small part of a photo.
    private static let side = 128
    private static let grid = 512.0

    /// The mask (white is the subject) with its edge laid along the edges of the photo.
    static func mask(_ mask: CGImage, photo: CGImage) -> CGImage? {
        let w = photo.width, h = photo.height
        guard w > 8, h > 8, let I = Pixels(photo), let m = Pixels(mask, w, h) else { return nil }
        let cell = Double(max(w, h)) / grid, r = max(Int((cell * 2).rounded()), 2), margin = Int((cell * 7).rounded(.up)) + 4
        guard let out = Pixels(w, h, channels: 1) else { return nil }
        memcpy(out.at, m.at, m.row * h)
        tiles(w, h) { x0, y0, x1, y1 in
            let box = Box(x0, y0, x1, y1, margin, w, h)
            guard box.varies(m) else { return }
            var raw = [Float](repeating: 0, count: box.count), color = [SIMD4<Float>](repeating: .zero, count: box.count)
            box.each { i, x, y in raw[i] = Float(m[x, y]) / 255; color[i] = I.color(x, y) }
            let line = guided(color, blur(raw, box, cell * 0.8), box, r), near = blur(raw, box, cell * 2.2)
            for y in y0..<y1 { for x in x0..<x1 {
                let i = box.index(x, y), k = min(max(1 - abs(near[i] - 0.5) * 2.02, 0) * 8, 1)
                // Away from the edge the first mask is right, and colours alone would tear holes into it.
                guard k > 0 else { continue }
                let v = min(max((line[i] - 0.5) * 1.35 + 0.5, 0), 1)
                out[x, y] = UInt8((min(max(raw[i] + (v - raw[i]) * k, 0), 1) * 255).rounded())
            } }
        }
        return out.image
    }

    /// The subject's own colour for the half covered pixels along the edge of the mask, and nothing elsewhere. Laid over the photo before it is
    /// cut out, no rim of the old background shows on a new one.
    static func rim(_ mask: CGImage, photo: CGImage) -> CGImage? {
        let w = photo.width, h = photo.height
        guard let I = Pixels(photo), let m = Pixels(mask, w, h), let out = Pixels(w, h, channels: 4) else { return nil }
        let wide = max(Int((Double(max(w, h)) / grid * 6).rounded()), 8), margin = wide + 5
        tiles(w, h) { x0, y0, x1, y1 in
            var soft = false
            for y in y0..<y1 where !soft { for x in x0..<x1 where m[x, y] > 0 && m[x, y] < 255 { soft = true; break } }
            guard soft else { return }
            let box = Box(x0, y0, x1, y1, margin, w, h)
            var alpha = [Float](repeating: 0, count: box.count), color = [SIMD4<Float>](repeating: .zero, count: box.count)
            box.each { i, x, y in alpha[i] = Float(m[x, y]) / 255; color[i] = I.color(x, y) }
            let own = ownColor(color, alpha, box, [wide, 3])
            for y in y0..<y1 { for x in x0..<x1 where m[x, y] > 0 && m[x, y] < 255 { out.set(x, y, own[box.index(x, y)], 1) } }
        }
        return out.image
    }

    // MARK: The work on one tile

    /// He's guided filter: near an edge the mask becomes a straight function of the photo's colours, so it changes where they change.
    private static func guided(_ c: [SIMD4<Float>], _ p: [Float], _ box: Box, _ r: Int) -> [Float] {
        let n = c.count, eps: Float = 1e-4
        var a = c, b = c, d = c, e = c
        for i in 0..<n {
            let v = c[i], q = p[i]
            a[i] = SIMD4(v.x, v.y, v.z, q)
            b[i] = SIMD4(v.x * v.x, v.x * v.y, v.x * v.z, v.y * v.y)
            d[i] = SIMD4(v.y * v.z, v.z * v.z, 0, 0)
            e[i] = SIMD4(v.x * q, v.y * q, v.z * q, 0)
        }
        a = average(a, box, r); b = average(b, box, r); d = average(d, box, r); e = average(e, box, r)
        for i in 0..<n {
            let u = a[i]
            let xx = b[i].x - u.x * u.x + eps, xy = b[i].y - u.x * u.y, xz = b[i].z - u.x * u.z, yy = b[i].w - u.y * u.y + eps, yz = d[i].x - u.y * u.z, zz = d[i].y - u.z * u.z + eps
            let px = e[i].x - u.x * u.w, py = e[i].y - u.y * u.w, pz = e[i].z - u.z * u.w
            let xa = yy * zz - yz * yz, ya = yz * xz - xy * zz, za = xy * yz - yy * xz, yb = xx * zz - xz * xz, zb = xz * xy - xx * yz, zc = xx * yy - xy * xy
            let det = xx * xa + xy * ya + xz * za
            let kx = (xa * px + ya * py + za * pz) / det, ky = (ya * px + yb * py + zb * pz) / det, kz = (za * px + zb * py + zc * pz) / det
            a[i] = SIMD4(kx, ky, kz, u.w - kx * u.x - ky * u.y - kz * u.z)
        }
        a = average(a, box, r)
        var out = p
        for i in 0..<n { let k = a[i], v = c[i]; out[i] = min(max(k.x * v.x + k.y * v.y + k.z * v.z + k.w, 0), 1) }
        return out
    }

    /// The subject's colour where it is mixed with the background (Forte's estimate, first from far around and then from close by).
    private static func ownColor(_ c: [SIMD4<Float>], _ alpha: [Float], _ box: Box, _ radii: [Int]) -> [SIMD4<Float>] {
        var front = c, back = c
        for r in radii {
            var f = c, b = c
            for i in 0..<c.count {
                let k = alpha[i]
                f[i] = front[i] * k; f[i].w = k
                b[i] = back[i] * (1 - k); b[i].w = 1 - k
            }
            f = average(f, box, r); b = average(b, box, r)
            for i in 0..<c.count {
                let k = alpha[i], here = f[i] / max(f[i].w, 1e-4), behind = b[i] / max(b[i].w, 1e-4)
                front[i] = (here + (c[i] - here * k - behind * (1 - k)) * k).clamped(lowerBound: .zero, upperBound: .one)
                back[i] = behind
            }
        }
        return front
    }

    /// Three averages in a row are as good as a Gaussian.
    private static func blur(_ v: [Float], _ box: Box, _ sigma: Double) -> [Float] {
        let r = max(Int((((4 * sigma * sigma + 1).squareRoot() - 1) / 2).rounded()), 1)
        var a = v.map { SIMD4<Float>($0, 0, 0, 0) }
        for _ in 0..<3 { a = average(a, box, r) }
        return a.map(\.x)
    }

    /// The mean over a square, from running sums. At the borders the square gets smaller.
    private static func average(_ v: [SIMD4<Float>], _ box: Box, _ r: Int) -> [SIMD4<Float>] {
        let w = box.w, h = box.h
        var across = v, out = v
        v.withUnsafeBufferPointer { v in across.withUnsafeMutableBufferPointer { across in out.withUnsafeMutableBufferPointer { out in
            for y in 0..<h {
                let o = y * w
                var s = SIMD4<Float>.zero, n: Float = 0
                for x in 0..<min(r, w) { s += v[o + x]; n += 1 }
                for x in 0..<w {
                    if x + r < w { s += v[o + x + r]; n += 1 }
                    if x > r { s -= v[o + x - r - 1]; n -= 1 }
                    across[o + x] = s / n
                }
            }
            // Whole rows at a time are kinder to the memory than single columns.
            var sums = [SIMD4<Float>](repeating: .zero, count: w), n: Float = 0
            for y in 0..<min(r, h) { for x in 0..<w { sums[x] += across[y * w + x] }; n += 1 }
            for y in 0..<h {
                if y + r < h { for x in 0..<w { sums[x] += across[(y + r) * w + x] }; n += 1 }
                if y > r { for x in 0..<w { sums[x] -= across[(y - r - 1) * w + x] }; n -= 1 }
                for x in 0..<w { out[y * w + x] = sums[x] / n }
            }
        } } }
        return out
    }

    // MARK: Pixels

    private static func tiles(_ w: Int, _ h: Int, _ work: @Sendable (Int, Int, Int, Int) -> Void) {
        let across = (w + side - 1) / side, down = (h + side - 1) / side
        DispatchQueue.concurrentPerform(iterations: across * down) { n in
            let x = n % across * side, y = n / across * side
            work(x, y, min(x + side, w), min(y + side, h))
        }
    }

    /// A tile with what lies around it.
    private struct Box {
        let x: Int, y: Int, w: Int, h: Int
        var count: Int { w * h }
        init(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, _ margin: Int, _ width: Int, _ height: Int) {
            x = max(x0 - margin, 0); y = max(y0 - margin, 0)
            w = min(x1 + margin, width) - x; h = min(y1 + margin, height) - y
        }
        func index(_ px: Int, _ py: Int) -> Int { (py - y) * w + px - x }
        func each(_ f: (Int, Int, Int) -> Void) { var i = 0; for py in y..<y + h { for px in x..<x + w { f(i, px, py); i += 1 } } }
        func varies(_ m: Pixels) -> Bool {
            var low: UInt8 = 255, high: UInt8 = 0
            for py in y..<y + h { for px in x..<x + w { let v = m[px, py]; low = min(low, v); high = max(high, v) } }
            return high - low > 8
        }
    }

    /// Eight bits a channel, one channel for masks and four for photos.
    private final class Pixels: @unchecked Sendable {
        let at: UnsafeMutablePointer<UInt8>, row: Int
        private let context: CGContext, channels: Int

        init?(_ w: Int, _ h: Int, channels: Int) {
            guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: channels == 1 ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: channels == 1 ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue), let d = c.data else { return nil }
            context = c; self.channels = channels; row = c.bytesPerRow
            at = d.assumingMemoryBound(to: UInt8.self)
        }
        convenience init?(_ photo: CGImage) {
            self.init(photo.width, photo.height, channels: 4)
            context.draw(photo, in: CGRect(x: 0, y: 0, width: photo.width, height: photo.height))
        }
        convenience init?(_ mask: CGImage, _ w: Int, _ h: Int) {
            self.init(w, h, channels: 1)
            context.interpolationQuality = .high
            context.draw(mask, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        subscript(x: Int, y: Int) -> UInt8 {
            get { at[y * row + x] }
            set { at[y * row + x] = newValue }
        }
        func color(_ x: Int, _ y: Int) -> SIMD4<Float> {
            let p = at + y * row + x * 4
            return SIMD4(Float(p[0]), Float(p[1]), Float(p[2]), 0) / 255
        }
        func set(_ x: Int, _ y: Int, _ c: SIMD4<Float>, _ a: Float) {
            let p = at + y * row + x * 4, v = c * a * 255
            p[0] = UInt8(v.x.rounded()); p[1] = UInt8(v.y.rounded()); p[2] = UInt8(v.z.rounded()); p[3] = UInt8((a * 255).rounded())
        }
        var image: CGImage? { context.makeImage() }
    }
}
