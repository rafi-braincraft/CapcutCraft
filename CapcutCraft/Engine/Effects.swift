import CoreGraphics
import CoreImage
import Foundation

nonisolated enum Effects {
    static let groups: [(String, [String])] = [
        ("Motion", ["Shake", "Zoom pulse", "Strobe", "Zoom blur", "Motion blur", "Spin blur", "Swing"]),
        ("Glitch", ["Glitch", "RGB split", "VHS", "Scan lines", "Slices"]),
        ("Light", ["Bloom", "Dreamy", "Light leak", "Flash", "Spotlight", "Halation"]),
        ("Film", ["Film grain", "Old film", "Letterbox", "Vignette", "Frame jitter"]),
        ("Lens", ["Fisheye", "Swirl", "Kaleidoscope", "Mirror", "Quad", "Blur", "Tilt shift"]),
        ("Art", ["Comic", "Neon edges", "Pixelate", "Dots", "Crystal", "Posterize", "Invert", "Thermal", "Night vision", "Sketch"]),
    ]

    /// Repeatable noise in -1...1.
    static func noise(_ n: Double) -> Double {
        let s = sin(n * 127.1 + 311.7) * 43758.5453
        return (s - s.rounded(.down)) * 2 - 1
    }

    static func channel(_ i: CIImage, r: Double, g: Double, b: Double) -> CIImage {
        i.apply("CIColorMatrix", ["inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
                                  "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
                                  "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0)])
    }

    static func split(_ i: CIImage, _ dx: Double, _ dy: Double = 0) -> CIImage {
        let c = i.clampedToExtent()
        return channel(c.moved(dx, dy), r: 1, g: 0, b: 0)
            .apply("CIAdditionCompositing", ["inputBackgroundImage": channel(c, r: 0, g: 1, b: 0)])
            .apply("CIAdditionCompositing", ["inputBackgroundImage": channel(c.moved(-dx, -dy), r: 0, g: 0, b: 1)])
            .cropped(to: i.extent)
            .settingAlphaOne(in: i.extent) // three opaque channels add up to alpha 3, which breaks later filters
    }

    static func lines(_ e: CGRect, _ width: Double, _ dark: Double) -> CIImage {
        CIFilter(name: "CIStripesGenerator", parameters: [
            "inputColor0": CIColor(red: 1, green: 1, blue: 1), "inputWidth": max(width, 1), "inputSharpness": 0.6,
            "inputColor1": CIColor(red: 1 - dark, green: 1 - dark, blue: 1 - dark)])!.outputImage!
            .transformed(by: .init(rotationAngle: .pi / 2)).cropped(to: e)
    }

    static func apply(_ name: String, to i: CIImage, time t: Double, amount k: Double) -> CIImage {
        let e = i.extent, c = CIVector(cgPoint: e.mid), side = min(e.width, e.height)
        let tick = (t * 12).rounded(.down)
        func shaken(_ dx: Double, _ dy: Double, _ deg: Double = 0, _ zoom: Double = 1) -> CIImage {
            i.clampedToExtent().turned(scale: zoom, degrees: deg, about: e.mid).moved(dx, dy).cropped(to: e)
        }
        switch name {
        case "Shake":
            let q = (t * 18).rounded(.down)
            return shaken(noise(q) * side * 0.035 * k, noise(q + 50) * side * 0.035 * k, noise(q + 99) * 2 * k, 1 + 0.08 * k)
        case "Zoom pulse": return shaken(0, 0, 0, 1 + 0.22 * k * pow(1 - (t * 2).truncatingRemainder(dividingBy: 1), 3))
        case "Swing": return shaken(0, 0, sin(t * 4) * 7 * k, 1 + 0.18 * k)
        case "Strobe":
            return Int(t * 10) % 2 == 0 ? i : i.apply("CIColorControls", ["inputBrightness": 0.7 * k])
        case "Zoom blur": return i.bounded("CIZoomBlur", ["inputCenter": c, "inputAmount": side * 0.045 * k])
        case "Motion blur": return i.bounded("CIMotionBlur", ["inputRadius": side * 0.05 * k, "inputAngle": 0])
        case "Spin blur":
            let a = i.clampedToExtent()
            var out = a
            for n in 1...5 { out = out.mixed(with: a.turned(degrees: Double(n) * 1.6 * k, about: e.mid), 1 / Double(n + 1)) }
            return out.cropped(to: e)
        case "Glitch":
            guard noise(tick) > -0.35 else { return i }
            var out = split(i, noise(tick + 7) * side * 0.04 * k)
            for n in 0..<4 {
                let y = e.minY + abs(noise(tick + Double(n) * 13)) * e.height
                let band = CGRect(x: e.minX, y: y, width: e.width, height: e.height * 0.06)
                out = out.clampedToExtent().moved(noise(tick + Double(n) * 29) * side * 0.14 * k, 0)
                    .cropped(to: band.intersection(e)).composited(over: out)
            }
            return out
        case "Slices":
            var out = i
            for n in 0..<8 {
                let h = e.height / 8, band = CGRect(x: e.minX, y: e.minY + Double(n) * h, width: e.width, height: h + 1)
                out = i.clampedToExtent().moved(noise(tick + Double(n) * 3) * side * 0.12 * k, 0)
                    .cropped(to: band.intersection(e)).composited(over: out)
            }
            return out
        case "RGB split": return split(i, side * 0.022 * k * (1 + 0.4 * sin(t * 5)), side * 0.006 * k)
        case "VHS":
            let soft = split(i.bounded("CIMotionBlur", ["inputRadius": side * 0.006 * k, "inputAngle": 0]), side * 0.008 * k)
                .apply("CIColorControls", ["inputSaturation": 1 + 0.35 * k, "inputContrast": 1 - 0.08 * k])
            let ruled = lines(e, max(side / 260, 1.5), 0.22 * k).apply("CIMultiplyBlendMode", ["inputBackgroundImage": soft])
            return ColorEngine.grain(ruled, 0.6 * k, t)
        case "Scan lines": return lines(e, max(side / 180, 2), 0.55 * k).apply("CIMultiplyBlendMode", ["inputBackgroundImage": i])
        case "Bloom": return i.bounded("CIBloom", ["inputRadius": side * 0.03, "inputIntensity": 1.3 * k])
        case "Dreamy":
            let b = i.bounded("CIGaussianBlur", ["inputRadius": side * 0.025])
            return i.mixed(with: b.apply("CIScreenBlendMode", ["inputBackgroundImage": i]), 0.75 * k)
        case "Halation":
            let hot = i.apply("CIColorClamp", ["inputMinComponents": CIVector(x: 0.65, y: 0.65, z: 0.65, w: 0)])
                .apply("CIColorMatrix", ["inputRVector": CIVector(x: 2.8, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.9, z: 0, w: 0),
                                         "inputBVector": CIVector(x: 0, y: 0, z: 0.3, w: 0), "inputBiasVector": CIVector(x: -1.8, y: -0.58, z: -0.2, w: 0)])
                .bounded("CIGaussianBlur", ["inputRadius": side * 0.03])
            return hot.opacity(k).apply("CIScreenBlendMode", ["inputBackgroundImage": i]).cropped(to: e)
        case "Light leak":
            let x = e.minX + e.width * (0.5 + 0.6 * sin(t * 0.9)), y = e.minY + e.height * (0.5 + 0.5 * cos(t * 0.7))
            let leak = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: x, y: y), "inputRadius0": 0, "inputRadius1": side * 0.95,
                "inputColor0": CIColor(red: 1, green: 0.45, blue: 0.12, alpha: 0.9 * k), "inputColor1": CIColor.clear])!.outputImage!
            return leak.cropped(to: e).apply("CIScreenBlendMode", ["inputBackgroundImage": i])
        case "Flash":
            let f = max(0, 1 - t.truncatingRemainder(dividingBy: 1) * 4) * k
            return i.mixed(with: RGBA.white.image(e), f)
        case "Spotlight": return ColorEngine.vignette(ColorEngine.vignette(i, k), k)
        case "Film grain": return ColorEngine.grain(i, 1.3 * k, t)
        case "Vignette": return ColorEngine.vignette(i, 1.4 * k)
        case "Old film":
            let aged = ColorEngine.look(i, "Sepia", k).apply("CIColorControls", ["inputBrightness": noise(tick) * 0.05 * k])
                .clampedToExtent().moved(0, noise(tick + 3) * side * 0.006 * k).cropped(to: e)
            return ColorEngine.vignette(ColorEngine.grain(aged, k, t), k)
        case "Frame jitter": return shaken(0, noise(tick) * side * 0.02 * k, 0, 1 + 0.05 * k)
        case "Letterbox":
            let h = e.height * 0.13 * k
            return i.cropped(to: e.insetBy(dx: 0, dy: h)).composited(over: RGBA.black.image(e))
        case "Fisheye": return i.bounded("CIBumpDistortion", ["inputCenter": c, "inputRadius": side * 0.8, "inputScale": 0.7 * k])
        case "Swirl": return i.bounded("CITwirlDistortion", ["inputCenter": c, "inputRadius": side * 0.6, "inputAngle": sin(t * 1.5) * 3 * k])
        case "Kaleidoscope": return i.bounded("CIKaleidoscope", ["inputCount": 6, "inputCenter": c, "inputAngle": t * 0.4 * k])
        case "Mirror":
            let left = i.cropped(to: CGRect(x: e.minX, y: e.minY, width: e.width / 2, height: e.height))
            return left.composited(over: left.turned(sx: -1, about: e.mid)).cropped(to: e)
        case "Quad":
            let s = i.transformed(by: .init(translationX: -e.minX, y: -e.minY).concatenating(.init(scaleX: 0.5, y: 0.5)))
            return s.composited(over: s.moved(e.width / 2, 0)).composited(over: s.moved(0, e.height / 2))
                .composited(over: s.moved(e.width / 2, e.height / 2)).moved(e.minX, e.minY).cropped(to: e)
        case "Blur": return i.bounded("CIGaussianBlur", ["inputRadius": side * 0.04 * k])
        case "Tilt shift":
            let blurred = i.bounded("CIGaussianBlur", ["inputRadius": side * 0.022 * k])
            func ramp(_ a: Double, _ b: Double) -> CIImage {
                CIFilter(name: "CISmoothLinearGradient", parameters: [
                    "inputPoint0": CIVector(x: 0, y: e.minY + e.height * a), "inputPoint1": CIVector(x: 0, y: e.minY + e.height * b),
                    "inputColor0": CIColor.white, "inputColor1": CIColor.black])!.outputImage!.cropped(to: e)
            }
            let m = ramp(0.12, 0.38).apply("CIAdditionCompositing", ["inputBackgroundImage": ramp(0.88, 0.62)])
            return blurred.apply("CIBlendWithMask", ["inputBackgroundImage": i, "inputMaskImage": m])
        case "Comic": return i.mixed(with: i.bounded("CIComicEffect"), k)
        case "Neon edges":
            let edges = i.bounded("CIEdges", ["inputIntensity": 6 * k]).bounded("CIBloom", ["inputRadius": side * 0.012, "inputIntensity": 1])
            return edges.composited(over: RGBA.black.image(e))
        case "Pixelate": return i.bounded("CIPixellate", ["inputCenter": c, "inputScale": max(2, side * 0.05 * k)])
        case "Dots": return i.bounded("CIHexagonalPixellate", ["inputCenter": c, "inputScale": max(2, side * 0.025 * k)])
        case "Crystal": return i.bounded("CICrystallize", ["inputCenter": c, "inputRadius": max(2, side * 0.03 * k)])
        case "Posterize": return i.apply("CIColorPosterize", ["inputLevels": max(2, 12 - 9 * k)])
        case "Invert": return i.mixed(with: i.apply("CIColorInvert"), k)
        case "Thermal": return i.mixed(with: i.apply("CIThermal"), k)
        case "Night vision":
            let g = i.apply("CIPhotoEffectNoir").apply("CIColorMatrix", [
                "inputRVector": CIVector(x: 0.15, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 1.15, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0.2, w: 0)])
            return i.mixed(with: ColorEngine.vignette(ColorEngine.grain(g, 0.8, t), 1), k)
        case "Sketch":
            let s = i.apply("CIPhotoEffectMono").bounded("CILineOverlay", ["inputThreshold": 0.12, "inputContrast": 40])
            return i.mixed(with: s.composited(over: RGBA.white.image(e)), k)
        default: return EffectTemplates.apply(name, to: i, time: t, amount: k)
        }
    }
}

nonisolated enum Transitions {
    static let groups: [(String, [String])] = [
        ("Basic", ["Dissolve", "Fade to black", "Fade to white", "Blur"]),
        ("Slide", ["Push left", "Push right", "Push up", "Push down", "Cover", "Split doors"]),
        ("Camera", ["Zoom in", "Zoom out", "Whip pan", "Spin", "Warp"]),
        ("Shape", ["Wipe", "Iris", "Clock", "Bars", "Swipe"]),
        ("Effect", ["Glitch cut", "Pixels", "Flash", "Ripple", "Copy machine", "Page curl"]),
    ]

    static func apply(_ name: String, from a: CIImage, to b: CIImage, progress: Double, rect e: CGRect) -> CIImage {
        let p = min(max(progress, 0), 1), s = Ease.easeInOut(p), w = e.width, h = e.height
        let side = min(w, h), c = CIVector(cgPoint: e.mid), hump = sin(p * .pi)
        func over(_ top: CIImage, _ bottom: CIImage) -> CIImage { top.composited(over: bottom).cropped(to: e) }
        func masked(_ mask: CIImage) -> CIImage { b.apply("CIBlendWithMask", ["inputBackgroundImage": a, "inputMaskImage": mask.cropped(to: e)]) }
        func ci(_ filter: String, _ extra: [String: Any] = [:]) -> CIImage {
            var q = extra
            q["inputTargetImage"] = b.clampedToExtent()
            q["inputTime"] = p
            return a.clampedToExtent().apply(filter, q).cropped(to: e)
        }
        switch name {
        case "Fade to black", "Fade to white":
            let m = (name == "Fade to black" ? RGBA.black : .white).image(e)
            return p < 0.5 ? a.mixed(with: m, p * 2) : m.mixed(with: b, p * 2 - 1)
        case "Blur": return a.mixed(with: b, s).bounded("CIGaussianBlur", ["inputRadius": hump * side * 0.06])
        case "Push left": return over(b.moved(w * (1 - s), 0), a.moved(-w * s, 0))
        case "Push right": return over(b.moved(-w * (1 - s), 0), a.moved(w * s, 0))
        case "Push up": return over(b.moved(0, -h * (1 - s)), a.moved(0, h * s))
        case "Push down": return over(b.moved(0, h * (1 - s)), a.moved(0, -h * s))
        case "Cover": return over(b.moved(w * (1 - Ease.easeOut(p)), 0), a.turned(scale: 1 - 0.12 * s, about: e.mid).composited(over: RGBA.black.image(e)))
        case "Split doors":
            let l = a.cropped(to: CGRect(x: e.minX, y: e.minY, width: w / 2, height: h)).moved(-w / 2 * s, 0)
            let r = a.cropped(to: CGRect(x: e.midX, y: e.minY, width: w / 2, height: h)).moved(w / 2 * s, 0)
            return over(l, over(r, b))
        case "Zoom in", "Zoom out":
            let inward = name == "Zoom in"
            let za = a.clampedToExtent().turned(scale: inward ? 1 + 1.2 * s : 1 / (1 + 1.2 * s), about: e.mid).cropped(to: e)
            let zb = b.clampedToExtent().turned(scale: inward ? 1 / (1 + 1.2 * (1 - s)) : 1 + 1.2 * (1 - s), about: e.mid).cropped(to: e)
            return za.mixed(with: zb, s).bounded("CIZoomBlur", ["inputCenter": c, "inputAmount": hump * side * 0.04])
        case "Whip pan":
            return over(b.moved(w * (1 - s), 0), a.moved(-w * s, 0)).bounded("CIMotionBlur", ["inputRadius": hump * side * 0.12, "inputAngle": 0])
        case "Spin":
            let ra = a.clampedToExtent().turned(scale: 1 + hump * 0.5, degrees: -120 * s, about: e.mid).cropped(to: e)
            let rb = b.clampedToExtent().turned(scale: 1 + hump * 0.5, degrees: 120 * (1 - s), about: e.mid).cropped(to: e)
            return ra.mixed(with: rb, Ease.easeInOut((p - 0.3) / 0.4))
        case "Warp":
            return a.mixed(with: b, s).bounded("CITwirlDistortion", ["inputCenter": c, "inputRadius": max(w, h) * 0.7, "inputAngle": hump * 3.2])
        case "Wipe":
            let x = e.minX + w * (s * 1.2 - 0.1)
            return masked(CIFilter(name: "CISmoothLinearGradient", parameters: [
                "inputPoint0": CIVector(x: x - w * 0.05, y: 0), "inputPoint1": CIVector(x: x + w * 0.05, y: 0),
                "inputColor0": CIColor.white, "inputColor1": CIColor.black])!.outputImage!)
        case "Iris":
            let r = hypot(w, h) / 2 * s * 1.05
            return masked(CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": c, "inputRadius0": max(r - side * 0.02, 0), "inputRadius1": r + 1,
                "inputColor0": CIColor.white, "inputColor1": CIColor.black])!.outputImage!)
        case "Clock":
            var mask = RGBA.black.image(e)
            let reach = hypot(w, h), slices = 24
            // Built from rotated wedges, each one opening in turn.
            for n in 0..<slices where s * Double(slices) > Double(n) {
                let part = min(s * Double(slices) - Double(n), 1) * 360 / Double(slices)
                let tall = 2 * reach * tan(min(part, 15.5) * .pi / 360) + 2
                let wedge = RGBA.white.image(CGRect(x: 0, y: -tall / 2, width: reach, height: tall))
                mask = wedge.transformed(by: CGAffineTransform(translationX: e.midX, y: e.midY)
                    .rotated(by: (90 - Double(n) * 15 - part / 2) * .pi / 180)).composited(over: mask)
            }
            return masked(mask)
        case "Bars":
            var out = a
            for n in 0..<8 {
                let bar = CGRect(x: e.minX + Double(n) * w / 8, y: e.minY, width: w / 8 + 1, height: h)
                let q = Ease.easeInOut(min(max(p * 1.7 - Double(n) * 0.1, 0), 1))
                out = b.cropped(to: bar).moved(0, (n % 2 == 0 ? 1 : -1) * h * (1 - q)).composited(over: out)
            }
            return out.cropped(to: e)
        case "Swipe": return ci("CISwipeTransition", ["inputExtent": CIVector(cgRect: e), "inputColor": CIColor.white, "inputWidth": side * 0.3, "inputOpacity": 0.3])
        case "Glitch cut" where hump < 0.2: return p < 0.5 ? a : b
        case "Glitch cut": return Effects.apply("Glitch", to: p < 0.5 ? a : b, time: p * 3, amount: hump)
        case "Pixels": return a.mixed(with: b, s).bounded("CIPixellate", ["inputCenter": c, "inputScale": max(1, hump * side * 0.09)])
        case "Flash":
            return (p < 0.5 ? a : b).mixed(with: RGBA.white.image(e), pow(hump, 3))
        case "Ripple": return ci("CIRippleTransition", ["inputShadingImage": RGBA.clear.image(e), "inputCenter": c, "inputExtent": CIVector(cgRect: e), "inputWidth": side * 0.2, "inputScale": 40])
        case "Copy machine": return ci("CICopyMachineTransition", ["inputExtent": CIVector(cgRect: e), "inputColor": CIColor(red: 0.7, green: 1, blue: 0.9), "inputWidth": side * 0.3])
        case "Page curl":
            // The filter shades the whole page from its first frame, so ease that in.
            let curl = ci("CIPageCurlWithShadowTransition", ["inputExtent": CIVector(cgRect: e), "inputBacksideImage": a, "inputAngle": 0.6, "inputRadius": side * 0.12])
            return a.mixed(with: curl, min(p * 6, 1))
        default: return a.mixed(with: b, s)
        }
    }
}

nonisolated struct Pose {
    var dx = 0.0, dy = 0.0, scale = 1.0, rotation = 0.0, opacity = 1.0, blur = 0.0
    /// Fraction of the characters shown.
    var reveal = 1.0
}

nonisolated enum Animations {
    static let entrances = ["Fade", "Zoom in", "Zoom out", "Slide left", "Slide right", "Slide up", "Slide down",
                            "Pop", "Spin", "Drop", "Blur", "Typewriter"]
    static let loops = ["Pulse", "Shake", "Swing", "Float", "Blink", "Heartbeat", "Rotate"]

    static func pose(_ i: some Placeable, at t: Double, duration: Double) -> Pose {
        var p = Pose()
        if let a = i.animIn, t < a.duration { enter(a.name, t / max(a.duration, 0.01), &p) }
        if let a = i.animOut, t > duration - a.duration { enter(a.name, (duration - t) / max(a.duration, 0.01), &p) }
        if let a = i.animLoop { loop(a.name, t / max(a.duration, 0.1), &p) }
        return p
    }

    private static func enter(_ name: String, _ x: Double, _ p: inout Pose) {
        let e = Ease.easeOut(x), left = 1 - e, o = Ease.overshoot(x)
        switch name {
        case "Zoom in": p.scale *= max(0.01, 0.3 + 0.7 * e); p.opacity *= min(x * 2, 1)
        case "Zoom out": p.scale *= 1 + 0.9 * left; p.opacity *= min(x * 2, 1)
        case "Slide left": p.dx += left
        case "Slide right": p.dx -= left
        case "Slide up": p.dy += left
        case "Slide down": p.dy -= left
        case "Pop": p.scale *= max(0.01, o)
        case "Spin": p.rotation -= 200 * left; p.scale *= max(0.01, e); p.opacity *= min(x * 2, 1)
        case "Drop": p.dy -= 1 - o
        case "Blur": p.blur = max(p.blur, left); p.opacity *= e
        case "Typewriter": p.reveal = min(p.reveal, max(x, 0))
        default: p.opacity *= min(max(x, 0), 1)
        }
    }

    private static func loop(_ name: String, _ c: Double, _ p: inout Pose) {
        let w = sin(c * 2 * .pi), f = c - c.rounded(.down)
        switch name {
        case "Pulse": p.scale *= 1 + 0.07 * w
        case "Shake": p.dx += 0.012 * Effects.noise((c * 12).rounded(.down)); p.dy += 0.012 * Effects.noise((c * 12).rounded(.down) + 40)
        case "Swing": p.rotation += 9 * w
        case "Float": p.dy += 0.018 * w
        case "Blink": p.opacity *= f < 0.6 ? 1 : 0.15
        case "Heartbeat": p.scale *= 1 + 0.16 * (exp(-pow((f - 0.15) * 14, 2)) + 0.6 * exp(-pow((f - 0.38) * 14, 2)))
        case "Rotate": p.rotation += 360 * f
        default: break
        }
    }
}
