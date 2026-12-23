import SwiftUI

/// The timeline. The playhead stays centred and the tracks slide under it.
struct TrackView: View {
    let model: EditorModel
    @Binding var addingMedia: Bool
    @State private var scale = 60.0
    @State private var pinchBase: Double?
    @State private var scrubBase: Double?
    @State private var glide = Ticker()
    /// An item is being moved or trimmed, so the timeline itself must stay put.
    @State private var held = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            VStack(spacing: 0) {
                Slide(model: model, scale: scale, width: w) { Ruler(model: model, scale: scale, width: w, anchor: $0) }.frame(width: w, height: 22, alignment: .leading)
                ScrollView(.vertical, showsIndicators: false) {
                    Slide(model: model, scale: scale, width: w) { Tracks(model: model, scale: scale, width: w, anchor: $0, held: $held) }
                        .overlay(alignment: .topLeading) { AddButton(model: model, scale: scale, width: w) { addingMedia = true } }
                        .frame(width: w, alignment: .topLeading)
                        .frame(minHeight: max(geo.size.height - 24, 0), alignment: .top)
                        .contentShape(.rect)
                        .onTapGesture { model.selection = nil; model.panel = nil }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .simultaneousGesture(scrub)
            .simultaneousGesture(MagnifyGesture()
                .onChanged { v in
                    pinchBase = pinchBase ?? scale
                    scale = min(max(pinchBase! * v.magnification, 8), 400)
                }
                .onEnded { _ in pinchBase = nil })
            .overlay(alignment: .top) {
                Capsule().fill(.white).frame(width: 2).frame(maxHeight: .infinity).shadow(radius: 2).allowsHitTesting(false)
            }
        }
        .clipped()
        .background(Theme.back)
        .sensoryFeedback(.selection, trigger: model.selection)
        .onDisappear { glide.stop() }
    }

    private var scrub: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in
                guard !held, pinchBase == nil else { return }
                if scrubBase == nil {
                    guard abs(v.translation.width) > abs(v.translation.height) else { return }
                    glide.stop()
                    scrubBase = model.playhead + v.translation.width / scale
                }
                model.scrub(to: scrubBase! - v.translation.width / scale)
            }
            .onEnded { v in
                guard scrubBase != nil else { return }
                scrubBase = nil
                var speed = -v.velocity.width / scale
                guard abs(speed) > 0.8 else { return }
                glide.start { dt in
                    guard !model.playing else { return false }
                    model.scrub(to: model.playhead + speed * dt)
                    speed *= exp(-4.4 * dt)
                    return abs(speed) > 0.05 && model.playhead > 0 && model.playhead < model.duration
                }
            }
    }
}

/// Moves its content with the playhead. The content covers half a screen more on each side and is
/// redrawn only when that runs out, so a step costs one offset however full the timeline is.
private struct Slide<Content: View & Equatable>: View {
    let model: EditorModel
    let scale: Double, width: Double
    let content: (Double) -> Content
    @Environment(\.displayScale) private var pixels
    var body: some View {
        let page = max(width / 2 / scale, 0.01), anchor = (model.playhead / page).rounded() * page
        // Whole pixels only: on a fraction of one, SwiftUI redraws every waveform and label at each step.
        content(anchor).equatable().offset(x: ((anchor - model.playhead) * scale * pixels).rounded() / pixels)
    }
}

private struct AddButton: View {
    let model: EditorModel
    let scale: Double, width: Double
    let add: () -> Void
    /// Away while a main clip is selected: it would sit on that clip's trim handle.
    private var hidden: Bool { if case .clip = model.selection { true } else { false } }
    var body: some View {
        Button(action: add) {
            Image(systemName: "plus").font(.title3.bold()).foregroundStyle(.black).frame(width: 44, height: 44).background(.white, in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .offset(x: min(max(width / 2 + (model.mainDuration - model.playhead) * scale + 14, 0), width - 54), y: 12)
        .opacity(hidden ? 0 : 1).allowsHitTesting(!hidden).accessibilityHidden(hidden)
        .animation(.easeOut(duration: 0.15), value: hidden)
        .accessibilityLabel("Add media")
    }
}

private struct Ruler: View, Equatable {
    let model: EditorModel
    let scale: Double, width: Double, anchor: Double
    nonisolated static func == (a: Self, b: Self) -> Bool { a.scale == b.scale && a.width == b.width && a.anchor == b.anchor }

    var body: some View {
        let step = [0.1, 0.25, 0.5, 1, 2, 5, 10, 30, 60].first { $0 * scale >= 52 } ?? 120
        let from = anchor - width / scale, to = anchor + width / scale, end = model.duration, s = scale, beats = model.beats
        Canvas { c, size in
            var n = max(0, (from / step).rounded(.down))
            while n * step <= min(to, end + step) {
                let x = (n * step - from) * s
                c.draw(Text(step < 1 ? String(format: "%.2g", n * step) : String(format: "%d:%02d", Int(n * step) / 60, Int(n * step) % 60))
                    .font(.system(size: 10).monospacedDigit()).foregroundStyle(Theme.dim), at: CGPoint(x: x, y: size.height / 2))
                c.fill(Path(ellipseIn: CGRect(x: x + step * s / 2 - 1, y: size.height / 2 - 1, width: 2, height: 2)), with: .color(Theme.dim))
                n += 1
            }
            for b in beats where b > from && b < to { c.fill(Path(ellipseIn: CGRect(x: (b - from) * s - 2, y: size.height - 5, width: 4, height: 4)), with: .color(.yellow)) }
        }
        .frame(width: width * 2).offset(x: -width / 2)
        .accessibilityHidden(true)
    }
}

/// Every track, laid out around `anchor` seconds.
private struct Tracks: View, Equatable {
    let model: EditorModel
    let scale: Double, width: Double, anchor: Double
    @Binding var held: Bool
    @State private var moving: (id: UUID, dx: Double)?
    @State private var trimBase: Project?
    nonisolated static func == (a: Self, b: Self) -> Bool { a.scale == b.scale && a.width == b.width && a.anchor == b.anchor }

    private let small = 30.0, tall = 56.0, gap = 5.0

    var body: some View {
        VStack(alignment: .leading, spacing: gap) {
            main
            lanes(model.outline.overlays, lane: \.lane, height: 42) { o in
                block(.overlay(o.id), o.start, o.duration, 42, Theme.raised) { lo in Strip(previews: model.previews, clip: o, start: x(o.start) - lo, width: width * 2 + 80, scale: scale, height: 42) }
            }
            lanes(model.outline.texts, lane: \.lane, height: small) { t in
                block(.text(t.id), t.start, t.duration, small, t.isCaption ? Theme.text.opacity(0.75) : Theme.text) { _ in ItemLabel(icon: t.isSticker ? "face.smiling" : t.isCaption ? "captions.bubble" : "textformat", text: t.text) }
            }
            lanes(model.outline.effects, lane: \.lane, height: small) { e in
                block(.effect(e.id), e.start, e.duration, small, Theme.effect) { _ in ItemLabel(icon: e.kind == .adjust ? "slider.horizontal.3" : e.kind == .look ? "camera.filters" : "sparkles", text: e.name) }
            }
            lanes(model.outline.audios, lane: \.lane, height: 36) { a in
                block(.audio(a.id), a.start, a.duration, 36, Theme.audio) { lo in Wave(previews: model.previews, item: a, start: x(a.start) - lo, scale: scale) }
            }
            Color.clear.frame(height: 8)
        }
        .padding(.top, 6)
        .frame(width: width, alignment: .topLeading)
        .onChange(of: moving == nil && trimBase == nil) { _, free in held = !free }
    }

    private func x(_ t: Double) -> Double { width / 2 + (t - anchor) * scale }
    private var left: Double { -width / 2 - 40 }
    private var right: Double { width * 1.5 + 40 }

    private func lanes<T: Identifiable, V: View>(_ items: [T], lane: KeyPath<T, Int>, height: Double, @ViewBuilder _ content: @escaping (T) -> V) -> some View where T.ID == UUID {
        let used = Array(Set(items.map { $0[keyPath: lane] })).sorted()
        return ForEach(used, id: \.self) { n in
            ZStack(alignment: .topLeading) {
                Color.clear.frame(width: width, height: height)
                ForEach(items.filter { $0[keyPath: lane] == n }) { content($0) }
            }
            .frame(width: width, height: height, alignment: .topLeading)
        }
    }

    private var main: some View {
        let placed = model.outline.placed
        return ZStack(alignment: .topLeading) {
            Color.clear.frame(width: width, height: tall)
            ForEach(placed, id: \.clip.id) { p in
                block(.clip(p.clip.id), p.start, p.duration, tall, Theme.raised) { lo in Strip(previews: model.previews, clip: p.clip, start: x(p.start) - lo, width: width * 2 + 80, scale: scale, height: tall) }
            }
            ForEach(placed.dropLast(), id: \.clip.id) { p in
                let at = x(p.end - p.overlapOut / 2)
                if at > left, at < right, moving == nil {
                    Button { model.selection = nil; model.panel = .transition(p.clip.id) } label: {
                        Image(systemName: p.clip.transition == nil ? "plus" : "rectangle.righthalf.inset.filled.arrow.right")
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                            .frame(width: 24, height: 24).background(p.clip.transition == nil ? .white : Theme.accent, in: .rect(cornerRadius: 6))
                            .frame(width: 40, height: 44)
                    }
                    .buttonStyle(.plain).offset(x: at - 20, y: tall / 2 - 22).accessibilityLabel("Transition")
                }
            }
        }
        .frame(width: width, height: tall, alignment: .topLeading)
    }

    // MARK: Item blocks

    private func isSelected(_ s: Selection) -> Bool { model.selection == s }

    /// `content` gets the x position its left edge ends up at.
    @ViewBuilder
    private func block<V: View>(_ s: Selection, _ start: Double, _ duration: Double, _ height: Double, _ color: Color, @ViewBuilder _ content: (Double) -> V) -> some View {
        let dx = moving?.id == s.id ? moving!.dx : 0
        let a = x(start), b = x(start + duration), lo = max(a, left), hi = min(b, right)
        if hi - lo > 1 {
            content(lo)
                .frame(width: max(hi - lo - 1.5, 1), height: height, alignment: .leading)
                .background(color)
                .clipShape(.rect(cornerRadius: 6))
                .overlay { if isSelected(s) { RoundedRectangle(cornerRadius: 6).strokeBorder(.white, lineWidth: 2) } }
                .opacity(moving?.id == s.id ? 0.75 : 1)
                .contentShape(.rect)
                .onTapGesture { model.selection = isSelected(s) ? nil : s; model.panel = nil }
                .gesture(move(s, start, duration))
                .overlay(alignment: .leading) { if isSelected(s), a > left { handle(s, leading: true, height) } }
                .overlay(alignment: .trailing) { if isSelected(s), b < right { handle(s, leading: false, height) } }
                .offset(x: lo + dx)
                .zIndex(isSelected(s) ? 2 : 0)
        }
    }

    private func handle(_ s: Selection, leading: Bool, _ height: Double) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: leading ? 6 : 0, bottomLeadingRadius: leading ? 6 : 0, bottomTrailingRadius: leading ? 0 : 6, topTrailingRadius: leading ? 0 : 6)
            .fill(.white).frame(width: 14, height: height)
            .overlay(Capsule().fill(.black.opacity(0.6)).frame(width: 2.5, height: 14))
            .frame(width: 34, height: height + 10).contentShape(.rect)
            .offset(x: leading ? -22 : 22)
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in
                    if trimBase == nil { trimBase = model.project; model.holdRefresh = true; model.pause() }
                    trim(s, leading: leading, by: v.translation.width / scale)
                }
                .onEnded { _ in trimBase = nil; model.holdRefresh = false })
            .accessibilityLabel(leading ? "Trim start" : "Trim end")
    }

    private func snap(_ t: Double, ignoring id: UUID) -> Double {
        let p = model.project
        var marks = [0, model.playhead] + model.beats
        for c in p.placed where c.clip.id != id { marks += [c.start, c.end] }
        for i in p.texts where i.id != id { marks += [i.start, i.end] }
        for i in p.audios where i.id != id { marks += [i.start, i.end] }
        guard let near = marks.min(by: { abs($0 - t) < abs($1 - t) }), abs(near - t) * scale < 8 else { return t }
        return near
    }

    private func trim(_ s: Selection, leading: Bool, by d: Double) {
        guard let base = trimBase else { return }
        let id = s.id
        model.change("trim\(id)\(leading)") { p in
            /// New clip after moving one edge, limited to the media that exists.
            func trimmed(_ c: Clip) -> Clip {
                var n = c
                let rate = c.isImage ? 1 : c.sourceDuration / max(c.duration, 0.001)
                if c.isImage {
                    n.sourceDuration = max(0.1, c.sourceDuration + (leading ? -d : d))
                    return n
                }
                if leading {
                    let by = min(max(d * rate, -c.sourceStart), c.sourceDuration - 0.1 * rate)
                    n.sourceStart += by; n.sourceDuration -= by
                } else {
                    n.sourceDuration = min(max(c.sourceDuration + d * rate, 0.1 * rate), max(c.media.duration - c.sourceStart, 0.1))
                }
                return n
            }
            switch s {
            case .clip:
                if let i = p.clips.firstIndex(where: { $0.id == id }), let c = base.clips.first(where: { $0.id == id }) { p.clips[i] = trimmed(c) }
            case .overlay:
                if let i = p.overlays.firstIndex(where: { $0.id == id }), let c = base.overlays.first(where: { $0.id == id }) {
                    var n = trimmed(c)
                    if leading { n.start = max(0, c.start + c.duration - n.duration) }
                    p.overlays[i] = n
                }
            case .text:
                if let i = p.texts.firstIndex(where: { $0.id == id }), let c = base.texts.first(where: { $0.id == id }) {
                    if leading {
                        let a = min(max(snap(c.start + d, ignoring: id), 0), c.end - 0.2)
                        p.texts[i].start = a; p.texts[i].duration = c.end - a
                    } else { p.texts[i].duration = max(0.2, snap(c.end + d, ignoring: id) - c.start) }
                }
            case .effect:
                if let i = p.effects.firstIndex(where: { $0.id == id }), let c = base.effects.first(where: { $0.id == id }) {
                    if leading {
                        let a = min(max(snap(c.start + d, ignoring: id), 0), c.end - 0.2)
                        p.effects[i].start = a; p.effects[i].duration = c.end - a
                    } else { p.effects[i].duration = max(0.2, snap(c.end + d, ignoring: id) - c.start) }
                }
            case .audio:
                if let i = p.audios.firstIndex(where: { $0.id == id }), let c = base.audios.first(where: { $0.id == id }) {
                    if leading {
                        let by = min(max((snap(c.start + d, ignoring: id) - c.start) * c.speed, -min(c.sourceStart, c.start * c.speed)), c.sourceDuration - 0.1)
                        p.audios[i].start = c.start + by / c.speed; p.audios[i].sourceStart = c.sourceStart + by; p.audios[i].sourceDuration = c.sourceDuration - by
                    } else {
                        p.audios[i].sourceDuration = min(max((snap(c.end + d, ignoring: id) - c.start) * c.speed, 0.1), c.media.duration - c.sourceStart)
                    }
                }
            }
        }
    }

    private func move(_ s: Selection, _ start: Double, _ duration: Double) -> some Gesture {
        LongPressGesture(minimumDuration: 0.28).sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .onChanged { v in
                if case .second(true, let d) = v { moving = (s.id, Double(d?.translation.width ?? 0)); model.selection = s; model.panel = nil }
            }
            .onEnded { v in
                defer { moving = nil }
                guard case .second(true, let drag?) = v else { return }
                let target = start + drag.translation.width / scale, id = s.id
                if case .clip = s {
                    let mid = target + duration / 2
                    let i = model.project.placed.first { mid < $0.start + $0.duration / 2 }?.index ?? model.project.clips.count
                    model.moveMain(id, to: i)
                    return
                }
                var at = snap(target, ignoring: id)
                if at == target { let e = snap(target + duration, ignoring: id); at = e - duration }
                at = max(0, at)
                let shift = Int((-drag.translation.height / 36).rounded())
                model.change { p in
                    func lane(_ own: Int, _ others: [(Int, Double, Double)]) -> Int {
                        let r = at..<(at + max(duration, 0.05)), want = max(0, own - shift)
                        let used = others.map { (lane: $0.0, range: $0.1..<($0.1 + max($0.2, 0.05))) }
                        return used.contains { $0.lane == want && $0.range.overlaps(r) } ? Project.freeLane(r, in: used) : want
                    }
                    switch s {
                    case .overlay: if let i = p.overlays.firstIndex(where: { $0.id == id }) {
                        p.overlays[i].start = at; p.overlays[i].lane = lane(p.overlays[i].lane, p.overlays.filter { $0.id != id }.map { ($0.lane, $0.start, $0.duration) }) }
                    case .text: if let i = p.texts.firstIndex(where: { $0.id == id }) {
                        p.texts[i].start = at; p.texts[i].lane = lane(p.texts[i].lane, p.texts.filter { $0.id != id }.map { ($0.lane, $0.start, $0.duration) }) }
                    case .audio: if let i = p.audios.firstIndex(where: { $0.id == id }) {
                        p.audios[i].start = at; p.audios[i].lane = lane(p.audios[i].lane, p.audios.filter { $0.id != id }.map { ($0.lane, $0.start, $0.duration) }) }
                    case .effect: if let i = p.effects.firstIndex(where: { $0.id == id }) {
                        p.effects[i].start = at; p.effects[i].lane = lane(p.effects[i].lane, p.effects.filter { $0.id != id }.map { ($0.lane, $0.start, $0.duration) }) }
                    case .clip: break
                    }
                }
            }
    }
}

private struct ItemLabel: View {
    let icon: String, text: String
    var body: some View {
        HStack(spacing: 4) { Image(systemName: icon); Text(text).lineLimit(1) }
            .font(.caption2.weight(.medium)).foregroundStyle(.white).padding(.horizontal, 7)
    }
}

/// Filmstrip. Only the part near the screen is drawn, so long clips cost no more than short ones.
private struct Strip: View {
    let previews: MediaPreviews
    let clip: Clip
    /// Where the clip starts relative to this view, zero or left of it, and how much width can be on show.
    let start: Double, width: Double, scale: Double, height: Double

    var body: some View {
        let c = clip, s = scale, d = c.duration, origin = start
        let tile = max(height * min(max(c.media.aspect, 0.5), 1.8), 24)
        let _ = previews.version
        let first = max(0, Int(-origin / tile)), last = min(Int(d * s / tile), first + Int(width / tile) + 1)
        let images = (first...max(first, last)).map { n in (n, previews.thumb(c.media, at: c.sourceStart + c.sourceOffset(at: (Double(n) + 0.5) * tile / s))) }
        let keys = c.keyframes.map(\.t)
        Canvas { g, size in
            for (n, image) in images {
                let r = CGRect(x: origin + Double(n) * tile, y: 0, width: tile, height: size.height)
                guard let image else { continue }
                let k = max(r.width / Double(image.width), r.height / Double(image.height)), iw = Double(image.width) * k, ih = Double(image.height) * k
                var clip = g
                clip.clip(to: Path(r))
                clip.draw(Image(decorative: image, scale: 1), in: CGRect(x: r.midX - iw / 2, y: r.midY - ih / 2, width: iw, height: ih))
            }
            for t in keys {
                let p = CGPoint(x: origin + t * s, y: size.height / 2)
                g.fill(Path { $0.move(to: CGPoint(x: p.x, y: p.y - 6)); $0.addLine(to: CGPoint(x: p.x + 6, y: p.y)); $0.addLine(to: CGPoint(x: p.x, y: p.y + 6)); $0.addLine(to: CGPoint(x: p.x - 6, y: p.y)); $0.closeSubpath() }, with: .color(Theme.accent))
            }
        }
        .overlay(alignment: .topLeading) {
            HStack(spacing: 4) {
                if c.speedCurve != nil || c.speed != 1 { Text(c.speedCurve?.name ?? String(format: "%.1fx", c.speed)) }
                if c.volume == 0, c.media.hasAudio { Image(systemName: "speaker.slash.fill") }
                if c.forward != nil { Image(systemName: "backward.fill") }
                if c.look != nil { Image(systemName: "camera.filters") }
            }
            .font(.system(size: 9, weight: .semibold)).padding(.horizontal, 4).padding(.vertical, 2).background(.black.opacity(0.5), in: .rect(cornerRadius: 4)).padding(3)
            .opacity(c.speedCurve != nil || c.speed != 1 || (c.volume == 0 && c.media.hasAudio) || c.forward != nil || c.look != nil ? 1 : 0)
        }
    }
}

private struct Wave: View {
    let previews: MediaPreviews
    let item: AudioItem
    let start: Double, scale: Double

    var body: some View {
        let a = item, s = scale, origin = start
        let _ = previews.version
        let peaks = previews.wave(a.media) ?? []
        Canvas { g, size in
            var path = Path()
            for px in stride(from: 0.0, to: size.width, by: 3) {
                let i = Int((a.sourceStart + (px - origin) / s * a.speed) * 40)
                guard peaks.indices.contains(i) else { continue }
                let h = max(1.5, Double(peaks[i]) * a.volume * size.height * 0.8)
                path.addRect(CGRect(x: px, y: size.height - h, width: 2, height: h))
            }
            g.fill(path, with: .color(.white.opacity(0.55)))
            for b in a.beats {
                let p = origin + (b - a.sourceStart) / a.speed * s
                if p > 0, p < size.width { g.fill(Path(ellipseIn: CGRect(x: p - 2, y: 3, width: 4, height: 4)), with: .color(.yellow)) }
            }
        }
        .overlay(alignment: .topLeading) { ItemLabel(icon: a.voice == nil ? "music.note" : "waveform.badge.mic", text: a.media.name.isEmpty ? "Sound" : a.media.name).padding(.top, 3) }
    }
}
