import CoreGraphics
import CoreImage
import Foundation

nonisolated extension CIImage {
    func apply(_ name: String, _ params: [String: Any] = [:]) -> CIImage {
        applyingFilter(name, parameters: params)
    }
    /// Runs a filter that reads outside its input, then restores the original bounds.
    func bounded(_ name: String, _ params: [String: Any] = [:]) -> CIImage {
        clampedToExtent().applyingFilter(name, parameters: params).cropped(to: extent)
    }
    func opacity(_ a: Double) -> CIImage {
        a >= 0.999 ? self : apply("CIColorMatrix", ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: a)])
    }
    func moved(_ x: Double, _ y: Double) -> CIImage { transformed(by: .init(translationX: x, y: y)) }
    /// Scales and rotates about a point.
    func turned(scale: Double = 1, sx: Double = 1, sy: Double = 1, degrees: Double = 0, about c: CGPoint) -> CIImage {
        transformed(by: CGAffineTransform(translationX: c.x, y: c.y)
            .rotated(by: degrees * .pi / 180).scaledBy(x: scale * sx, y: scale * sy).translatedBy(x: -c.x, y: -c.y))
    }
    func mixed(with other: CIImage, _ amount: Double) -> CIImage {
        // Dissolve goes from self to other as time runs 0 to 1.
        amount <= 0.001 ? self : apply("CIDissolveTransition", ["inputTargetImage": other, "inputTime": min(amount, 1)])
    }
}

nonisolated extension CGRect {
    var mid: CGPoint { CGPoint(x: midX, y: midY) }
}

nonisolated extension RGBA {
    var ci: CIColor { CIColor(red: r, green: g, blue: b, alpha: a) }
    var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    func image(_ rect: CGRect) -> CIImage { CIImage(color: ci).cropped(to: rect) }
}

/// A colour grade described by numbers and baked into one lookup table, so any look costs one GPU pass.
nonisolated struct Look: Sendable {
    var name: String
    var group: String
    var warmth = 0.0, tint = 0.0, saturation = 1.0, contrast = 1.0, lift = 0.0, fade = 0.0
    var shadow: (Double, Double, Double) = (0, 0, 0)
    var light: (Double, Double, Double) = (0, 0, 0)

    static let all: [Look] = [
        Look(name: "Clean", group: "Natural", saturation: 1.08, contrast: 1.06, lift: 0.02),
        Look(name: "Daylight", group: "Natural", warmth: 0.04, saturation: 1.1, lift: 0.04),
        Look(name: "Linen", group: "Natural", warmth: 0.05, saturation: 0.82, contrast: 0.94, lift: 0.04, fade: 0.05),
        Look(name: "Crisp", group: "Natural", warmth: -0.02, saturation: 1.12, contrast: 1.18),
        Look(name: "Skin soft", group: "Portrait", warmth: 0.05, tint: 0.02, saturation: 0.95, contrast: 0.95, lift: 0.05),
        Look(name: "Peach", group: "Portrait", warmth: 0.07, tint: 0.04, saturation: 1.02, contrast: 0.97, lift: 0.03, light: (0.03, 0.01, 0)),
        Look(name: "Porcelain", group: "Portrait", warmth: -0.03, saturation: 0.85, contrast: 0.96, lift: 0.07),
        Look(name: "Teal & ember", group: "Cinema", saturation: 1.08, contrast: 1.14, shadow: (-0.05, 0.02, 0.07), light: (0.07, 0.02, -0.05)),
        Look(name: "Blockbuster", group: "Cinema", saturation: 0.92, contrast: 1.25, lift: -0.02, shadow: (-0.03, 0.01, 0.05), light: (0.05, 0.02, -0.03)),
        Look(name: "Night drive", group: "Cinema", warmth: -0.08, saturation: 0.95, contrast: 1.2, lift: -0.04, shadow: (0, 0.01, 0.08)),
        Look(name: "Desert", group: "Cinema", warmth: 0.12, saturation: 0.9, contrast: 1.12, shadow: (0.03, 0.01, -0.02)),
        Look(name: "Forest", group: "Cinema", tint: -0.05, saturation: 0.85, contrast: 1.08, shadow: (-0.02, 0.03, 0), light: (0.02, 0.02, -0.03)),
        Look(name: "Faded 70s", group: "Film", warmth: 0.09, saturation: 0.78, contrast: 0.9, fade: 0.12, light: (0.03, 0.01, -0.04)),
        Look(name: "Instant", group: "Film", warmth: 0.03, saturation: 0.88, contrast: 1.02, fade: 0.09, shadow: (0, 0.03, 0.05), light: (0.04, 0.03, -0.02)),
        Look(name: "Slide film", group: "Film", saturation: 1.32, contrast: 1.2, shadow: (0, 0, 0.02)),
        Look(name: "Bleach", group: "Film", saturation: 0.45, contrast: 1.35),
        Look(name: "Cross process", group: "Film", saturation: 1.15, contrast: 1.15, shadow: (-0.03, 0, 0.1), light: (0.05, 0.06, -0.08)),
        Look(name: "Cyberpunk", group: "Style", saturation: 1.25, contrast: 1.15, shadow: (0.04, -0.03, 0.12), light: (0.06, -0.03, 0.05)),
        Look(name: "Bubblegum", group: "Style", tint: 0.08, saturation: 1.15, contrast: 0.95, lift: 0.05, light: (0.04, 0, 0.04)),
        Look(name: "Lagoon", group: "Style", warmth: -0.1, saturation: 1.15, shadow: (-0.02, 0.03, 0.05)),
        Look(name: "Golden hour", group: "Style", warmth: 0.14, saturation: 1.12, contrast: 1.04, lift: 0.02, light: (0.05, 0.02, -0.03)),
        Look(name: "Mono", group: "Mono", saturation: 0),
        Look(name: "Noir", group: "Mono", saturation: 0, contrast: 1.45, lift: -0.03),
        Look(name: "Silver", group: "Mono", saturation: 0, contrast: 0.88, lift: 0.05, fade: 0.07),
        Look(name: "Sepia", group: "Mono", saturation: 0, contrast: 1.02, shadow: (0.05, 0.02, -0.02), light: (0.06, 0.02, -0.07)),
    ]
    static let byName = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })

    func map(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        var c = [r + warmth + tint * 0.5, g - tint, b - warmth + tint * 0.5]
        let y = 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
        let dark = (1 - y) * (1 - y), bright = y * y
        let s = [shadow.0, shadow.1, shadow.2], l = [light.0, light.1, light.2]
        for i in 0..<3 {
            var v = y + (c[i] - y) * saturation
            v = (v - 0.5) * contrast + 0.5 + lift + s[i] * dark + l[i] * bright
            c[i] = min(max(fade + v * (1 - fade), 0), 1)
        }
        return (c[0], c[1], c[2])
    }
}

nonisolated final class Box<T>: NSObject { let value: T; init(_ v: T) { value = v } }

nonisolated enum ColorEngine {
    nonisolated(unsafe) private static let cubes: NSCache<NSString, NSData> = {
        let c = NSCache<NSString, NSData>()
        c.countLimit = 64
        return c
    }()

    static func cube(_ key: String, size n: Int = 24, _ f: (Double, Double, Double) -> (Double, Double, Double, Double)) -> [String: Any] {
        if let d = cubes.object(forKey: key as NSString) { return ["inputCubeDimension": n, "inputCubeData": d] }
        var v = [Float](repeating: 0, count: n * n * n * 4), i = 0
        let m = Double(n - 1)
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let o = f(Double(r) / m, Double(g) / m, Double(b) / m)
            v[i] = Float(o.0 * o.3); v[i + 1] = Float(o.1 * o.3); v[i + 2] = Float(o.2 * o.3); v[i + 3] = Float(o.3)
            i += 4
        } } }
        let data = v.withUnsafeBytes { NSData(bytes: $0.baseAddress!, length: $0.count) }
        cubes.setObject(data, forKey: key as NSString)
        return ["inputCubeDimension": n, "inputCubeData": data]
    }

    static func look(_ image: CIImage, _ name: String?, _ amount: Double) -> CIImage {
        guard let name, let look = Look.byName[name], amount > 0.01 else { return image }
        let graded = image.apply("CIColorCube", cube("look:" + name) {
            let c = look.map($0, $1, $2)
            return (c.0, c.1, c.2, 1)
        })
        return amount >= 0.995 ? graded : image.mixed(with: graded, amount)
    }

    static func adjust(_ input: CIImage, _ a: Adjustments, time: Double) -> CIImage {
        guard !a.isIdentity else { return input }
        var i = input
        let e = input.extent
        if a[.exposure] != 0 { i = i.apply("CIExposureAdjust", ["inputEV": a[.exposure] * 1.6]) }
        if a[.temperature] != 0 || a[.tint] != 0 {
            i = i.apply("CITemperatureAndTint", [
                "inputNeutral": CIVector(x: 6500 + a[.temperature] * 2600, y: a[.tint] * 70),
                "inputTargetNeutral": CIVector(x: 6500, y: 0)])
        }
        if a[.brightness] != 0 || a[.contrast] != 0 || a[.saturation] != 0 {
            i = i.apply("CIColorControls", ["inputBrightness": a[.brightness] * 0.28,
                                            "inputContrast": 1 + a[.contrast] * 0.5,
                                            "inputSaturation": 1 + a[.saturation]])
        }
        if a[.vibrance] != 0 { i = i.apply("CIVibrance", ["inputAmount": a[.vibrance]]) }
        if a[.hue] != 0 { i = i.apply("CIHueAdjust", ["inputAngle": a[.hue] * .pi]) }
        if a[.highlights] != 0 || a[.shadows] != 0 {
            i = i.apply("CIToneCurve", ["inputPoint0": CIVector(x: 0, y: 0),
                                        "inputPoint1": CIVector(x: 0.25, y: 0.25 + a[.shadows] * 0.13),
                                        "inputPoint2": CIVector(x: 0.5, y: 0.5),
                                        "inputPoint3": CIVector(x: 0.75, y: 0.75 + a[.highlights] * 0.13),
                                        "inputPoint4": CIVector(x: 1, y: 1)])
        }
        if a.hasCurve {
            var p: [String: Any] = [:]
            for k in 0..<5 { p["inputPoint\(k)"] = CIVector(x: Double(k) * 0.25, y: a.curve[k]) }
            i = i.apply("CIToneCurve", p)
        }
        if a.hasHSL { i = i.apply("CIColorCube", hslCube(a.hsl)) }
        if a[.fade] > 0 {
            let f = a[.fade] * 0.25
            i = i.apply("CIColorMatrix", ["inputRVector": CIVector(x: 1 - f, y: 0, z: 0, w: 0),
                                          "inputGVector": CIVector(x: 0, y: 1 - f, z: 0, w: 0),
                                          "inputBVector": CIVector(x: 0, y: 0, z: 1 - f, w: 0),
                                          "inputBiasVector": CIVector(x: f, y: f, z: f, w: 0)])
        }
        let side = min(e.width, e.height)
        if a[.clarity] != 0 {
            i = i.bounded("CIUnsharpMask", ["inputRadius": side * 0.03, "inputIntensity": a[.clarity] * 0.7])
        }
        if a[.sharpen] > 0 { i = i.bounded("CISharpenLuminance", ["inputSharpness": a[.sharpen] * 1.6]) }
        if a[.vignette] > 0 { i = vignette(i, a[.vignette]) }
        if a[.grain] > 0 { i = grain(i, a[.grain], time) }
        return i.cropped(to: e)
    }

    static func vignette(_ i: CIImage, _ amount: Double) -> CIImage {
        i.apply("CIVignetteEffect", ["inputCenter": CIVector(cgPoint: i.extent.mid),
                                     "inputRadius": max(i.extent.width, i.extent.height) * 0.62,
                                     "inputIntensity": amount, "inputFalloff": 0.45])
    }

    static func grain(_ i: CIImage, _ amount: Double, _ time: Double) -> CIImage {
        let seed = (time * 24).rounded(.down)
        let k = amount * 0.35
        let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!
            .moved(-(seed * 137).truncatingRemainder(dividingBy: 4000), -(seed * 71).truncatingRemainder(dividingBy: 4000))
            .apply("CIColorMatrix", ["inputRVector": CIVector(x: k, y: 0, z: 0, w: 0),
                                     "inputGVector": CIVector(x: k, y: 0, z: 0, w: 0),
                                     "inputBVector": CIVector(x: k, y: 0, z: 0, w: 0),
                                     "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                                     "inputBiasVector": CIVector(x: 0.5 - k / 2, y: 0.5 - k / 2, z: 0.5 - k / 2, w: 1)])
            .cropped(to: i.extent)
        return noise.apply("CIOverlayBlendMode", ["inputBackgroundImage": i])
    }

    static let hslCenters: [Double] = [0, 30, 58, 120, 180, 225, 275, 320]

    private static func hslCube(_ shifts: [HSLShift]) -> [String: Any] {
        cube("hsl:\(shifts.map { "\($0.hue),\($0.saturation),\($0.lightness)" })") { r, g, b in
            var (h, s, v) = hsv(r, g, b)
            var dh = 0.0, ds = 0.0, dl = 0.0
            for (k, c) in hslCenters.enumerated() {
                let d = abs((h - c + 540).truncatingRemainder(dividingBy: 360) - 180)
                let w = max(0, 1 - d / 38) * min(1, s * 3)
                dh += shifts[k].hue * w; ds += shifts[k].saturation * w; dl += shifts[k].lightness * w
            }
            h = (h + dh * 30 + 360).truncatingRemainder(dividingBy: 360)
            s = min(max(s * (1 + ds), 0), 1)
            v = min(max(v * (1 + dl * 0.5), 0), 1)
            let c = rgb(h, s, v)
            return (c.0, c.1, c.2, 1)
        }
    }

    static func hsv(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        guard d > 0.00001 else { return (0, 0, mx) }
        var h = mx == r ? (g - b) / d : mx == g ? 2 + (b - r) / d : 4 + (r - g) / d
        h *= 60
        return (h < 0 ? h + 360 : h, d / mx, mx)
    }

    static func rgb(_ h: Double, _ s: Double, _ v: Double) -> (Double, Double, Double) {
        func f(_ n: Double) -> Double {
            let k = (n + h / 60).truncatingRemainder(dividingBy: 6)
            return v - v * s * max(0, min(k, 4 - k, 1))
        }
        return (f(5), f(3), f(1))
    }

    static func chroma(_ i: CIImage, _ key: ChromaKey) -> CIImage {
        func cbcr(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double) {
            (-0.169 * r - 0.331 * g + 0.5 * b, 0.5 * r - 0.419 * g - 0.081 * b)
        }
        let k = cbcr(key.color.r, key.color.g, key.color.b)
        let len = max(hypot(k.0, k.1), 0.001)
        return i.apply("CIColorCube", cube("key:\(key)", size: 40) { r, g, b in
            let c = cbcr(r, g, b)
            let d = hypot(c.0 - k.0, c.1 - k.1)
            let lo = key.strength * 0.7, hi = lo + max(key.softness * 0.5, 0.01)
            let x = min(max((d - lo) / (hi - lo), 0), 1)
            // Pull the remaining key tint out of edges.
            let along = max(0, (c.0 * k.0 + c.1 * k.1) / len) * (1 - x * 0.5)
            let cb = c.0 - along * k.0 / len, cr = c.1 - along * k.1 / len
            let y = 0.299 * r + 0.587 * g + 0.114 * b
            func cl(_ v: Double) -> Double { min(max(v, 0), 1) }
            return (cl(y + 1.402 * cr), cl(y - 0.344 * cb - 0.714 * cr), cl(y + 1.772 * cb), x * x * (3 - 2 * x))
        })
    }
}
