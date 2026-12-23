import SwiftUI

/// The timeline. The playhead stays centred and the tracks slide under it.
struct TrackView: View {
    @Bindable var model: EditorModel
    @Binding var addingMedia: Bool
    @State private var scale = 60.0
    @State private var pinchBase: Double?
    @State private var scrubBase: Double?
    @State private var glide: Task<Void, Never>?
    @State private var moving: (id: UUID, dx: Double)?
    @State private var trimBase: Project?

    private let small = 30.0, tall = 56.0, gap = 5.0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            VStack(spacing: 0) {
                ruler(w).frame(height: 22)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: gap) {
                        main(w).frame(height: tall)
                        lanes(model.project.overlays, w, lane: \.lane, height: 42) { o, x, hi in
                            block(.overlay(o.id), x, hi, o.start, o.duration, 42, Theme.raised) { strip(o, x, hi, start: o.start, height: 42) }
                        }
                        lanes(model.project.texts, w, lane: \.lane, height: small) { t, x, hi in
                            block(.text(t.id), x, hi, t.start, t.duration, small, t.isCaption ? Theme.text.opacity(0.75) : Theme.text) { label(t.isSticker ? "face.smiling" : t.isCaption ? "captions.bubble" : "textformat", t.text) }
                        }
                        lanes(model.project.effects, w, lane: \.lane, height: small) { e, x, hi in
                            block(.effect(e.id), x, hi, e.start, e.duration, small, Theme.effect) { label(e.kind == .adjust ? "slider.horizontal.3" : e.kind == .look ? "camera.filters" : "sparkles", e.name) }
                        }
                        lanes(model.project.audios, w, lane: \.lane, height: 36) { a, x, hi in
                            block(.audio(a.id), x, hi, a.start, a.duration, 36, Theme.audio) { wave(a, x, hi) }
                        }
                        Color.clear.frame(height: 8)
                    }
                    .padding(.top, 6)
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
    }

    private func x(_ t: Double, _ w: Double) -> Double { w / 2 + (t - model.playhead) * scale }

    private var scrub: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in
                guard moving == nil, trimBase == nil, pinchBase == nil else { return }
                if scrubBase == nil {
                    guard abs(v.translation.width) > abs(v.translation.height) else { return }
                    glide?.cancel()
                    scrubBase = model.playhead + v.translation.width / scale
                }
                model.scrub(to: scrubBase! - v.translation.width / scale)
            }
            .onEnded { v in
                guard scrubBase != nil else { return }
                scrubBase = nil
                var speed = -v.velocity.width / scale
                guard abs(speed) > 0.8 else { return }
                glide = Task {
                    while abs(speed) > 0.05, !Task.isCancelled {
                        model.scrub(to: model.playhead + speed / 60)
                        speed *= 0.93
                        try? await Task.sleep(for: .milliseconds(16))
                    }
                }
            }
    }

    private func ruler(_ w: Double) -> some View {
        let step = [0.1, 0.25, 0.5, 1, 2, 5, 10, 30, 60].first { $0 * scale >= 52 } ?? 120
        let play = model.playhead, end = model.duration, s = scale, beats = model.beats
        return Canvas { c, size in
            var n = max(0, ((play - w / 2 / s) / step).rounded(.down))
            while n * step <= min(play + w / 2 / s, end + step) {
                let x = w / 2 + (n * step - play) * s
                c.draw(Text(step < 1 ? String(format: "%.2g", n * step) : String(format: "%d:%02d", Int(n * step) / 60, Int(n * step) % 60))
                    .font(.system(size: 10).monospacedDigit()).foregroundStyle(Theme.dim), at: CGPoint(x: x, y: size.height / 2))
                c.fill(Path(ellipseIn: CGRect(x: x + step * s / 2 - 1, y: size.height / 2 - 1, width: 2, height: 2)), with: .color(Theme.dim))
                n += 1
            }
            for b in beats {
                let x = w / 2 + (b - play) * s
                if x > 0, x < w { c.fill(Path(ellipseIn: CGRect(x: x - 2, y: size.height - 5, width: 4, height: 4)), with: .color(.yellow)) }
            }
        }
        .accessibilityHidden(true)
    }

    private func lanes<T: Identifiable, V: View>(_ items: [T], _ w: Double, lane: KeyPath<T, Int>, height: Double, @ViewBuilder _ content: @escaping (T, Double, Double) -> V) -> some View where T.ID == UUID {
        let used = Array(Set(items.map { $0[keyPath: lane] })).sorted()
        return ForEach(used, id: \.self) { n in
            ZStack(alignment: .topLeading) {
                Color.clear.frame(width: w, height: height)
                ForEach(items.filter { $0[keyPath: lane] == n }) { item in content(item, 0, w) }
            }
            .frame(width: w, height: height)
        }
    }

    private func label(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 4) { Image(systemName: icon); Text(text).lineLimit(1) }
            .font(.caption2.weight(.medium)).foregroundStyle(.white).padding(.horizontal, 7)
    }

    private func main(_ w: Double) -> some View {
        let placed = model.project.placed
        return ZStack(alignment: .topLeading) {
            Color.clear.frame(width: w, height: tall)
            ForEach(placed, id: \.clip.id) { p in
                block(.clip(p.clip.id), 0, w, p.start, p.duration, tall, Theme.raised) { strip(p.clip, 0, w, start: p.start, height: tall) }
            }
            ForEach(placed.dropLast(), id: \.clip.id) { p in
                let at = x(p.end - p.overlapOut / 2, w)
                if at > -20, at < w + 20, moving == nil {
                    Button { model.selection = nil; model.panel = .transition(p.clip.id) } label: {
                        Image(systemName: p.clip.transition == nil ? "plus" : "rectangle.righthalf.inset.filled.arrow.right")
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                            .frame(width: 24, height: 24).background(p.clip.transition == nil ? .white : Theme.accent, in: .rect(cornerRadius: 6))
                            .frame(width: 40, height: 44)
                    }
                    .buttonStyle(.plain).offset(x: at - 20, y: tall / 2 - 22).accessibilityLabel("Transition")
                }
            }
            Button { addingMedia = true } label: {
                Image(systemName: "plus").font(.title3.bold()).foregroundStyle(.black).frame(width: 44, height: 44).background(.white, in: .rect(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .offset(x: min(max(x(model.project.mainDuration, w) + 14, 0), w - 54), y: (tall - 44) / 2)
            .accessibilityLabel("Add media")
        }
    }

    // MARK: Item blocks

    private func isSelected(_ s: Selection) -> Bool { model.selection == s }

    @ViewBuilder
    private func block<V: View>(_ s: Selection, _: Double, _ w: Double, _ start: Double, _ duration: Double, _ height: Double, _ color: Color, @ViewBuilder _ content: () -> V) -> some View {
        let dx = moving?.id == s.id ? moving!.dx : 0
        let lo = max(x(start, w) + dx, -40), hi = min(x(start + duration, w) + dx, w + 40)
        if hi - lo > 1 {
            content()
                .frame(width: max(hi - lo - 1.5, 1), height: height, alignment: .leading)
                .background(color)
                .clipShape(.rect(cornerRadius: 6))
                .overlay { if isSelected(s) { RoundedRectangle(cornerRadius: 6).strokeBorder(.white, lineWidth: 2) } }
                .opacity(moving?.id == s.id ? 0.75 : 1)
                .contentShape(.rect)
                .onTapGesture { model.selection = isSelected(s) ? nil : s; model.panel = nil }
                .gesture(move(s, start, duration))
                .overlay(alignment: .leading) { if isSelected(s), x(start, w) > -30 { handle(s, leading: true, height) } }
                .overlay(alignment: .trailing) { if isSelected(s), x(start + duration, w) < w + 30 { handle(s, leading: false, height) } }
                .offset(x: lo)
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

    /// Filmstrip. Only the visible part is drawn, so long clips cost no more than short ones.
    private func strip(_ c: Clip, _: Double, _ w: Double, start: Double, height: Double) -> some View {
        let origin = x(start, w), lo = max(origin, -40), s = scale, d = c.duration
        let tile = max(height * min(max(c.media.aspect, 0.5), 1.8), 24)
        let _ = model.previews.version
        let first = max(0, Int((lo - origin) / tile)), last = min(Int(d * s / tile), first + Int((w + 80) / tile) + 1)
        let images = (first...max(first, last)).map { n in (n, model.previews.thumb(c.media, at: c.sourceStart + c.sourceOffset(at: (Double(n) + 0.5) * tile / s))) }
        let keys = c.keyframes.map(\.t)
        return Canvas { g, size in
            for (n, image) in images {
                let r = CGRect(x: origin + Double(n) * tile - lo, y: 0, width: tile, height: size.height)
                guard let image else { continue }
                let k = max(r.width / Double(image.width), r.height / Double(image.height)), iw = Double(image.width) * k, ih = Double(image.height) * k
                var clip = g
                clip.clip(to: Path(r))
                clip.draw(Image(decorative: image, scale: 1), in: CGRect(x: r.midX - iw / 2, y: r.midY - ih / 2, width: iw, height: ih))
            }
            for t in keys {
                let p = CGPoint(x: origin + t * s - lo, y: size.height / 2)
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

    private func wave(_ a: AudioItem, _: Double, _ w: Double) -> some View {
        let origin = x(a.start, w), lo = max(origin, -40), s = scale
        let _ = model.previews.version
        let peaks = model.previews.wave(a.media) ?? []
        return Canvas { g, size in
            var path = Path()
            for px in stride(from: 0.0, to: size.width, by: 3) {
                let i = Int((a.sourceStart + (px + lo - origin) / s * a.speed) * 40)
                guard peaks.indices.contains(i) else { continue }
                let h = max(1.5, Double(peaks[i]) * a.volume * size.height * 0.8)
                path.addRect(CGRect(x: px, y: size.height - h, width: 2, height: h))
            }
            g.fill(path, with: .color(.white.opacity(0.55)))
            for b in a.beats {
                let p = origin + (a.start + (b - a.sourceStart) / a.speed - a.start) * s - lo
                if p > 0, p < size.width { g.fill(Path(ellipseIn: CGRect(x: p - 2, y: 3, width: 4, height: 4)), with: .color(.yellow)) }
            }
        }
        .overlay(alignment: .topLeading) { label(a.voice == nil ? "music.note" : "waveform.badge.mic", a.media.name.isEmpty ? "Sound" : a.media.name).padding(.top, 3) }
    }
}
