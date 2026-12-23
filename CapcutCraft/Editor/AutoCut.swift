import Foundation

/// A finished edit recipe: pacing, grade, transitions and music applied to whatever media is chosen.
nonisolated struct EditStyle: Identifiable, Sendable {
    var name: String, blurb: String
    /// Clip lengths in seconds, repeated.
    var pace: [Double]
    var look: String
    var transitions: [String]
    var effect: String?
    var motion: Bool
    var ratio: CanvasRatio
    var music: String?
    var title: TextStyle
    var category = "Original"
    /// A text design to use for the title, and the words that go in it.
    var design: String? = nil
    var words = ""
    /// Templates are designed at 0.7; the single effects in the original styles are used lightly.
    var effectAmount: Double { category != "Original" ? 0.7 : effect == "Letterbox" ? 0.8 : 0.35 }
    var id: String { name }

    static var all: [EditStyle] { VideoTemplates.all }
    static let originals: [EditStyle] = [
        EditStyle(name: "Beat drop", blurb: "Fast cuts on every beat", pace: [1, 0.5, 0.5, 1], look: "Slide film", transitions: ["Zoom in", "Whip pan", "Flash"],
                  effect: "Shake", motion: true, ratio: .r9x16, music: "Kick beat", title: TextStyle(font: "Futura-CondensedExtraBold", size: 0.15, strokeWidth: 0.12)),
        EditStyle(name: "Slow story", blurb: "Long holds, soft dissolves", pace: [3.5, 3], look: "Linen", transitions: ["Dissolve", "Blur"],
                  effect: nil, motion: true, ratio: .r9x16, music: "Lo-fi loop", title: TextStyle(font: "Serif", size: 0.09, bold: false, italic: true)),
        EditStyle(name: "Travel log", blurb: "Golden light and pushes", pace: [2, 1.5, 2], look: "Golden hour", transitions: ["Push left", "Iris", "Push up"],
                  effect: "Light leak", motion: true, ratio: .r9x16, music: "Lo-fi loop", title: TextStyle(font: "Rounded", size: 0.11, shadow: 0.6)),
        EditStyle(name: "Tape", blurb: "Worn VHS with glitch cuts", pace: [2, 2, 1], look: "Faded 70s", transitions: ["Glitch cut"],
                  effect: "VHS", motion: false, ratio: .r4x3, music: "Lo-fi loop", title: TextStyle(font: "Mono", size: 0.09, glow: 0.5)),
        EditStyle(name: "Cinema", blurb: "Wide frame, teal shadows", pace: [3, 2.5], look: "Teal & ember", transitions: ["Fade to black", "Dissolve"],
                  effect: "Letterbox", motion: true, ratio: .r16x9, music: nil, title: TextStyle(font: "Didot-Bold", size: 0.1, letterSpacing: 0.2)),
        EditStyle(name: "Product pop", blurb: "Clean, bright and square", pace: [1.5], look: "Clean", transitions: ["Cover", "Push up"],
                  effect: nil, motion: true, ratio: .r1x1, music: "Kick beat", title: TextStyle(font: "Rounded", size: 0.1, color: .black, background: .white)),
        EditStyle(name: "Noir", blurb: "High contrast mono", pace: [2.5, 2], look: "Noir", transitions: ["Wipe", "Fade to black"],
                  effect: "Film grain", motion: true, ratio: .r4x5, music: nil, title: TextStyle(font: "Baskerville-BoldItalic", size: 0.11)),
        EditStyle(name: "Neon night", blurb: "Colour split and warps", pace: [1, 1, 0.5, 0.5], look: "Cyberpunk", transitions: ["Warp", "Spin", "Flash"],
                  effect: "RGB split", motion: true, ratio: .r9x16, music: "Kick beat", title: TextStyle(font: "Mono", size: 0.11, glow: 1, glowColor: RGBA(r: 1, g: 0.2, b: 0.7))),
    ]

    func apply(to media: [MediaRef], title text: String, in p: inout Project) async throws {
        let transition = min(0.4, (pace.min() ?? 1) * 0.4)
        p.ratio = ratio
        p.background.blur = 0.6
        // Short lists get a second pass from a different part of each video.
        let shots = max(media.count, media.contains { $0.kind == .video && $0.duration > 6 } ? min(media.count * 2, 12) : media.count)
        for n in 0..<shots {
            let m = media[n % media.count], pass = n / media.count
            let want = pace[n % pace.count] + (n + 1 < shots ? transition : 0.4)
            var c = Clip(media: m, sourceDuration: want)
            if m.kind == .video {
                c.sourceDuration = min(want, m.duration)
                let room = m.duration - c.sourceDuration
                c.sourceStart = room * (pass == 0 ? 0.3 : 0.7)
                if music != nil { c.volume = 0.25 }
            }
            c.look = look
            c.lookAmount = 0.85
            c.fill = abs(log(m.aspect / (ratio.value ?? m.aspect))) < 0.7
            if motion, m.kind == .image {
                let out = n % 2 == 0
                c.keyframes = [Keyframe(t: 0, value: Transform2D(scale: out ? 1 : 1.18), ease: .linear), Keyframe(t: want, value: Transform2D(scale: out ? 1.18 : 1), ease: .linear)]
            }
            if n + 1 < shots { c.transition = TransitionRef(name: transitions[n % transitions.count], duration: transition) }
            p.clips.append(c)
        }
        let total = p.duration
        if let effect { p.effects = [EffectItem(name: effect, start: 0, duration: total, amount: effectAmount, whole: true)] }
        if let design, let d = TextTemplates.named(design) {
            p.texts = d.items(in: p, at: 0.1, length: min(3.5, total - 0.1), main: text.isEmpty ? words : text)
        } else if !text.isEmpty {
            var t = TextItem(text: text, start: 0.1, duration: min(2.5, total), style: title)
            t.animIn = AnimationRef(name: "Pop", duration: 0.4)
            t.animOut = AnimationRef(name: "Fade", duration: 0.3)
            p.texts = [t]
        }
        if let music {
            let m = try await AudioLab.synth(music, in: ProjectStore.folder(p.id))
            var at = 0.0
            while at < total {
                var a = AudioItem(media: m, start: at, sourceDuration: min(m.duration, total - at))
                a.volume = 0.7
                if at + a.duration >= total - 0.01 { a.fadeOut = min(1, a.duration / 2) }
                p.audios.append(a)
                at += m.duration
            }
        }
    }
}
