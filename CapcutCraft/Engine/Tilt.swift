import CoreGraphics
import Foundation

/// How far a picture leans, judged by the long lines in it that should be level or upright: a horizon, a table, a wall, a door.
nonisolated enum Tilt {
    /// Degrees clockwise. Nil when nothing in the picture says what is level.
    static func measure(_ image: CGImage, most: Double = 20) -> Double? { look(image, most: most).flatMap { $0.sure ? $0.angle : nil } }

    /// `clear`: the length of the lines that agree, as a part of the picture's size. `lead`: how much they stand out from the next best answer.
    static func look(_ image: CGImage, most: Double) -> (angle: Double, clear: Double, lead: Double, sure: Bool)? {
        let k = min(1, 512 / Double(max(image.width, image.height))), w = max(Int(Double(image.width) * k), 24), h = max(Int(Double(image.height) * k), 24)
        var bytes = [UInt8](repeating: 0, count: w * h)
        let drawn = bytes.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        // Water, rock and cloth are full of short edges. Softened a little, they fade while long lines stay.
        var px = bytes.map(Float.init), t = px
        for _ in 0..<2 {
            for y in 0..<h { for x in 1..<w - 1 { let i = y * w + x; t[i] = (px[i - 1] + 2 * px[i] + px[i + 1]) / 4 } }
            for y in 1..<h - 1 { for x in 0..<w { let i = y * w + x; px[i] = (t[i - w] + 2 * t[i] + t[i + w]) / 4 } }
        }

        // Where brightness changes, how much, and which way. Rows run downwards.
        var strength = [Float](repeating: 0, count: w * h), turn = strength
        for y in 3..<h - 3 { for x in 3..<w - 3 {
            let i = y * w + x
            let a = px[i - w + 1] + 2 * px[i + 1] + px[i + w + 1] - px[i - w - 1] - 2 * px[i - 1] - px[i + w - 1]
            let b = px[i + w - 1] + 2 * px[i + w] + px[i + w + 1] - px[i - w - 1] - 2 * px[i - w] - px[i - w + 1]
            strength[i] = hypot(a, b)
            turn[i] = atan2(b, a) * 180 / .pi
        } }
        // Faint lines count as well as strong ones when they are all there is, as at sea on a hazy day.
        let sorted = stride(from: 0, to: strength.count, by: 7).map { strength[$0] }.sorted(), least = max(sorted[sorted.count * 4 / 5], 6)

        // Edges sorted by the lean their own direction gives them. Only the crest of an edge counts, so thick ones don't count double.
        let step = 0.5, reach = most + 6, slots = Int(reach / step) * 2 + 1
        struct Edge { var x, y: Float }
        var level = [[Edge]](repeating: [], count: slots), upright = level
        let cx = Float(w) / 2, cy = Float(h) / 2
        for y in 3..<h - 3 { for x in 3..<w - 3 {
            let i = y * w + x, m = strength[i]
            guard m > least else { continue }
            let d = turn[i], flat = abs(abs(d) - 90) < 45
            if flat { guard m >= strength[i - w], m > strength[i + w] else { continue } } else { guard m >= strength[i - 1], m > strength[i + 1] else { continue } }
            // Lean of the line that runs along this edge: across the direction of change.
            var lean = Double(flat ? (d > 0 ? d - 90 : d + 90) : (d > 90 ? d - 180 : d < -90 ? d + 180 : d))
            if lean > 90 { lean -= 180 } else if lean < -90 { lean += 180 }
            let s = Int(((lean + reach) / step).rounded())
            guard s >= 0, s < slots else { continue }
            if flat { level[s].append(Edge(x: Float(x) - cx, y: Float(y) - cy)) } else { upright[s].append(Edge(x: Float(x) - cx, y: Float(y) - cy)) }
        } }

        // Seen along the right angle, a long line falls together into one place.
        let half = Int(hypot(Double(w), Double(h)) / 2) + 2
        var bins = [Float](repeating: 0, count: half * 2 + 3)
        func score(_ edges: [[Edge]], _ degrees: Double, _ standing: Bool) -> Double {
            let s = Float(sin(degrees * .pi / 180)), c = Float(cos(degrees * .pi / 180)), middle = Int(((degrees + reach) / step).rounded()), near = Int(4 / step)
            for i in bins.indices { bins[i] = 0 }
            for a in max(middle - near, 0)...min(middle + near, slots - 1) { for e in edges[a] {
                let r = (standing ? e.x * c + e.y * s : e.y * c - e.x * s) + Float(half), f = Int(r), t = r - Float(f)
                bins[f] += 1 - t; bins[f + 1] += t
            } }
            // What stands out from its surroundings, so an even spread of short edges counts for nothing.
            var around: Float = 0, sum: Float = 0
            let r = 9
            for i in 0..<min(r, bins.count) { around += bins[i] }
            for i in bins.indices {
                if i + r < bins.count { around += bins[i + r] }
                if i - r - 1 >= 0 { around -= bins[i - r - 1] }
                let v = bins[i] - around / Float(2 * r + 1) * 1.6
                if v > 0 { sum += v * v }
            }
            let size = Double(standing ? h : w)
            return Double(sum) / (size * size)
        }
        let count = Int(most / step), angles = (-count...count).map { Double($0) * step }
        // People hold a camera nearly level, so a small lean is likelier than a large one.
        let total = angles.map { a in (score(level, a, false) + score(upright, a, true)) * exp(-pow(a / 22, 2)) }
        guard let top = total.indices.max(by: { total[$0] < total[$1] }), total[top] > 0 else { return nil }
        let other = total.indices.filter { abs(angles[$0] - angles[top]) > 3 }.map { total[$0] }.max() ?? 0
        var best = (angles[top], 0.0)
        for n in -10...10 { let a = angles[top] + Double(n) * 0.05, s = score(level, a, false) + score(upright, a, true); if s > best.1 { best = (a, s) } }
        let clear = total[top].squareRoot(), lead = total[top] / max(other, 1e-9)
        // The more it would turn the picture, the surer it has to be.
        return (best.0, clear, lead, clear > 0.16 + abs(best.0) * 0.003 && lead > 1.5 + abs(best.0) / 6)
    }
}
