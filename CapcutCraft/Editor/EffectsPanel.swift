import SwiftUI

/// One row of the mixer: what it adds, and which effects can fill it.
struct MixSlot: Identifiable {
    var id: String, icon: String, groups: [String]
    static let all = [
        MixSlot(id: "Move", icon: "video", groups: ["Camera", "Parallax", "3D", "Beat"]), MixSlot(id: "Blur", icon: "aqi.medium", groups: ["Blur"]),
        MixSlot(id: "Exposure", icon: "sun.max", groups: ["Exposure"]), MixSlot(id: "Light", icon: "rays", groups: ["Light", "Neon", "Sparkle"]),
        MixSlot(id: "Overlay", icon: "square.3.layers.3d", groups: ["Overlays", "Weather", "Film", "Frames"]), MixSlot(id: "Bend", icon: "water.waves", groups: ["Distort", "Split", "Glitch", "Tape and TV"]),
        MixSlot(id: "Colour", icon: "camera.filters", groups: ["Looks", "Colour", "Black and white"]),
    ]
    /// Single effects only, so a mix stays as simple as it looks.
    func names(photo: Bool) -> [String] {
        groups.filter { !(photo && EffectRecipes.moving.contains($0)) }.flatMap { g in
            g == "Looks" ? Look.all.map(\.name).filter { EffectTemplates.index[$0] == nil } : EffectTemplates.all.filter { $0.category == g && $0.steps.count == 1 }.map(\.name)
        }
    }
    func owns(_ layer: String) -> Bool {
        if groups.contains("Looks"), Look.byName[layer] != nil, EffectTemplates.index[layer] == nil { return true }
        return EffectTemplates.index[layer].map { groups.contains($0.category) } ?? false
    }
}

/// Effects over the video: a library that plays, a mixer that stacks several, and the controls of the chosen one.
struct EffectsPanel: View {
    @Bindable var model: EditorModel
    @State private var tab = 0
    @State private var category = ""
    @State private var search = ""
    @State private var searching = false
    @State private var slot = "Move"

    private var item: EffectItem? { model.selectedEffect.flatMap { $0.kind == .effect ? $0 : nil } }
    private var categories: [String] { EffectTemplates.categories.filter { !(model.isPhoto && EffectRecipes.moving.contains($0)) } }

    var body: some View {
        VStack(spacing: 8) {
            PanelTabs(items: ["Browse", "Mix", "Adjust"], tab: $tab, searching: tab == 0 ? $searching : nil).padding(.horizontal, 16)
            switch tab {
            case 0: browse
            case 1: mix
            default: adjust
            }
        }
        .onAppear {
            if category.isEmpty { category = item.flatMap { EffectTemplates.index[$0.name]?.category }.flatMap { categories.contains($0) ? $0 : nil } ?? model.lastEffects }
            if !categories.contains(category) { category = categories[0] }
            if item?.tuning?.layers != nil { tab = 1 }
        }
        .onChange(of: category) { model.lastEffects = category }
        .onChange(of: searching) { if !searching { search = "" } }
    }

    // MARK: Browse

    @ViewBuilder private var browse: some View {
        if searching { SearchField(text: $search, prompt: "Search \(EffectTemplates.all.count) effects").padding(.horizontal, 16) }
        else { ChipRow(items: categories, selected: category) { category = $0 }.padding(.horizontal, 16) }
        let found = search.isEmpty ? EffectTemplates.all.filter { $0.category == category } : EffectTemplates.all.filter { categories.contains($0.category) && "\($0.name) \($0.category)".localizedCaseInsensitiveContains(search) }
        TileGrid(id: search.isEmpty ? category : search) {
            NoneTile(on: item == nil) { if item != nil { model.deleteSelected(); model.panel = .effects } }
            ForEach(found) { t in
                EffectTile(model: model, name: t.name, on: item?.name == t.name && item?.tuning?.layers == nil) { model.addLayer(.effect, t.name); model.showEffect() }
            }
        } empty: { found.isEmpty ? "Nothing matches “\(search)”." : nil }
    }

    // MARK: Mix

    private var layers: [EffectLayer] { item.map { $0.tuning?.layers ?? [EffectLayer(name: $0.name, amount: $0.amount)] } ?? [] }

    private func set(_ new: [EffectLayer], play: Bool = true) {
        guard !new.isEmpty else { model.deleteSelected(); model.panel = .effects; return }
        func rank(_ l: EffectLayer) -> Int { MixSlot.all.firstIndex { $0.owns(l.name) } ?? MixSlot.all.count }
        let sorted = new.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        if item != nil {
            model.editEffect(play ? nil : "mix") { e in
                if e.tuning?.layers == nil { e.amount = 0.7 }
                e.name = "My mix"
                e.tuning = e.tuning ?? EffectTuning()
                e.tuning?.layers = sorted
            }
        } else { model.addLayer(.effect, "My mix", layers: sorted) }
        if play { model.showEffect() }
    }

    private var mix: some View {
        let s = MixSlot.all.first { $0.id == slot } ?? MixSlot.all[0], now = layers, mine = now.first { s.owns($0.name) }
        return VStack(spacing: 8) {
            SlotRow(slots: MixSlot.all, chosen: { s in now.first { s.owns($0.name) }?.name }, slot: $slot)
            if let mine { SliderRow(title: "Strength", value: mine.amount, range: 0.1...1, reset: 0.7) { v in set(now.map { $0.name == mine.name ? EffectLayer(name: $0.name, amount: v) : $0 }, play: false) }.padding(.horizontal, 16) }
            TileGrid(id: s.id) {
                NoneTile(on: mine == nil) { if mine != nil { set(now.filter { !s.owns($0.name) }) } }
                ForEach(s.names(photo: model.isPhoto), id: \.self) { n in
                    EffectTile(model: model, name: n, on: mine?.name == n) { set(now.filter { !s.owns($0.name) } + [EffectLayer(name: n, amount: mine?.amount ?? 0.7)]) }
                }
            } empty: { nil }
        }
    }

    // MARK: Adjust

    private func tune(_ key: String?, _ f: @escaping (inout EffectTuning) -> Void) {
        model.editEffect(key) { e in var t = e.tuning ?? EffectTuning(); f(&t); e.tuning = t }
    }

    @ViewBuilder private var adjust: some View {
        if let e = item {
            let t = e.tuning ?? EffectTuning(), steps = EffectTemplates.steps(e.name, mix: t.layers), uses = EffectTemplates.uses(steps)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(e.name).font(.subheadline.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 8)
                        Chip(title: "Reset", on: false) { model.editEffect { $0.amount = 0.7; $0.tuning = t.layers.map { EffectTuning(layers: $0) } } }
                        Chip(title: "Delete", on: false) { model.deleteSelected() }
                    }.probe("row effect buttons")
                    if uses.contains("k") { SliderRow(title: "Strength", value: e.amount, range: 0.05...1, reset: 0.7) { v in model.editEffect("amount") { $0.amount = v } } }
                    if !model.isPhoto {
                        reach(e)
                        if uses.contains("t"), !t.once { SliderRow(title: "Repeats every", value: t.loop, range: 0.5...12, reset: 3, format: { String(format: "%.1fs", $0) }) { v in tune("loop") { $0.loop = (v * 10).rounded() / 10 } } }
                        if uses.contains("L") {
                            Toggle("One slow move over the whole length", isOn: Binding(get: { t.once }, set: { v in tune(nil) { $0.once = v }; model.showEffect() })).font(.caption).tint(Theme.accent).frame(minHeight: 36).probe("row once")
                        }
                    }
                    if uses.contains("d") { DirectionRow(angle: t.angle ?? steps.first { EffectTemplates.uses($0.name).contains("d") }?.angle ?? 0) { v in tune("angle") { $0.angle = v } } }
                    if uses.contains("s") { SliderRow(title: "Size", value: t.size ?? steps.first { EffectTemplates.uses($0.name).contains("s") }?.variant ?? 0.2, range: 0.02...0.5, reset: 0.16) { v in tune("size") { $0.size = v } } }
                    if uses.contains("p") {
                        SliderRow(title: "Focus across", value: t.point?[0] ?? 0, range: -0.5...0.5, reset: 0) { v in tune("point") { $0.point = [v, $0.point?[1] ?? 0] } }
                        SliderRow(title: "Focus down", value: t.point?[1] ?? 0, range: -0.5...0.5, reset: 0) { v in tune("point") { $0.point = [$0.point?[0] ?? 0, v] } }
                        Text("Or drag the ring on the picture.").font(.caption2).foregroundStyle(Theme.dim)
                    }
                    let own = colours(steps)
                    if uses.contains("a") { ColorRow(title: "Colour", value: t.color ?? own.a) { c in tune("ca") { $0.color = c } } }
                    if uses.contains("b") { ColorRow(title: uses.contains("a") ? "Second colour" : "Colour", value: t.second ?? own.b) { c in tune("cb") { $0.second = c } } }
                    if uses.contains("m") { Text("Follows the people in the picture. Without anyone in view it treats everything as background.").font(.caption2).foregroundStyle(Theme.dim) }
                }.padding(.horizontal, 16).padding(.bottom, 14)
            }
        } else {
            VStack(spacing: 10) {
                Text("Choose an effect first. Its strength, speed, direction, focus point and colours are changed here.").font(.subheadline).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
                Chip(title: "Browse effects", on: true) { tab = 0 }
            }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func colours(_ steps: [EffectTemplate.Step]) -> (a: RGBA, b: RGBA) {
        let a = steps.first { EffectTemplates.uses($0.name).contains("a") }, b = steps.first { EffectTemplates.uses($0.name).contains("b") }
        return (a.flatMap { $0.color ?? Kernels.info[$0.name]?.a } ?? .white, b.flatMap { $0.second ?? Kernels.info[$0.name]?.b } ?? .white)
    }

    private func reach(_ e: EffectItem) -> some View {
        let under = model.project.placed.last { model.playhead >= $0.start - 0.001 }
        let clip = under.map { abs($0.start - e.start) < 0.02 && abs($0.duration - e.duration) < 0.02 } ?? false
        return HStack(spacing: 8) {
            Text("Covers").font(.caption).foregroundStyle(Theme.dim).frame(width: 78, alignment: .leading)
            Chip(title: "Whole video", on: e.whole == true) { model.setReach(.whole) }
            Chip(title: "This clip", on: e.whole != true && clip) { model.setReach(.clip) }
            Chip(title: "3 seconds", on: e.whole != true && !clip && abs(e.duration - 3) < 0.02) { model.setReach(.short) }
        }.probe("row reach")
    }
}

/// The change from one clip to the next: a library, a mixer and controls, like effects.
struct TransitionPanel: View {
    @Bindable var model: EditorModel
    let id: UUID
    @State private var tab = 0
    @State private var category = "Basic"
    @State private var search = ""
    @State private var searching = false
    @State private var slot = "Move"
    private static let slots = [MixSlot(id: "Move", icon: "rectangle.2.swap", groups: [])] + MixSlot.all.filter { ["Blur", "Exposure", "Light", "Overlay", "Bend", "Colour"].contains($0.id) }

    private var now: TransitionRef? { model.clip(id)?.transition }
    private func set(_ key: String?, _ t: TransitionRef?, play: Bool = true) {
        model.change(key.map { $0 + id.uuidString }) { p in if let i = p.clips.firstIndex(where: { $0.id == id }) { p.clips[i].transition = t } }
        if play, t != nil { show() }
    }
    private func show() {
        guard let p = model.project.placed.first(where: { $0.clip.id == id }) else { return }
        model.sample(from: p.end - p.overlapOut - 0.7, for: p.overlapOut + 1.4)
    }
    private func change(_ key: String, _ f: (inout TransitionRef) -> Void) {
        guard var t = now else { return }
        f(&t)
        set(key, t, play: false)
    }
    /// A new choice starts with its own direction and colours, at the length that was set.
    private func choose(_ name: String, _ layers: [EffectLayer]? = nil) { set(nil, TransitionRef(name: name, duration: now?.duration ?? 0.8, layers: layers)) }

    var body: some View {
        VStack(spacing: 8) {
            PanelTabs(items: ["Browse", "Mix", "Adjust"], tab: $tab, searching: tab == 0 ? $searching : nil).padding(.horizontal, 16)
            switch tab {
            case 0: browse
            case 1: mix
            default: adjust
            }
        }
        .onAppear {
            if let t = now, let c = TransitionTemplates.index[t.name]?.category { category = c }
            if now?.layers != nil { tab = 1 }
        }
        .onChange(of: searching) { if !searching { search = "" } }
    }

    @ViewBuilder private var browse: some View {
        if searching { SearchField(text: $search, prompt: "Search \(TransitionTemplates.all.count) transitions").padding(.horizontal, 16) }
        else { ChipRow(items: TransitionTemplates.categories, selected: category) { category = $0 }.padding(.horizontal, 16) }
        let found = search.isEmpty ? TransitionTemplates.all.filter { $0.category == category } : TransitionTemplates.all.filter { "\($0.name) \($0.category)".localizedCaseInsensitiveContains(search) }
        TileGrid(id: search.isEmpty ? category : search) {
            NoneTile(on: now == nil) { set(nil, nil) }
            ForEach(found) { t in CutTile(model: model, id: id, cut: TransitionRef(name: t.name), title: t.name, on: now?.name == t.name && now?.layers == nil) { choose(t.name) } }
        } empty: { found.isEmpty ? "Nothing matches “\(search)”." : nil }
    }

    private var layers: [EffectLayer] { now.map { $0.layers ?? [EffectLayer(name: $0.name, amount: $0.amount ?? 0.7)] } ?? [] }
    private var mix: some View {
        let s = Self.slots.first { $0.id == slot } ?? Self.slots[0], move = layers.first, rest = Array(layers.dropFirst()), isMove = s.id == "Move", mine = isMove ? move : rest.first { s.owns($0.name) }
        func put(_ m: EffectLayer?, _ over: [EffectLayer], play: Bool = true) {
            var t = now ?? TransitionRef(name: "My mix", duration: 0.8)
            t.name = "My mix"; t.amount = nil
            t.layers = [m ?? EffectLayer(name: "Dissolve")] + over
            set(play ? nil : "mix", t, play: play)
        }
        return VStack(spacing: 8) {
            SlotRow(slots: Self.slots, chosen: { s in s.id == "Move" ? move?.name : rest.first { s.owns($0.name) }?.name }, slot: $slot)
            if let mine { SliderRow(title: "Strength", value: mine.amount, range: 0.1...1, reset: 0.7) { v in
                let new = EffectLayer(name: mine.name, amount: v)
                put(isMove ? new : move, rest.map { !isMove && $0.name == mine.name ? new : $0 }, play: false)
            }.padding(.horizontal, 16) }
            TileGrid(id: s.id) {
                if !isMove { NoneTile(on: mine == nil) { if mine != nil { put(move, rest.filter { !s.owns($0.name) }) } } }
                ForEach(isMove ? TransitionTemplates.all.filter { $0.steps.count == 1 }.map(\.name) : s.names(photo: false), id: \.self) { n in
                    let cut = isMove ? TransitionRef(name: n) : TransitionRef(name: "mix", layers: [move ?? EffectLayer(name: "Dissolve"), EffectLayer(name: n)])
                    CutTile(model: model, id: id, cut: cut, title: n, on: mine?.name == n) {
                        let new = EffectLayer(name: n, amount: mine?.amount ?? 0.7)
                        if isMove { put(new, rest) } else { put(move, rest.filter { !s.owns($0.name) } + [new]) }
                    }
                }
            } empty: { nil }
        }
    }

    @ViewBuilder private var adjust: some View {
        let cuts = model.project.placed.dropLast().map(\.clip.id), at = cuts.firstIndex(of: id) ?? 0
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("Cut \(at + 1) of \(cuts.count)").font(.subheadline.weight(.medium))
                    Spacer(minLength: 8)
                    if cuts.count > 1 {
                        Chip(title: "Previous", on: false) { model.panel = .transition(cuts[max(at - 1, 0)]) }.disabled(at == 0).opacity(at == 0 ? 0.4 : 1)
                        Chip(title: "Next", on: false) { model.panel = .transition(cuts[min(at + 1, cuts.count - 1)]) }.disabled(at >= cuts.count - 1).opacity(at >= cuts.count - 1 ? 0.4 : 1)
                    }
                }.probe("row cut")
                if let t = now {
                    let uses = TransitionTemplates.uses(t), steps = TransitionTemplates.steps(t), info = steps.first.flatMap { $0.isDrawn ? Kernels.info[Kernels.key($0.name)] : nil }
                    SliderRow(title: "Length", value: t.duration, range: 0.1...3, reset: 0.8, format: { String(format: "%.1fs", $0) }) { v in change("tr") { $0.duration = v } }
                    if uses.contains("k") { SliderRow(title: "Strength", value: t.amount ?? 0.7, range: 0.05...1, reset: 0.7) { v in change("ts") { $0.amount = v } } }
                    // The number is the side the next clip comes from; the arrow shows the way things move.
                    if uses.contains("d") { DirectionRow(angle: (t.angle ?? steps.first { $0.angle != nil }?.angle ?? 0) + 180) { v in change("ta") { $0.angle = (v + 180).truncatingRemainder(dividingBy: 360) } } }
                    if uses.contains("a") { ColorRow(title: "Colour", value: t.color ?? steps.first { $0.color != nil }?.color ?? info?.a ?? .white) { c in change("tc") { $0.color = c } } }
                    if uses.contains("b") { ColorRow(title: uses.contains("a") ? "Second colour" : "Colour", value: t.second ?? steps.first { $0.second != nil }?.second ?? info?.b ?? .white) { c in change("td") { $0.second = c } } }
                    HStack(spacing: 8) {
                        Chip(title: "Play", on: true) { show() }
                        if cuts.count > 1 { Chip(title: "Use on every cut", on: false) { model.change { p in for i in p.clips.indices.dropLast() { p.clips[i].transition = t } } } }
                        Chip(title: "Remove", on: false) { set(nil, nil) }
                    }.probe("row cut buttons")
                } else { Text("This cut has no transition yet. Pick one under Browse, or build your own under Mix.").font(.subheadline).foregroundStyle(Theme.dim) }
            }.padding(.horizontal, 16).padding(.bottom, 14)
        }
    }
}

// MARK: Parts

struct PanelTabs: View {
    let items: [String]
    @Binding var tab: Int
    var searching: Binding<Bool>?
    var body: some View {
        HStack(spacing: 10) {
            Picker("Section", selection: $tab) { ForEach(items.indices, id: \.self) { Text(items[$0]).tag($0) } }.pickerStyle(.segmented)
            if let s = searching {
                Button { s.wrappedValue.toggle() } label: { Image(systemName: s.wrappedValue ? "xmark" : "magnifyingglass").font(.body.weight(.medium)).foregroundStyle(s.wrappedValue ? Theme.accent : .white).frame(width: 40, height: 34).background(Theme.raised, in: .rect(cornerRadius: 9)) }
                    .buttonStyle(.plain).accessibilityLabel(s.wrappedValue ? "Close search" : "Search")
            }
        }.probe("row tabs")
    }
}

/// Four moving tiles across, more on wide screens.
struct TileGrid<V: View>: View {
    let id: String
    @ViewBuilder let tiles: () -> V
    let empty: () -> String?
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            if let e = empty() { Text(e).font(.footnote).foregroundStyle(Theme.dim).padding(.top, 8) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80, maximum: 130), spacing: 8)], spacing: 10) { tiles() }.padding(.horizontal, 16).padding(.bottom, 14)
        }.id(id)
    }
}

/// The choices of a mix side by side, each with what is in it.
private struct SlotRow: View {
    let slots: [MixSlot]
    let chosen: (MixSlot) -> String?
    @Binding var slot: String
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(slots) { s in
                    let name = chosen(s), on = s.id == slot
                    Button { slot = s.id } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(s.id, systemImage: s.icon).font(.footnote.weight(.medium)).labelStyle(.titleAndIcon)
                            Text(name ?? "None").font(.caption2).foregroundStyle(name == nil ? Theme.dim : Theme.accent).lineLimit(1)
                        }
                        .padding(.horizontal, 12).frame(minWidth: 84, minHeight: 46, alignment: .leading)
                        .background(Theme.raised, in: .rect(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Theme.accent : .clear, lineWidth: 1.5))
                    }.buttonStyle(.plain).accessibilityLabel("\(s.id), \(name ?? "none")").accessibilityAddTraits(on ? .isSelected : [])
                }
            }.padding(.horizontal, 16)
        }.frame(height: 48).probe("row slots")
    }
}

/// A direction as an arrow that turns, set by a slider.
struct DirectionRow: View {
    /// Degrees, anticlockwise from the right.
    let angle: Double
    let set: (Double) -> Void
    var body: some View {
        let a = (angle.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        HStack(spacing: 10) {
            Text("Direction").font(.caption).foregroundStyle(Theme.dim).frame(width: 78, alignment: .leading)
            ForEach([180.0, 90, 0, 270], id: \.self) { d in
                Button { set(d) } label: { Image(systemName: "arrow.right").rotationEffect(.degrees(-d)).font(.footnote.weight(.bold)).foregroundStyle(abs(a - d) < 1 ? .black : .white).frame(width: 34, height: 34).background(abs(a - d) < 1 ? Theme.accent : Theme.raised, in: .circle) }
                    .buttonStyle(.plain).accessibilityLabel([180.0: "Left", 90: "Up", 0: "Right", 270: "Down"][d]!)
            }
            Slider(value: Binding(get: { a }, set: { v in let near = (v / 45).rounded() * 45; set(abs(v - near) < 5 ? near.truncatingRemainder(dividingBy: 360) : v) }), in: 0...360).accessibilityLabel("Direction").accessibilityValue("\(Int(a)) degrees")
            Image(systemName: "arrow.right").rotationEffect(.degrees(-a)).foregroundStyle(Theme.accent).frame(width: 24)
        }.frame(minHeight: 40).probe("row direction")
    }
}

private struct NoneTile: View {
    let on: Bool, action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Theme.raised.aspectRatio(MovingPreview.cell.width / MovingPreview.cell.height, contentMode: .fit).overlay { Image(systemName: "circle.slash").font(.title3).foregroundStyle(Theme.dim) }
                    .clipShape(.rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(on ? Theme.accent : .clear, lineWidth: 2.5))
                Text("None").font(.caption2).foregroundStyle(on ? Theme.accent : .white)
            }
        }.buttonStyle(.plain)
    }
}

/// A looping picture of an effect on the clip under the playhead.
struct EffectTile: View {
    let model: EditorModel
    let name: String, on: Bool, action: () -> Void
    var body: some View {
        let photo = model.isPhoto
        MovingTile(title: name, on: on, seconds: photo ? 0 : MovingPreview.seconds, action: action) {
            let s = await model.previewSource()
            let key = MovingPreview.key(effect: name, nil, s)
            if let hit = MovingPreview.cached(key) { return hit }
            return await PreviewQueue.draw { MovingPreview.effect(name, moving: !photo, from: s) }
        }
    }
}

/// A looping picture of a transition between the two clips it sits between.
struct CutTile: View {
    let model: EditorModel
    let id: UUID, cut: TransitionRef, title: String, on: Bool, action: () -> Void
    var body: some View {
        MovingTile(title: title, on: on, seconds: MovingPreview.cutSeconds, version: "\(cut.layers?.first?.name ?? "")", action: action) {
            let (a, b) = await model.previewSources(cut: id)
            let key = MovingPreview.key(cut: cut, a, b)
            if let hit = MovingPreview.cached(key) { return hit }
            return await PreviewQueue.draw { MovingPreview.cut(cut, from: a, to: b) }
        }
    }
}

struct MovingTile: View {
    let title: String, on: Bool
    /// Zero shows a still.
    let seconds: Double
    var version = ""
    let action: () -> Void
    let draw: () async -> CGImage?
    @State private var sheet: CGImage?
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Color(white: 0.16).aspectRatio(MovingPreview.cell.width / MovingPreview.cell.height, contentMode: .fit)
                    .overlay { if let sheet { LoopPicture(sheet: sheet, seconds: seconds, still: calm) } }
                    .clipShape(.rect(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(on ? Theme.accent : .clear, lineWidth: 2.5))
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(on ? Theme.accent : .white)
            }
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
        .task(id: title + version) {
            guard let made = await draw(), !Task.isCancelled else { return }
            sheet = made
            #if DEBUG
            SelfTest.tiles += 1
            #endif
        }
    }
}

/// Steps through the pictures of a sheet. Core Animation does it alone, so a full list costs the app nothing while it moves.
private struct LoopPicture: UIViewRepresentable {
    let sheet: CGImage, seconds: Double, still: Bool

    final class Loop: UIView {
        private var shown: CGImage?
        func show(_ sheet: CGImage, _ seconds: Double, _ still: Bool) {
            guard shown !== sheet else { return }
            shown = sheet
            layer.contents = sheet
            layer.removeAnimation(forKey: "loop")
            let across = Double(sheet.width) / MovingPreview.cell.width, down = Double(sheet.height) / MovingPreview.cell.height
            let cells = (0..<Int(across * down)).map { CGRect(x: Double($0 % Int(across)) / across, y: Double($0 / Int(across)) / down, width: 1 / across, height: 1 / down) }
            layer.contentsRect = cells[min(8, cells.count - 1)]
            guard cells.count > 1, !still else { return }
            let a = CAKeyframeAnimation(keyPath: "contentsRect")
            a.values = cells.map { NSValue(cgRect: $0) }
            a.calculationMode = .discrete
            a.duration = seconds
            a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            // Tiles that arrive at different moments still move together.
            a.timeOffset = CACurrentMediaTime().truncatingRemainder(dividingBy: seconds)
            layer.add(a, forKey: "loop")
        }
    }
    func makeUIView(context: Context) -> Loop {
        let v = Loop()
        v.isUserInteractionEnabled = false
        v.layer.contentsGravity = .resize
        v.layer.minificationFilter = .linear
        return v
    }
    func updateUIView(_ v: Loop, context: Context) { v.show(sheet, seconds, still) }
}
