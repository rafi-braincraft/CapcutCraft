import SwiftUI

/// What someone picked in the Templates tab. Their clips are chosen next.
enum TemplateChoice {
    case style(EditStyle, title: String), effect(String), cut(String), text(TextTemplate)

    /// Starts a project from this choice.
    func apply(to media: [MediaRef], in p: inout Project) async throws {
        if case .style(let s, let title) = self {
            try await s.apply(to: media, title: title, in: &p)
            p.name = s.name
            return
        }
        p.clips = media.map { Clip(media: $0, sourceDuration: $0.kind == .image ? 3 : $0.duration) }
        switch self {
        case .style: break
        case .effect(let n):
            p.name = n
            p.effects = [EffectItem(name: n, start: 0, duration: p.duration, whole: true)]
        case .cut(let n):
            p.name = n
            // One video is cut in the middle, so there is a change to see.
            if p.clips.count == 1, p.clips[0].media.kind == .video, p.clips[0].sourceDuration > 2 {
                let half = p.clips[0].sourceDuration / 2
                var second = p.clips[0]
                second.id = UUID()
                second.sourceStart += half
                second.sourceDuration -= half
                p.clips[0].sourceDuration = half
                p.clips.append(second)
            }
            for n2 in p.clips.indices.dropLast() { p.clips[n2].transition = TransitionRef(name: n, duration: 0.8) }
        case .text(let d):
            p.name = d.name
            p.texts = d.items(in: p, at: 0, length: min(4, p.duration))
        }
    }

    /// What the editor shows first.
    func first(in p: Project) -> (Selection?, Panel?) {
        switch self {
        case .style: (nil, nil)
        case .effect: (p.effects.first.map { .effect($0.id) }, .effects)
        case .cut: (nil, p.clips.count > 1 ? .transition(p.clips[0].id) : nil)
        case .text(let d): (p.texts.indices.contains(d.main) ? .text(p.texts[d.main].id) : nil, nil)
        }
    }
}

/// The Templates tab: whole edits, effects, transitions and text designs. Choosing one asks for clips, then opens the editor on it.
struct TemplatesView: View {
    let pick: (TemplateChoice) -> Void
    @State private var section = 0
    @State private var title = ""
    @State private var search = ""
    @State private var groups = ["All", EffectTemplates.categories[0], TransitionTemplates.categories[0], TextTemplates.categories[0]]

    private var categories: [String] {
        switch section {
        case 0: ["All"] + VideoTemplates.categories
        case 1: EffectTemplates.categories
        case 2: TransitionTemplates.categories
        default: TextTemplates.categories
        }
    }
    private func found<T>(_ all: [T], _ category: (T) -> String, _ words: (T) -> String) -> [T] {
        all.filter { search.isEmpty ? groups[section] == "All" || category($0) == groups[section] : words($0).localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        let hints = ["Pick one and add your clips. You get a finished cut you can still change.", "Pick an effect and add a clip. It covers the whole video, and you can change or stack effects after.",
                     "Pick a transition and add two or more clips. It goes on every cut.", "Pick a design and add a clip. The words stay yours to change."]
        let counts = [EditStyle.all.count, EffectTemplates.all.count, TransitionTemplates.all.count, TextTemplates.all.count], kinds = ["video templates", "effects", "transitions", "text designs"]
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Templates").font(.largeTitle.bold()).id("top")
                    Picker("Kind", selection: $section) { Text("Videos").tag(0); Text("Effects").tag(1); Text("Transitions").tag(2); Text("Text").tag(3) }.pickerStyle(.segmented)
                    Text(hints[section]).font(.subheadline).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                    SearchField(text: $search, prompt: "Search \(counts[section]) \(kinds[section])")
                    if search.isEmpty { ChipRow(items: categories, selected: groups[section]) { groups[section] = $0 } }
                    tiles
                }.padding(18)
            }
            .onChange(of: section) { search = ""; reader.scrollTo("top", anchor: .top) }
        }
        .background(Theme.back.ignoresSafeArea()).scrollDismissesKeyboard(.immediately)
    }

    @ViewBuilder private var tiles: some View {
        switch section {
        case 0:
            let list = found(EditStyle.all, \.category) { "\($0.name) \($0.category) \($0.blurb)" }
            TextField("Your title (optional)", text: $title).padding(14).background(Theme.raised, in: .rect(cornerRadius: 12))
            nothing(list.isEmpty)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 16) {
                ForEach(list) { s in Button { pick(.style(s, title: title)) } label: { StyleCard(style: s) }.buttonStyle(.plain) }
            }
        case 1:
            let list = found(EffectTemplates.all, \.category) { "\($0.name) \($0.category)" }
            nothing(list.isEmpty)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 12) {
                ForEach(list) { t in
                    MovingTile(title: t.name, on: false, seconds: MovingPreview.seconds) { pick(.effect(t.name)) } draw: {
                        await PreviewQueue.draw { MovingPreview.cached(MovingPreview.key(effect: t.name, nil, MovingPreview.sample)) ?? MovingPreview.effect(t.name, from: MovingPreview.sample) }
                    }
                }
            }
        case 2:
            let list = found(TransitionTemplates.all, \.category) { "\($0.name) \($0.category)" }
            nothing(list.isEmpty)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 12) {
                ForEach(list) { t in
                    MovingTile(title: t.name, on: false, seconds: MovingPreview.cutSeconds) { pick(.cut(t.name)) } draw: {
                        await PreviewQueue.draw {
                            let r = TransitionRef(name: t.name)
                            return MovingPreview.cached(MovingPreview.key(cut: r, MovingPreview.sample, MovingPreview.sampleNext)) ?? MovingPreview.cut(r, from: MovingPreview.sample, to: MovingPreview.sampleNext)
                        }
                    }
                }
            }
        default:
            let list = found(TextTemplates.all, \.category) { "\($0.name) \($0.category) \($0.lines.map(\.text).joined(separator: " "))" }
            nothing(list.isEmpty)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 12) {
                ForEach(list) { d in Button { pick(.text(d)) } label: { DesignSwatch(design: d) }.buttonStyle(.plain) }
            }
        }
    }

    @ViewBuilder private func nothing(_ empty: Bool) -> some View { if empty { Text("Nothing matches “\(search)”.").font(.footnote).foregroundStyle(Theme.dim) } }
}
