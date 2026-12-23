import CoreGraphics
import Foundation

// All times are seconds. Positions are fractions of the canvas, so a project renders
// identically at preview and export resolution.

nonisolated struct RGBA: Codable, Hashable, Sendable {
    var r: Double, g: Double, b: Double, a: Double = 1
    static let white = RGBA(r: 1, g: 1, b: 1)
    static let black = RGBA(r: 0, g: 0, b: 0)
    static let clear = RGBA(r: 0, g: 0, b: 0, a: 0)
    static let yellow = RGBA(r: 1, g: 0.86, b: 0.16)
    static let palette: [RGBA] = [
        .white, .black, .yellow, RGBA(r: 1, g: 0.48, b: 0.27), RGBA(r: 0.95, g: 0.23, b: 0.3),
        RGBA(r: 1, g: 0.5, b: 0.72), RGBA(r: 0.62, g: 0.4, b: 1), RGBA(r: 0.25, g: 0.5, b: 1),
        RGBA(r: 0.2, g: 0.8, b: 0.95), RGBA(r: 0.24, g: 0.83, b: 0.55), RGBA(r: 0.72, g: 0.92, b: 0.3),
        RGBA(r: 0.55, g: 0.55, b: 0.58), RGBA(r: 0.16, g: 0.17, b: 0.2),
    ]
}

nonisolated enum MediaKind: String, Codable, Sendable { case video, image, audio }

nonisolated struct MediaRef: Codable, Hashable, Sendable {
    var kind: MediaKind
    var file: String
    var name: String = ""
    var duration: Double = 0
    /// Upright size, after the capture orientation is applied.
    var width: Double = 0
    var height: Double = 0
    var orientation: [Double] = [1, 0, 0, 1, 0, 0]
    var hasAudio = false

    var aspect: Double { height > 0 ? width / height : 1 }
    /// Longest side a photo is decoded at: about 17 megapixels whatever its shape.
    static func mostPixels(_ w: Double, _ h: Double) -> Double { min((16_800_000 * max(w / max(h, 1), h / max(w, 1))).squareRoot(), 16000) }
    var preferredTransform: CGAffineTransform {
        guard orientation.count == 6 else { return .identity }
        return CGAffineTransform(a: orientation[0], b: orientation[1], c: orientation[2],
                                 d: orientation[3], tx: orientation[4], ty: orientation[5])
    }
}

nonisolated enum Ease: String, Codable, CaseIterable, Sendable {
    case linear, easeIn, easeOut, easeInOut, overshoot, hold
    var title: String {
        switch self {
        case .linear: "Linear"
        case .easeIn: "Ease in"
        case .easeOut: "Ease out"
        case .easeInOut: "Smooth"
        case .overshoot: "Overshoot"
        case .hold: "Hold"
        }
    }
    func callAsFunction(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        switch self {
        case .linear: return t
        case .easeIn: return t * t * t
        case .easeOut: return 1 - pow(1 - t, 3)
        case .easeInOut: return t * t * (3 - 2 * t)
        case .overshoot: return 1 + 2.70158 * pow(t - 1, 3) + 1.70158 * pow(t - 1, 2)
        case .hold: return t < 1 ? 0 : 1
        }
    }
}

nonisolated struct Transform2D: Codable, Hashable, Sendable {
    var x = 0.0, y = 0.0, scale = 1.0, rotation = 0.0, opacity = 1.0
    static func mix(_ a: Self, _ b: Self, _ t: Double) -> Self {
        func m(_ p: Double, _ q: Double) -> Double { p + (q - p) * t }
        return Self(x: m(a.x, b.x), y: m(a.y, b.y), scale: max(0.01, m(a.scale, b.scale)),
                    rotation: m(a.rotation, b.rotation), opacity: min(max(m(a.opacity, b.opacity), 0), 1))
    }
}

nonisolated struct Keyframe: Codable, Hashable, Sendable, Identifiable {
    var id = UUID()
    var t: Double
    var value: Transform2D
    var ease: Ease = .easeInOut
}

nonisolated struct AnimationRef: Codable, Hashable, Sendable {
    var name: String
    var duration: Double = 0.5
}

/// Anything placed on the canvas that can move, be keyframed and be animated.
nonisolated protocol Placeable {
    var id: UUID { get }
    var transform: Transform2D { get set }
    var keyframes: [Keyframe] { get set }
    var animIn: AnimationRef? { get set }
    var animOut: AnimationRef? { get set }
    var animLoop: AnimationRef? { get set }
}

nonisolated extension Placeable {
    func transform(at t: Double) -> Transform2D {
        guard let first = keyframes.first, let last = keyframes.last else { return transform }
        if t <= first.t { return first.value }
        if t >= last.t { return last.value }
        for (a, b) in zip(keyframes, keyframes.dropFirst()) where t >= a.t && t < b.t {
            return .mix(a.value, b.value, a.ease((t - a.t) / max(b.t - a.t, 0.0001)))
        }
        return last.value
    }

    /// Writes to the keyframe under the playhead when the item is keyframed, else to the base transform.
    mutating func setTransform(_ value: Transform2D, at t: Double) {
        if keyframes.isEmpty { transform = value } else { addKeyframe(value, at: t) }
    }

    mutating func addKeyframe(_ value: Transform2D, at t: Double) {
        if let i = keyframes.firstIndex(where: { abs($0.t - t) < 0.05 }) {
            keyframes[i].value = value
        } else {
            keyframes.append(Keyframe(t: t, value: value))
            keyframes.sort { $0.t < $1.t }
        }
    }

    mutating func sliceKeyframes(from a: Double, to b: Double) {
        guard !keyframes.isEmpty else { return }
        let start = transform(at: a), end = transform(at: b)
        var kept = keyframes.filter { $0.t > a + 0.01 && $0.t < b - 0.01 }
        kept.insert(Keyframe(t: a, value: start), at: 0)
        kept.append(Keyframe(t: b, value: end))
        keyframes = kept.map { var k = $0; k.t -= a; return k }
    }
}

nonisolated enum AdjustKey: String, CaseIterable, Codable, Sendable {
    case exposure, brightness, contrast, saturation, vibrance, temperature, tint, hue
    case highlights, shadows, fade, clarity, sharpen, vignette, grain
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var icon: String {
        switch self {
        case .exposure: "plusminus.circle"
        case .brightness: "sun.max"
        case .contrast: "circle.lefthalf.filled"
        case .saturation: "drop.halffull"
        case .vibrance: "drop"
        case .temperature: "thermometer.medium"
        case .tint: "paintbrush"
        case .hue: "paintpalette"
        case .highlights: "circle.tophalf.filled"
        case .shadows: "circle.bottomhalf.filled"
        case .fade: "smoke"
        case .clarity: "aqi.medium"
        case .sharpen: "triangle"
        case .vignette: "circle.dashed"
        case .grain: "circle.grid.3x3"
        }
    }
    var isPositiveOnly: Bool { [.fade, .sharpen, .vignette, .grain].contains(self) }
}

nonisolated struct HSLShift: Codable, Hashable, Sendable {
    var hue = 0.0, saturation = 0.0, lightness = 0.0
    var isZero: Bool { hue == 0 && saturation == 0 && lightness == 0 }
}

nonisolated struct Adjustments: Codable, Hashable, Sendable {
    var values: [String: Double] = [:]
    /// Red, orange, yellow, green, aqua, blue, purple, magenta.
    var hsl = Array(repeating: HSLShift(), count: 8)
    /// Output level at input 0, 0.25, 0.5, 0.75 and 1.
    var curve: [Double] = [0, 0.25, 0.5, 0.75, 1]

    subscript(_ key: AdjustKey) -> Double {
        get { values[key.rawValue] ?? 0 }
        set { values[key.rawValue] = abs(newValue) < 0.005 ? nil : newValue }
    }
    var hasHSL: Bool { hsl.contains { !$0.isZero } }
    var hasCurve: Bool { curve != [0, 0.25, 0.5, 0.75, 1] }
    var isIdentity: Bool { values.isEmpty && !hasHSL && !hasCurve }
}

nonisolated enum MaskShape: String, Codable, CaseIterable, Sendable {
    case none, linear, mirror, circle, rectangle, heart, star
    var icon: String {
        switch self {
        case .none: "circle.slash"
        case .linear: "rectangle.bottomhalf.filled"
        case .mirror: "rectangle.center.inset.filled"
        case .circle: "circle.fill"
        case .rectangle: "rectangle.fill"
        case .heart: "heart.fill"
        case .star: "star.fill"
        }
    }
}

nonisolated struct MaskSettings: Codable, Hashable, Sendable {
    var shape: MaskShape = .none
    var x = 0.0, y = 0.0, size = 0.6, stretch = 1.0, rotation = 0.0, feather = 0.05
    var inverted = false
}

nonisolated enum BlendMode: String, Codable, CaseIterable, Sendable {
    case normal, multiply, screen, overlay, softLight, hardLight, darken, lighten
    case colorDodge, colorBurn, difference, exclusion, luminosity, color, plusLighter
    var title: String {
        let s = rawValue.replacingOccurrences(of: "([A-Z])", with: " $1", options: .regularExpression).lowercased()
        return s.prefix(1).uppercased() + s.dropFirst()
    }
    var filterName: String {
        switch self {
        case .normal: "CISourceOverCompositing"
        case .multiply: "CIMultiplyBlendMode"
        case .screen: "CIScreenBlendMode"
        case .overlay: "CIOverlayBlendMode"
        case .softLight: "CISoftLightBlendMode"
        case .hardLight: "CIHardLightBlendMode"
        case .darken: "CIDarkenBlendMode"
        case .lighten: "CILightenBlendMode"
        case .colorDodge: "CIColorDodgeBlendMode"
        case .colorBurn: "CIColorBurnBlendMode"
        case .difference: "CIDifferenceBlendMode"
        case .exclusion: "CIExclusionBlendMode"
        case .luminosity: "CILuminosityBlendMode"
        case .color: "CIColorBlendMode"
        case .plusLighter: "CIAdditionCompositing"
        }
    }
}

nonisolated struct ChromaKey: Codable, Hashable, Sendable {
    var color = RGBA(r: 0.1, g: 0.8, b: 0.2)
    var strength = 0.35
    var softness = 0.15
}

/// Speeds at evenly spaced points through the source range.
nonisolated struct SpeedCurve: Codable, Hashable, Sendable {
    var name: String
    var points: [Double]
    static let presets: [SpeedCurve] = [
        .init(name: "Montage", points: [1, 4, 0.5, 4, 0.5, 1]),
        .init(name: "Hero", points: [2.5, 2.5, 0.4, 0.4, 2.5, 2.5]),
        .init(name: "Bullet", points: [4, 3, 0.3, 0.3, 3, 4]),
        .init(name: "Jump", points: [1, 1, 5, 5, 1, 1]),
        .init(name: "Ramp in", points: [5, 3, 1.5, 1, 1, 1]),
        .init(name: "Ramp out", points: [1, 1, 1, 1.5, 3, 5]),
    ]
    static let steps = 24

    func speed(at p: Double) -> Double {
        guard points.count > 1 else { return points.first ?? 1 }
        let x = min(max(p, 0), 1) * Double(points.count - 1)
        let i = min(Int(x), points.count - 2)
        return points[i] + (points[i + 1] - points[i]) * (x - Double(i))
    }
    func slice(_ a: Double, _ b: Double) -> SpeedCurve {
        SpeedCurve(name: name, points: (0..<8).map { speed(at: a + (b - a) * Double($0) / 7) })
    }
}

nonisolated struct TransitionRef: Codable, Hashable, Sendable {
    var name: String
    var duration = 0.6
    // Optional so older projects still open. Nil is the transition's own setting.
    var amount: Double?
    /// Degrees, anticlockwise from the right.
    var angle: Double?
    var color: RGBA?, second: RGBA?
    /// Someone's own mix: the move first, then what is laid over the cut.
    var layers: [EffectLayer]?
}

/// One part of someone's own mix.
nonisolated struct EffectLayer: Codable, Hashable, Sendable {
    var name: String
    var amount = 0.7
}

/// Everything about an effect that can be changed besides its strength. Nil is the effect's own setting.
nonisolated struct EffectTuning: Codable, Hashable, Sendable {
    /// Seconds until the motion comes round again.
    var loop = 3.0
    /// Makes the move once over the whole length instead of repeating it.
    var once = false
    /// Degrees, anticlockwise from the right.
    var angle: Double?
    /// Where the effect is centred: across and down from the middle, as fractions of the canvas.
    var point: [Double]?
    var size: Double?
    var color: RGBA?, second: RGBA?
    var layers: [EffectLayer]?
}

nonisolated struct Clip: Codable, Hashable, Sendable, Identifiable, Placeable {
    var id = UUID()
    var media: MediaRef
    var sourceStart = 0.0
    var sourceDuration: Double
    var speed = 1.0
    var speedCurve: SpeedCurve?
    /// Overlays only. The main track is packed in order.
    var start = 0.0
    var lane = 0
    var volume = 1.0
    var fadeIn = 0.0, fadeOut = 0.0
    var transform = Transform2D()
    var fill = false
    var flipH = false, flipV = false
    /// x, y, width, height as fractions of the upright source, from the top left.
    var crop: [Double] = [0, 0, 1, 1]
    var adjust = Adjustments()
    var look: String?
    var lookAmount = 1.0
    var mask = MaskSettings()
    var blend: BlendMode = .normal
    var chroma: ChromaKey?
    var cutout = false
    /// Cut out the main object, for footage that shows nobody. Optional so older projects still open.
    var cutoutObject: Bool?
    var keyframes: [Keyframe] = []
    var animIn: AnimationRef?, animOut: AnimationRef?, animLoop: AnimationRef?
    /// Transition into the next main-track clip.
    var transition: TransitionRef?
    /// Set while `media` is a reversed render; holds what to restore.
    var forward: ForwardSource?

    var isImage: Bool { media.kind == .image }

    var duration: Double {
        if isImage { return sourceDuration }
        guard let speedCurve else { return sourceDuration / max(speed, 0.05) }
        let step = sourceDuration / Double(SpeedCurve.steps)
        return (0..<SpeedCurve.steps).reduce(0) {
            $0 + step / max(speedCurve.speed(at: (Double($1) + 0.5) / Double(SpeedCurve.steps)), 0.05)
        }
    }

    /// Source pieces with the timeline length each one plays for.
    var pieces: [(source: Double, length: Double, plays: Double)] {
        guard let speedCurve, !isImage else { return [(sourceStart, sourceDuration, duration)] }
        let step = sourceDuration / Double(SpeedCurve.steps)
        return (0..<SpeedCurve.steps).map {
            (sourceStart + step * Double($0), step,
             step / max(speedCurve.speed(at: (Double($0) + 0.5) / Double(SpeedCurve.steps)), 0.05))
        }
    }

    /// Seconds of source consumed after `t` seconds on the timeline.
    func sourceOffset(at t: Double) -> Double {
        if isImage { return t }
        var left = max(t, 0), used = 0.0
        for p in pieces {
            if left <= p.plays { return used + p.length * left / max(p.plays, 0.00001) }
            left -= p.plays
            used += p.length
        }
        return sourceDuration
    }

    func sliced(from a: Double, to b: Double) -> Clip {
        var c = self
        let total = duration, sa = sourceOffset(at: a), sb = sourceOffset(at: b)
        c.sourceStart = isImage ? 0 : sourceStart + sa
        c.sourceDuration = max(sb - sa, 0.01)
        if let speedCurve, sourceDuration > 0 {
            c.speedCurve = speedCurve.slice(sa / sourceDuration, sb / sourceDuration)
        }
        c.sliceKeyframes(from: a, to: b)
        if a > 0.01 { c.animIn = nil; c.fadeIn = 0 }
        if b < total - 0.01 { c.animOut = nil; c.fadeOut = 0; c.transition = nil }
        return c
    }
}

nonisolated struct ForwardSource: Codable, Hashable, Sendable {
    var media: MediaRef
    var start: Double
}

nonisolated enum TextAlign: String, Codable, CaseIterable, Sendable { case left, center, right }

nonisolated struct TextStyle: Codable, Hashable, Sendable {
    var font = "System"
    /// Fraction of the shorter canvas side.
    var size = 0.08
    var color = RGBA.white
    var strokeColor = RGBA.black
    var strokeWidth = 0.0
    var background = RGBA.clear
    var shadow = 0.0
    var glow = 0.0
    var glowColor = RGBA(r: 0.2, g: 0.8, b: 0.95)
    var bold = true, italic = false, underline = false
    var align: TextAlign = .center
    var letterSpacing = 0.0, lineSpacing = 0.0
    /// Degrees of arc. Zero is straight.
    var curve = 0.0
    /// Colour of the word being spoken in captions.
    var highlight: RGBA?
    /// Second colour for a top-to-bottom gradient. Optional so older projects still open.
    var gradient: RGBA?
    /// Drawn behind the text in the background colour. Nil is a plain rounded box.
    var backdrop: Backdrop?
}

nonisolated enum Backdrop: String, Codable, CaseIterable, Sendable {
    case box, pill, circle, burst, ribbon, bubble, ticket, slant, brush, outline, ring, underline, bar, corners
    var title: String { rawValue.capitalized }
}

nonisolated struct CaptionWord: Codable, Hashable, Sendable {
    var text: String
    var start: Double
    var end: Double
}

nonisolated struct TextItem: Codable, Hashable, Sendable, Identifiable, Placeable {
    var id = UUID()
    var text: String
    var start: Double
    var duration = 3.0
    var lane = 0
    var style = TextStyle()
    var transform = Transform2D()
    var keyframes: [Keyframe] = []
    var animIn: AnimationRef?, animOut: AnimationRef?, animLoop: AnimationRef?
    var isCaption = false
    var isSticker = false
    var words: [CaptionWord] = []
    /// Items added by one text template move and scale together.
    var group: UUID?
    var end: Double { start + duration }
}

nonisolated struct AudioItem: Codable, Hashable, Sendable, Identifiable {
    var id = UUID()
    var media: MediaRef
    var start: Double
    var sourceStart = 0.0
    var sourceDuration: Double
    var speed = 1.0
    var volume = 1.0
    var fadeIn = 0.0, fadeOut = 0.0
    var lane = 0
    /// Beat positions in source seconds.
    var beats: [Double] = []
    var voice: String?
    var duration: Double { sourceDuration / max(speed, 0.05) }
    var end: Double { start + duration }
}

nonisolated enum LayerKind: String, Codable, Sendable { case effect, look, adjust }

nonisolated struct EffectItem: Codable, Hashable, Sendable, Identifiable {
    var id = UUID()
    var kind: LayerKind = .effect
    var name: String
    var start: Double
    var duration = 3.0
    var amount = 0.7
    var lane = 0
    var adjust = Adjustments()
    // Optional so older projects still open.
    var tuning: EffectTuning?
    /// Covers the whole project, however long it gets.
    var whole: Bool?
    var end: Double { start + duration }
}

nonisolated enum CanvasRatio: String, Codable, CaseIterable, Sendable {
    case original = "Original", r9x16 = "9:16", r16x9 = "16:9", r1x1 = "1:1", r4x5 = "4:5"
    case r3x4 = "3:4", r4x3 = "4:3", r2x1 = "2:1", cinema = "2.35:1"
    var value: Double? {
        switch self {
        case .original: nil
        case .r9x16: 9.0 / 16
        case .r16x9: 16.0 / 9
        case .r1x1: 1
        case .r4x5: 0.8
        case .r3x4: 0.75
        case .r4x3: 4.0 / 3
        case .r2x1: 2
        case .cinema: 2.35
        }
    }
}

nonisolated struct CanvasBackground: Codable, Hashable, Sendable {
    var color = RGBA.black
    /// Zero shows the colour; above zero shows the clip itself, blurred.
    var blur = 0.0
}

nonisolated struct PlacedClip: Sendable {
    var clip: Clip
    var index: Int
    var start: Double
    var duration: Double
    /// Overlap with the previous and next clips.
    var overlapIn = 0.0
    var overlapOut = 0.0
    var end: Double { start + duration }
}

nonisolated struct Project: Codable, Hashable, Sendable, Identifiable {
    var id = UUID()
    var name = "New project"
    var created = Date()
    var modified = Date()
    var isPhoto = false
    var ratio: CanvasRatio = .original
    var background = CanvasBackground()
    var clips: [Clip] = []
    var overlays: [Clip] = []
    var texts: [TextItem] = []
    var audios: [AudioItem] = []
    var effects: [EffectItem] = []

    var aspect: Double {
        if let v = ratio.value { return v }
        guard let c = clips.first ?? overlays.first else { return 9.0 / 16 }
        // Panoramas and long screenshots keep their shape. Video stops earlier, where encoders do.
        let limit = isPhoto ? 12.0 : 5
        return min(max(c.media.aspect * c.crop[2] / max(c.crop[3], 0.01), 1 / limit), limit)
    }

    /// Canvas size with the shorter side equal to `short`, rounded to even pixels.
    /// Long shapes are held to `long` instead, so they fit the video encoder and memory.
    func size(short: Double, long: Double? = nil) -> CGSize {
        func even(_ v: Double) -> Double { max(2, (v / 2).rounded() * 2) }
        let a = aspect, s = min(short, (long ?? (isPhoto ? 16000 : 4096)) * min(a, 1 / a))
        return a >= 1 ? CGSize(width: even(s * a), height: even(s)) : CGSize(width: even(s), height: even(s / a))
    }

    /// Shorter side of the photo being edited, at the most detail the app keeps.
    var photoSide: Int? {
        guard isPhoto, let c = clips.first, c.isImage else { return nil }
        let k = min(1, MediaRef.mostPixels(c.media.width, c.media.height) / max(c.media.width, c.media.height, 1))
        return Int((min(c.media.width * c.crop[2], c.media.height * c.crop[3]) * k / 2).rounded(.down)) * 2
    }

    /// The project as the timeline draws it: timing, order and names, without positions, colours or styles.
    /// Changing those leaves this equal, so the timeline isn't redrawn for them.
    var outline: Project {
        func bare(_ c: Clip) -> Clip {
            var n = Clip(id: c.id, media: c.media, sourceStart: c.sourceStart, sourceDuration: c.sourceDuration, speed: c.speed, speedCurve: c.speedCurve, start: c.start, lane: c.lane)
            n.volume = c.volume == 0 ? 0 : 1
            n.look = c.look.map { _ in "" }
            n.forward = c.forward
            n.transition = c.transition
            n.keyframes = c.keyframes.map { Keyframe(id: $0.id, t: $0.t, value: Transform2D()) }
            return n
        }
        var p = self
        p.modified = .distantPast
        p.background = CanvasBackground()
        p.clips = clips.map(bare)
        p.overlays = overlays.map(bare)
        p.texts = texts.map {
            var t = TextItem(id: $0.id, text: $0.text, start: $0.start, duration: $0.duration, lane: $0.lane)
            t.isCaption = $0.isCaption
            t.isSticker = $0.isSticker
            return t
        }
        p.effects = effects.map { EffectItem(id: $0.id, kind: $0.kind, name: $0.name, start: $0.start, duration: $0.duration, lane: $0.lane, whole: $0.whole) }
        return p
    }

    var placed: [PlacedClip] {
        var out: [PlacedClip] = [], cursor = 0.0
        for (i, clip) in clips.enumerated() {
            var p = PlacedClip(clip: clip, index: i, start: cursor, duration: clip.duration)
            if let prev = out.last, let t = prev.clip.transition {
                let d = min(t.duration, prev.duration * 0.45, p.duration * 0.45)
                p.start -= d
                p.overlapIn = d
                out[i - 1].overlapOut = d
            }
            cursor = p.end
            out.append(p)
        }
        return out
    }

    var mainDuration: Double { placed.last?.end ?? 0 }
    var duration: Double {
        let tail = [overlays.map { $0.start + $0.duration }.max(), texts.map(\.end).max(), audios.map(\.end).max()]
            .compactMap { $0 }.max() ?? 0
        return clips.isEmpty ? tail : mainDuration
    }

    var mediaFiles: Set<String> {
        var s = Set(clips.map(\.media.file)).union(overlays.map(\.media.file)).union(audios.map(\.media.file))
        for c in clips + overlays { if let f = c.forward { s.insert(f.media.file) } }
        return s
    }

    // MARK: Editing

    /// Removes a stretch of the timeline and closes the gap on every track.
    mutating func rippleDelete(from a: Double, to b: Double) {
        guard b - a > 0.02 else { return }
        var kept: [Clip] = []
        for p in placed {
            let cutA = max(a, p.start) - p.start, cutB = min(b, p.end) - p.start
            if cutB - cutA <= 0.001 { kept.append(p.clip); continue }
            let head = cutA > 0.08, tail = p.duration - cutB > 0.08
            if head {
                kept.append(p.clip.sliced(from: 0, to: cutA))
            }
            if tail {
                var t = p.clip.sliced(from: cutB, to: p.duration)
                if head { t.id = UUID() }
                kept.append(t)
            }
        }
        clips = kept
        let gap = b - a
        /// New start and length for an item, or nil when it falls entirely inside the cut.
        func shift(_ start: Double, _ length: Double) -> (start: Double, length: Double)? {
            let end = start + length
            if end <= a { return (start, length) }
            if start >= b { return (start - gap, length) }
            let left = length - (min(end, b) - max(start, a))
            return left > 0.08 ? (min(start, a), left) : nil
        }
        texts = texts.compactMap { i in shift(i.start, i.duration).map { var n = i; n.start = $0.start; n.duration = $0.length; return n } }
        effects = effects.compactMap { i in i.whole == true ? i : shift(i.start, i.duration).map { var n = i; n.start = $0.start; n.duration = $0.length; return n } }
        overlays = overlays.compactMap { i in
            shift(i.start, i.duration).map { r in
                var n = i.start >= a && i.start < b ? i.sliced(from: b - i.start, to: i.duration) : i.sliced(from: 0, to: min(r.length, i.duration))
                n.start = r.start
                return n
            }
        }
        // Music keeps playing through a cut; only items after it move.
        audios = audios.map { var n = $0; if n.start >= b { n.start -= gap } else if n.start > a { n.start = a }; return n }
    }

    /// First lane where `range` is free, given the occupied ranges on each lane.
    static func freeLane(_ range: Range<Double>, in used: [(lane: Int, range: Range<Double>)]) -> Int {
        var lane = 0
        while used.contains(where: { $0.lane == lane && $0.range.overlaps(range) }) { lane += 1 }
        return lane
    }
}
