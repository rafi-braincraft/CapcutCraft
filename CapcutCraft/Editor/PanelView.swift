import AVFoundation
import Speech
import SwiftUI

struct PanelView: View {
    @Bindable var model: EditorModel
    let panel: Panel
    @State private var group = 0
    @State private var draft = ""
    @State private var adjustKey = AdjustKey.exposure
    @State private var band = 0
    @State private var picked: Set<Int> = []
    @State private var locale = Locale.current.identifier
    @State private var voice: String?
    @State private var rate = 0.5
    @State private var tab = 0
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Button { typing = false; model.panel = nil; if model.project.isPhoto, model.selection == nil { model.selection = model.project.clips.first.map { .clip($0.id) } } } label: {
                    Image(systemName: "checkmark").font(.body.bold()).frame(width: 48, height: 40)
                }.buttonStyle(.plain).accessibilityLabel("Done")
            }
            .padding(.leading, 16).padding(.trailing, 6)
            ScrollView(.vertical, showsIndicators: false) { content.padding(.horizontal, 16).padding(.bottom, 14).frame(maxWidth: .infinity, alignment: .leading) }
        }
        .frame(height: panel == .transcript || panel == .textStyle ? 330 : 262)
        .background(Theme.raised.opacity(0.55))
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private var title: String {
        switch panel {
        case .canvas: "Canvas"
        case .background: "Background"
        case .effects: "Effects"
        case .looks: "Looks"
        case .adjust, .hsl, .curves: "Adjust"
        case .text: "Text"
        case .textStyle: "Text style"
        case .stickers: "Stickers"
        case .captions: "Captions"
        case .transcript: "Edit by transcript"
        case .speech: "Text to speech"
        case .sounds: "Built-in sounds"
        case .speed: "Speed"
        case .volume: "Volume"
        case .animate: "Animate"
        case .mask: "Mask"
        case .blend: "Blend"
        case .chroma: "Chroma key"
        case .crop: "Crop"
        case .transform: "Transform"
        case .keyframes: "Keyframes"
        case .voice: "Voice effects"
        case .transition: "Transition"
        case .layer: "Layer"
        }
    }

    @ViewBuilder private var content: some View {
        switch panel {
        case .canvas: canvas
        case .background: background
        case .effects: effects
        case .looks: looks
        case .adjust, .hsl, .curves: adjust
        case .text: text
        case .textStyle: if let t = model.selectedText { style(t.style) { k, f in model.editText(k) { f(&$0.style) } } }
        case .stickers: stickers
        case .captions: captions
        case .transcript: transcript
        case .speech: speech
        case .sounds: Flow(spacing: 8) { ForEach(AudioLab.sounds, id: \.self) { n in Chip(title: n, on: false) { model.addSound(n) } } }
        case .speed: speed
        case .volume: volume
        case .animate: animate
        case .mask: mask
        case .blend: blend
        case .chroma: chroma
        case .crop: crop
        case .transform: transform
        case .keyframes: keyframes
        case .voice:
            VStack(alignment: .leading, spacing: 10) {
                Flow(spacing: 8) { ForEach(AudioLab.voices, id: \.self) { n in Chip(title: n, on: model.selectedAudio?.voice == n) { model.applyVoice(n) } } }
                Text("Effects stack. Use undo to go back.").font(.caption).foregroundStyle(Theme.dim)
            }
        case .transition(let id): transition(id)
        case .layer: EmptyView()
        }
    }

    private func groups(_ names: [String]) -> some View {
        ChipRow(items: names, selected: names[min(group, names.count - 1)]) { n in group = names.firstIndex(of: n) ?? 0 }
    }

    // MARK: Canvas

    private var canvas: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 66), spacing: 10)], spacing: 10) {
            ForEach(CanvasRatio.allCases, id: \.self) { r in
                let on = model.project.ratio == r, a = r.value ?? 1
                Button { model.change { $0.ratio = r } } label: {
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3).strokeBorder(on ? Theme.accent : Theme.dim, style: StrokeStyle(lineWidth: 2, dash: r == .original ? [3] : []))
                            .frame(width: 34 * min(a, 1.4) / max(1, a / 1.4 * 0.9), height: 34 / max(a, 1)).frame(height: 38)
                        Text(r.rawValue).font(.caption2)
                    }.foregroundStyle(on ? Theme.accent : .white).frame(maxWidth: .infinity, minHeight: 64)
                }.buttonStyle(.plain)
            }
        }
    }

    private var background: some View {
        VStack(alignment: .leading) {
            ColorRow(title: "Colour", value: model.project.background.color) { c in model.change { $0.background.color = c; $0.background.blur = 0 } }
            SliderRow(title: "Blur clip", value: model.project.background.blur, range: 0...1, reset: 0) { v in model.change("bg") { $0.background.blur = v } }
            Text("Shows wherever the clip doesn't fill the canvas.").font(.caption).foregroundStyle(Theme.dim)
        }
    }

    // MARK: Colour and effects

    private var effects: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let e = model.selectedEffect, e.kind == .effect { SliderRow(title: "Amount", value: e.amount, range: 0.05...1, reset: 0.7) { v in model.editEffect("amount") { $0.amount = v } } }
            groups(Effects.groups.map(\.0))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 8) {
                ForEach(Effects.groups[min(group, Effects.groups.count - 1)].1, id: \.self) { n in
                    Tile(model: model, title: n, on: model.selectedEffect?.name == n) { Effects.apply(n, to: $0, time: 0.12, amount: 0.8) } action: { model.addLayer(.effect, n) }
                }
            }
        }
    }

    private var looks: some View {
        let names = NSOrderedSet(array: Look.all.map(\.group)).array as! [String]
        let clip = model.selectedClip, layer = model.selectedEffect
        let current = clip != nil ? clip?.look : layer?.name
        return VStack(alignment: .leading, spacing: 10) {
            if current != nil {
                SliderRow(title: "Strength", value: clip?.lookAmount ?? layer?.amount ?? 1, range: 0...1, reset: 1) { v in
                    if clip != nil { model.editClip("look") { $0.lookAmount = v } } else { model.editEffect("look") { $0.amount = v } }
                }
            }
            HStack {
                if clip?.look != nil { Chip(title: "Remove look", on: false) { model.editClip { $0.look = nil } } }
                groups(names)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 8)], spacing: 8) {
                ForEach(Look.all.filter { $0.group == names[min(group, names.count - 1)] }, id: \.name) { l in
                    Tile(model: model, title: l.name, on: current == l.name) { ColorEngine.look($0, l.name, 1) } action: {
                        if clip != nil { model.editClip { $0.look = l.name } } else { model.addLayer(.look, l.name) }
                    }
                }
            }
            if clip != nil, !model.project.isPhoto, model.project.clips.count > 1, clip?.look != nil {
                Button("Apply to all clips") { let l = clip?.look, a = clip?.lookAmount ?? 1; model.change { p in for i in p.clips.indices { p.clips[i].look = l; p.clips[i].lookAmount = a } } }
                    .font(.footnote.weight(.medium)).tint(Theme.accent).frame(minHeight: 36)
            }
        }
    }

    private var adjustments: Adjustments { model.selectedClip?.adjust ?? model.selectedEffect?.adjust ?? Adjustments() }
    private func setAdjust(_ key: String?, _ f: (inout Adjustments) -> Void) {
        if model.selectedClip != nil { model.editClip(key) { f(&$0.adjust) } } else { model.editEffect(key) { f(&$0.adjust) } }
    }

    private var adjust: some View {
        let a = adjustments
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Section", selection: $tab) { Text("Basic").tag(0); Text("Colours").tag(1); Text("Curve").tag(2) }.pickerStyle(.segmented)
                Button("Reset") { setAdjust(nil) { $0 = Adjustments() } }.font(.footnote).tint(Theme.accent).disabled(a.isIdentity)
            }
            if tab == 0 {
                SliderRow(title: adjustKey.title, value: a[adjustKey], range: adjustKey.isPositiveOnly ? 0...1 : -1...1, reset: 0) { v in setAdjust(adjustKey.rawValue) { $0[adjustKey] = v } }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 66))], spacing: 8) {
                    ForEach(AdjustKey.allCases, id: \.self) { k in
                        Button { adjustKey = k } label: {
                            VStack(spacing: 4) {
                                Image(systemName: k.icon).font(.system(size: 18)).frame(height: 24)
                                Text(k.title).font(.caption2).lineLimit(1).minimumScaleFactor(0.8)
                                Circle().fill(a[k] != 0 ? Theme.accent : .clear).frame(width: 4, height: 4)
                            }.foregroundStyle(k == adjustKey ? Theme.accent : .white).frame(maxWidth: .infinity, minHeight: 52)
                        }.buttonStyle(.plain)
                    }
                }
            } else if tab == 1 {
                HStack {
                    ForEach(0..<8, id: \.self) { n in
                        Button { band = n } label: {
                            Circle().fill(Color(hue: ColorEngine.hslCenters[n] / 360, saturation: 0.8, brightness: 0.95)).frame(width: 26, height: 26)
                                .overlay(Circle().strokeBorder(.white, lineWidth: band == n ? 3 : 0)).frame(maxWidth: .infinity, minHeight: 40)
                        }.buttonStyle(.plain).accessibilityLabel(["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"][n])
                    }
                }
                SliderRow(title: "Hue", value: a.hsl[band].hue, range: -1...1, reset: 0) { v in setAdjust("h\(band)") { $0.hsl[band].hue = v } }
                SliderRow(title: "Saturation", value: a.hsl[band].saturation, range: -1...1, reset: 0) { v in setAdjust("s\(band)") { $0.hsl[band].saturation = v } }
                SliderRow(title: "Lightness", value: a.hsl[band].lightness, range: -1...1, reset: 0) { v in setAdjust("l\(band)") { $0.hsl[band].lightness = v } }
            } else {
                CurveEditor(points: a.curve) { p in setAdjust("curve") { $0.curve = p } }.frame(height: 160)
            }
        }
    }

    // MARK: Text

    private var text: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let t = model.selectedText {
                if t.isSticker { stickers } else {
                    TextField("Enter text", text: Binding(get: { t.text }, set: { v in model.editText("type") { $0.text = v; if $0.isCaption { $0.words = [] } } }), axis: .vertical)
                        .lineLimit(1...4).padding(12).background(Theme.raised, in: .rect(cornerRadius: 10)).focused($typing)
                    ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { ForEach(TextPreset.all) { p in presetButton(p, t) } } }
                    Button { model.panel = .textStyle } label: { Label("Fonts, colours and outline", systemImage: "textformat").font(.footnote.weight(.medium)).frame(minHeight: 40) }.tint(Theme.accent)
                }
            }
        }
        .onAppear { if model.selectedText?.text == "Your text" { typing = true } }
    }

    private func presetButton(_ p: TextPreset, _ t: TextItem) -> some View {
        Button {
            let caption = t.isCaption
            model.change { q in for i in q.texts.indices where q.texts[i].id == t.id || (caption && q.texts[i].isCaption) { let size = q.texts[i].style.size; q.texts[i].style = p.style; q.texts[i].style.size = size } }
        } label: { PresetSwatch(style: p.style) }.buttonStyle(.plain).accessibilityLabel(p.id)
    }

    private func style(_ s: TextStyle, _ set: @escaping (String?, (inout TextStyle) -> Void) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(TextRenderer.fonts, id: \.self) { f in
                        Button { set(nil) { $0.font = f } } label: {
                            Text(f.split(separator: "-").first.map(String.init) ?? f).font(Font(TextRenderer.font(TextStyle(font: f), 15))).lineLimit(1).fixedSize()
                                .padding(.horizontal, 12).frame(height: 38).background(s.font == f ? Theme.accent : Theme.raised, in: .rect(cornerRadius: 9)).foregroundStyle(s.font == f ? .black : .white)
                        }.buttonStyle(.plain)
                    }
                }
            }
            HStack(spacing: 8) {
                toggle("bold", s.bold) { set(nil) { $0.bold.toggle() } }
                toggle("italic", s.italic) { set(nil) { $0.italic.toggle() } }
                toggle("underline", s.underline) { set(nil) { $0.underline.toggle() } }
                Spacer()
                ForEach(TextAlign.allCases, id: \.self) { a in toggle("text.align" + a.rawValue, s.align == a) { set(nil) { $0.align = a } } }
            }
            SliderRow(title: "Size", value: s.size, range: 0.02...0.4, reset: 0.08) { v in set("size") { $0.size = v } }
            ColorRow(title: "Colour", value: s.color) { c in set("c") { $0.color = c } }
            ColorRow(title: "Outline", value: s.strokeColor) { c in set("sc") { $0.strokeColor = c; if $0.strokeWidth == 0 { $0.strokeWidth = 0.3 } } }
            SliderRow(title: "Outline", value: s.strokeWidth, range: 0...1, reset: 0) { v in set("sw") { $0.strokeWidth = v } }
            ColorRow(title: "Background", value: s.background, clear: true) { c in set("bg") { $0.background = c } }
            SliderRow(title: "Shadow", value: s.shadow, range: 0...1, reset: 0) { v in set("sh") { $0.shadow = v } }
            ColorRow(title: "Glow", value: s.glowColor) { c in set("gc") { $0.glowColor = c; if $0.glow == 0 { $0.glow = 0.7 } } }
            SliderRow(title: "Glow", value: s.glow, range: 0...1, reset: 0) { v in set("gl") { $0.glow = v } }
            SliderRow(title: "Curve", value: s.curve, range: -330...330, reset: 0, format: { "\(Int($0))°" }) { v in set("cv") { $0.curve = v } }
            SliderRow(title: "Letters", value: s.letterSpacing, range: -0.1...0.8, reset: 0) { v in set("ls") { $0.letterSpacing = v } }
            SliderRow(title: "Lines", value: s.lineSpacing, range: -0.4...1, reset: 0) { v in set("li") { $0.lineSpacing = v } }
            if model.selectedText?.isCaption == true {
                Button("Apply to all captions") { model.change { p in for i in p.texts.indices where p.texts[i].isCaption { p.texts[i].style = s } } }.font(.footnote.weight(.medium)).tint(Theme.accent).frame(minHeight: 40)
            }
        }
    }

    private func toggle(_ icon: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: icon).frame(width: 42, height: 38).background(on ? Theme.accent : Theme.raised, in: .rect(cornerRadius: 9)).foregroundStyle(on ? .black : .white) }.buttonStyle(.plain)
    }

    private static let emoji = "😀😂🥹😍🥳😎🤩😴🤯😱🥶😈👻💀🤖👀👋👍👏🙌🙏💪🫶❤️🧡💛💚💙💜🖤💔💯💥✨⭐️🌟🔥🎉🎊🎁🎂🎈🏆🥇⚽️🏀🎮🎧🎵🎬📸📍✈️🚗🏝️🏔️🌅🌈☀️🌙⛈️❄️🌊🌸🌹🌻🍀🍎🍓🍕🍔🍜🍣🍩☕️🍹🐶🐱🐻🦊🐼🦄🐝🦋✅❌❓❗️⬆️➡️⬇️⬅️💬💡💰🛒🔔⏰".map(String.init)
    private var stickers: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 46))], spacing: 6) {
            ForEach(Self.emoji, id: \.self) { e in
                Button { if model.selectedText?.isSticker == true, panel == .text { model.editText { $0.text = e } } else { model.addText(e, style: TextStyle(size: 0.22), sticker: true) } } label: { Text(e).font(.system(size: 32)).frame(width: 46, height: 46) }.buttonStyle(.plain)
            }
        }
    }

    // MARK: Speech

    private var captions: some View {
        let has = model.project.texts.contains(where: \.isCaption)
        return VStack(alignment: .leading, spacing: 12) {
            Picker("Spoken language", selection: $locale) {
                ForEach(SFSpeechRecognizer.supportedLocales().map(\.identifier).sorted { name($0) < name($1) }, id: \.self) { Text(name($0)).tag($0) }
            }.tint(Theme.accent).padding(.leading, -12)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(TextPreset.all) { p in
                        Button {
                            var s = p.style
                            s.size = 0.065
                            if has { model.change { q in for i in q.texts.indices where q.texts[i].isCaption { s.size = q.texts[i].style.size; q.texts[i].style = s } } } else { model.makeCaptions(locale: Locale(identifier: locale), style: s) }
                        } label: { PresetSwatch(style: p.style) }.buttonStyle(.plain).accessibilityLabel(p.id)
                    }
                }
            }
            HStack(spacing: 10) {
                Button { model.makeCaptions(locale: Locale(identifier: locale), style: { var s = TextPreset.all[0].style; s.size = 0.065; return s }()) } label: {
                    Label(has ? "Redo captions" : "Create captions", systemImage: "captions.bubble").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46)
                        .background(Theme.accent, in: .rect(cornerRadius: 12)).foregroundStyle(.black)
                }.buttonStyle(.plain)
                if has {
                    Button { model.panel = .transcript } label: { Text("Edit words").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 46).background(Theme.raised, in: .rect(cornerRadius: 12)) }.buttonStyle(.plain)
                    Button { model.change { $0.texts.removeAll(where: \.isCaption) } } label: { Image(systemName: "trash").frame(width: 46, height: 46).background(Theme.raised, in: .rect(cornerRadius: 12)) }.buttonStyle(.plain).accessibilityLabel("Delete captions")
                }
            }
        }
        .onAppear { if !SFSpeechRecognizer.supportedLocales().contains(where: { $0.identifier == locale }) { locale = "en-US" } }
    }
    private func name(_ id: String) -> String { Locale.current.localizedString(forIdentifier: id) ?? id }

    private var transcript: some View {
        let words = model.transcript
        return VStack(alignment: .leading, spacing: 12) {
            if words.isEmpty {
                Text("Create captions first. Then tap words here to cut them, and their video, out of the project.").font(.subheadline).foregroundStyle(Theme.dim)
                Button("Create captions") { model.panel = .captions }.tint(Theme.accent).frame(minHeight: 44)
            } else {
                HStack(spacing: 10) {
                    Chip(title: "Select fillers", on: false) { picked.formUnion(words.indices.filter { Captioner.fillers.contains(words[$0].text.lowercased().trimmingCharacters(in: .punctuationCharacters)) }) }
                    Spacer()
                    if !picked.isEmpty { Chip(title: "Cut \(picked.count) word\(picked.count == 1 ? "" : "s")", on: true) { model.removeWords(picked); picked = [] } }
                }
                Flow(spacing: 4) {
                    ForEach(words.indices, id: \.self) { i in
                        let on = picked.contains(i), now = model.playhead >= words[i].start && model.playhead < words[i].end
                        Text(words[i].text).strikethrough(on).padding(.horizontal, 5).padding(.vertical, 6)
                            .background(on ? Theme.accent.opacity(0.35) : now ? Color.white.opacity(0.18) : .clear, in: .rect(cornerRadius: 5))
                            .onTapGesture { if on { picked.remove(i) } else { picked.insert(i) }; model.scrub(to: words[i].start) }
                            .accessibilityAddTraits(.isButton)
                    }
                }
            }
        }
    }

    private var speech: some View {
        let source = model.selectedText?.text
        return VStack(alignment: .leading, spacing: 10) {
            TextField("What should it say?", text: $draft, axis: .vertical).lineLimit(1...4).padding(12).background(Theme.raised, in: .rect(cornerRadius: 10)).focused($typing)
            Picker("Voice", selection: $voice) {
                Text("Default voice").tag(String?.none)
                ForEach(AVSpeechSynthesisVoice.speechVoices().sorted { ($0.language, $0.name) < ($1.language, $1.name) }, id: \.identifier) { v in Text("\(v.name) · \(name(v.language))").tag(String?.some(v.identifier)) }
            }.tint(Theme.accent).padding(.leading, -12)
            SliderRow(title: "Pace", value: rate, range: 0.3...0.65, format: { String(format: "%.1fx", $0 * 2) }) { rate = $0 }
            Button { typing = false; model.speak(draft, voice: voice, rate: Float(rate)) } label: {
                Text("Create speech").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46).background(Theme.accent, in: .rect(cornerRadius: 12)).foregroundStyle(.black)
            }.buttonStyle(.plain).disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .onAppear { if draft.isEmpty, let source { draft = source } }
    }

    // MARK: Clip tools

    @ViewBuilder private var speed: some View {
        if let a = model.selectedAudio {
            SliderRow(title: "Speed", value: log2(a.speed), range: -2...2, reset: 0, format: { String(format: "%.2fx", pow(2, $0)) }) { v in model.editAudio("speed") { $0.speed = pow(2, v) } }
        } else if let c = model.selectedClip {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Mode", selection: $tab) { Text("Constant").tag(0); Text("Curve").tag(1) }.pickerStyle(.segmented)
                if tab == 0 {
                    SliderRow(title: "Speed", value: log2(c.speed), range: -3.32...4, reset: 0, format: { String(format: "%.2fx", pow(2, $0)) }) { v in model.editClip("speed") { $0.speed = pow(2, v); $0.speedCurve = nil } }
                    HStack { ForEach([0.25, 0.5, 1, 2, 4, 8], id: \.self) { s in Chip(title: String(format: "%gx", s), on: abs(c.speed - s) < 0.01 && c.speedCurve == nil) { model.editClip { $0.speed = s; $0.speedCurve = nil } } } }
                } else {
                    HStack {
                        Chip(title: "None", on: c.speedCurve == nil) { model.editClip { $0.speedCurve = nil } }
                        ChipRow(items: SpeedCurve.presets.map(\.name), selected: c.speedCurve?.name) { n in model.editClip { $0.speedCurve = SpeedCurve.presets.first { $0.name == n } } }
                    }
                    if let s = c.speedCurve { SpeedEditor(points: s.points) { p in model.editClip("curve") { $0.speedCurve?.points = p } }.frame(height: 110) }
                }
                Text("\(clock(c.sourceDuration)) of footage plays in \(clock(c.duration))").font(.caption.monospacedDigit()).foregroundStyle(Theme.dim)
            }
            .onAppear { tab = c.speedCurve == nil ? 0 : 1 }
        }
    }

    @ViewBuilder private var volume: some View {
        let a = model.selectedAudio, c = model.selectedClip, d = a?.duration ?? c?.duration ?? 1, most = max(min(d / 2, 5), 0.1)
        SliderRow(title: "Volume", value: a?.volume ?? c?.volume ?? 1, range: 0...2, reset: 1) { v in if a != nil { model.editAudio("vol") { $0.volume = v } } else { model.editClip("vol") { $0.volume = v } } }
        SliderRow(title: "Fade in", value: a?.fadeIn ?? c?.fadeIn ?? 0, range: 0...most, reset: 0, format: { String(format: "%.1fs", $0) }) { v in if a != nil { model.editAudio("fi") { $0.fadeIn = v } } else { model.editClip("fi") { $0.fadeIn = v } } }
        SliderRow(title: "Fade out", value: a?.fadeOut ?? c?.fadeOut ?? 0, range: 0...most, reset: 0, format: { String(format: "%.1fs", $0) }) { v in if a != nil { model.editAudio("fo") { $0.fadeOut = v } } else { model.editClip("fo") { $0.fadeOut = v } } }
    }

    private var animate: some View {
        let p = model.placeable, now = [p?.animIn, p?.animOut, p?.animLoop][min(tab, 2)]
        let names = tab == 2 ? Animations.loops : Animations.entrances.filter { $0 != "Typewriter" || model.selectedText != nil }
        func set(_ key: String?, _ a: AnimationRef?) { model.editPlaceable(key) { q in if tab == 0 { q.animIn = a } else if tab == 1 { q.animOut = a } else { q.animLoop = a } } }
        return VStack(alignment: .leading, spacing: 10) {
            Picker("When", selection: $tab) { Text("In").tag(0); Text("Out").tag(1); Text("Loop").tag(2) }.pickerStyle(.segmented)
            Flow(spacing: 8) {
                Chip(title: "None", on: now == nil) { set(nil, nil) }
                ForEach(names, id: \.self) { n in Chip(title: n, on: now?.name == n) { set(nil, AnimationRef(name: n, duration: now?.duration ?? (tab == 2 ? 1 : n == "Typewriter" ? 1.2 : 0.5))) } }
            }
            if let now { SliderRow(title: tab == 2 ? "Cycle" : "Length", value: now.duration, range: 0.1...3, format: { String(format: "%.1fs", $0) }) { v in set("anim", AnimationRef(name: now.name, duration: v)) } }
        }
    }

    @ViewBuilder private var mask: some View {
        if let m = model.selectedClip?.mask {
            HStack {
                ForEach(MaskShape.allCases, id: \.self) { s in
                    Button { model.editClip { $0.mask.shape = s } } label: { Image(systemName: s.icon).font(.title3).foregroundStyle(m.shape == s ? Theme.accent : .white).frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.plain).accessibilityLabel(s.rawValue)
                }
            }
            if m.shape != .none {
                Toggle("Invert", isOn: Binding(get: { m.inverted }, set: { v in model.editClip { $0.mask.inverted = v } })).font(.caption).tint(Theme.accent)
                SliderRow(title: "Feather", value: m.feather, range: 0...1, reset: 0.05) { v in model.editClip("mf") { $0.mask.feather = v } }
                if m.shape != .linear { SliderRow(title: "Size", value: m.size, range: 0.05...2, reset: 0.6) { v in model.editClip("ms") { $0.mask.size = v } } }
                if m.shape != .linear, m.shape != .mirror { SliderRow(title: "Width", value: m.stretch, range: 0.2...4, reset: 1) { v in model.editClip("mw") { $0.mask.stretch = v } } }
                SliderRow(title: "Across", value: m.x, range: -0.6...0.6, reset: 0) { v in model.editClip("mx") { $0.mask.x = v } }
                SliderRow(title: "Down", value: m.y, range: -0.6...0.6, reset: 0) { v in model.editClip("my") { $0.mask.y = v } }
                SliderRow(title: "Rotation", value: m.rotation, range: -180...180, reset: 0, format: { "\(Int($0))°" }) { v in model.editClip("mr") { $0.mask.rotation = v } }
            }
        }
    }

    @ViewBuilder private var blend: some View {
        if let c = model.selectedClip {
            SliderRow(title: "Opacity", value: c.transform(at: model.localTime).opacity, range: 0...1, reset: 1) { v in model.place("op") { $0.opacity = v } }
            Flow(spacing: 8) { ForEach(BlendMode.allCases, id: \.self) { b in Chip(title: b.title, on: c.blend == b) { model.editClip { $0.blend = b } } } }
        }
    }

    @ViewBuilder private var chroma: some View {
        let k = model.selectedClip?.chroma
        Toggle("Remove a colour", isOn: Binding(get: { k != nil }, set: { on in model.editClip { $0.chroma = on ? ChromaKey() : nil } })).font(.subheadline).tint(Theme.accent)
        if let k {
            ColorRow(title: "Colour", value: k.color) { c in model.editClip("kc") { $0.chroma?.color = c } }
            SliderRow(title: "Strength", value: k.strength, range: 0.02...1, reset: 0.35) { v in model.editClip("ks") { $0.chroma?.strength = v } }
            SliderRow(title: "Softness", value: k.softness, range: 0...1, reset: 0.15) { v in model.editClip("kf") { $0.chroma?.softness = v } }
        }
    }

    @ViewBuilder private var crop: some View {
        if let c = model.selectedClip {
            ChipRow(items: ["Full", "1:1", "4:5", "9:16", "16:9", "4:3", "3:4"], selected: nil) { n in
                let want: [String: Double] = ["1:1": 1, "4:5": 0.8, "9:16": 9.0 / 16, "16:9": 16.0 / 9, "4:3": 4.0 / 3, "3:4": 0.75]
                model.editClip { c in
                    guard let a = want[n] else { c.crop = [0, 0, 1, 1]; return }
                    let r = a / c.media.aspect, w = min(1, r), h = min(1, 1 / r)
                    c.crop = [(1 - w) / 2, (1 - h) / 2, w, h]
                }
            }
            let l = c.crop[0], t = c.crop[1], r = 1 - l - c.crop[2], b = 1 - t - c.crop[3]
            SliderRow(title: "Left", value: l, range: 0...max(0.01, 0.95 - r), reset: 0) { v in model.editClip("cl") { $0.crop = [v, t, 1 - v - r, 1 - t - b] } }
            SliderRow(title: "Right", value: r, range: 0...max(0.01, 0.95 - l), reset: 0) { v in model.editClip("cr") { $0.crop = [l, t, 1 - l - v, 1 - t - b] } }
            SliderRow(title: "Top", value: t, range: 0...max(0.01, 0.95 - b), reset: 0) { v in model.editClip("ct") { $0.crop = [l, v, 1 - l - r, 1 - v - b] } }
            SliderRow(title: "Bottom", value: b, range: 0...max(0.01, 0.95 - t), reset: 0) { v in model.editClip("cb") { $0.crop = [l, t, 1 - l - r, 1 - t - v] } }
        }
    }

    @ViewBuilder private var transform: some View {
        if let p = model.placeable {
            let t = p.transform(at: model.localTime)
            if let c = model.selectedClip {
                Flow(spacing: 8) {
                    Chip(title: c.fill ? "Fit" : "Fill", on: c.fill) { model.editClip { $0.fill.toggle() } }
                    Chip(title: "Flip across", on: c.flipH) { model.editClip { $0.flipH.toggle() } }
                    Chip(title: "Flip down", on: c.flipV) { model.editClip { $0.flipV.toggle() } }
                    Chip(title: "Rotate 90°", on: false) { model.place("r90") { $0.rotation = ($0.rotation + 90).truncatingRemainder(dividingBy: 360) } }
                    Chip(title: "Reset", on: false) { model.place("reset") { $0 = Transform2D() } }
                }
            }
            SliderRow(title: "Scale", value: t.scale, range: 0.05...5, reset: 1) { v in model.place("scale") { $0.scale = v } }
            SliderRow(title: "Rotation", value: t.rotation, range: -180...180, reset: 0, format: { "\(Int($0))°" }) { v in model.place("rot") { $0.rotation = v } }
            SliderRow(title: "Opacity", value: t.opacity, range: 0...1, reset: 1) { v in model.place("op") { $0.opacity = v } }
            SliderRow(title: "Across", value: t.x, range: -1...1, reset: 0) { v in model.place("x") { $0.x = v } }
            SliderRow(title: "Down", value: t.y, range: -1...1, reset: 0) { v in model.place("y") { $0.y = v } }
        }
    }

    @ViewBuilder private var keyframes: some View {
        if let p = model.placeable {
            let start = model.selection.map { model.start(of: $0.id) } ?? 0
            HStack {
                Chip(title: "Add or remove here", on: false) { model.toggleKeyframe() }
                if !p.keyframes.isEmpty { Chip(title: "Clear all", on: false) { let now = p.transform(at: model.localTime); model.editPlaceable { $0.keyframes = []; $0.transform = now } } }
            }
            if p.keyframes.isEmpty { Text("Add a keyframe, move the playhead, then drag, pinch or rotate on the canvas.").font(.caption).foregroundStyle(Theme.dim).padding(.top, 6) }
            ForEach(p.keyframes) { k in
                HStack {
                    Button { model.scrub(to: start + k.t) } label: { Label(clock(k.t), systemImage: abs(k.t - model.localTime) < 0.08 ? "diamond.fill" : "diamond").font(.footnote.monospacedDigit()).frame(minHeight: 40) }.tint(Theme.accent)
                    Spacer()
                    Picker("Easing", selection: Binding(get: { k.ease }, set: { e in model.editPlaceable { q in if let i = q.keyframes.firstIndex(where: { $0.id == k.id }) { q.keyframes[i].ease = e } } })) { ForEach(Ease.allCases, id: \.self) { Text($0.title).tag($0) } }.tint(.white)
                }
            }
        }
    }

    private func transition(_ id: UUID) -> some View {
        let now = model.clip(id)?.transition
        func set(_ key: String?, _ t: TransitionRef?) {
            model.change(key) { p in if let i = p.clips.firstIndex(where: { $0.id == id }) { p.clips[i].transition = t } }
        }
        return VStack(alignment: .leading, spacing: 10) {
            groups(Transitions.groups.map(\.0))
            Flow(spacing: 8) {
                Chip(title: "None", on: now == nil) { set(nil, nil) }
                ForEach(Transitions.groups[min(group, Transitions.groups.count - 1)].1, id: \.self) { n in
                    Chip(title: n, on: now?.name == n) {
                        set(nil, TransitionRef(name: n, duration: now?.duration ?? 0.6))
                        if let p = model.project.placed.first(where: { $0.clip.id == id }) { model.playhead = max(0, p.end - p.overlapOut - 0.3); model.play() }
                    }
                }
            }
            if let now {
                SliderRow(title: "Length", value: now.duration, range: 0.1...2, reset: 0.6, format: { String(format: "%.1fs", $0) }) { v in set("tr", TransitionRef(name: now.name, duration: v)) }
                Button("Apply to every cut") { model.change { p in for i in p.clips.indices.dropLast() { p.clips[i].transition = now } } }.font(.footnote.weight(.medium)).tint(Theme.accent).frame(minHeight: 36)
            }
        }
    }
}

struct TextPreset: Identifiable {
    var id: String
    var style: TextStyle
    static let all: [TextPreset] = [
        .init(id: "Spoken word", style: TextStyle(font: "Rounded", strokeWidth: 0.35, highlight: .yellow)),
        .init(id: "Plain", style: TextStyle(shadow: 0.5)),
        .init(id: "Label", style: TextStyle(color: .black, background: .white)),
        .init(id: "Dark label", style: TextStyle(background: RGBA(r: 0, g: 0, b: 0, a: 0.7), highlight: RGBA(r: 0.24, g: 0.83, b: 0.55))),
        .init(id: "Loud", style: TextStyle(font: "Futura-CondensedExtraBold", color: .yellow, strokeWidth: 0.5)),
        .init(id: "Neon", style: TextStyle(font: "Rounded", glow: 1, glowColor: RGBA(r: 1, g: 0.2, b: 0.7))),
        .init(id: "Ice", style: TextStyle(font: "Mono", color: RGBA(r: 0.75, g: 0.95, b: 1), glow: 0.8)),
        .init(id: "Editorial", style: TextStyle(font: "Didot-Bold", shadow: 0.3, letterSpacing: 0.08)),
        .init(id: "Marker", style: TextStyle(font: "MarkerFelt-Wide", color: RGBA(r: 1, g: 0.48, b: 0.27), strokeColor: .white, strokeWidth: 0.4)),
        .init(id: "Typed", style: TextStyle(font: "AmericanTypewriter-Bold", color: .black, background: RGBA(r: 0.97, g: 0.93, b: 0.82))),
        .init(id: "Script", style: TextStyle(font: "SnellRoundhand-Bold", shadow: 0.6)),
        .init(id: "Outline", style: TextStyle(font: "HelveticaNeue-CondensedBlack", color: .black, strokeColor: .white, strokeWidth: 0.5)),
    ]
}

/// Drawn by the same renderer the video uses, so the swatch is the real result.
struct PresetSwatch: View {
    var style: TextStyle
    var body: some View {
        ZStack {
            Color(white: 0.24)
            if let i = image { Image(decorative: i, scale: 1).resizable().scaledToFit().padding(2) }
        }
        .frame(width: 74, height: 54).clipShape(.rect(cornerRadius: 10))
    }
    private var image: CGImage? {
        var s = style
        s.size = 0.34
        var t = TextItem(text: "Hi you", start: 0, style: s)
        t.words = [CaptionWord(text: "Hi", start: 0, end: 1), CaptionWord(text: "you", start: 1, end: 2)]
        let key = "\(s.hashValue)" as NSString
        if let hit = Self.cache.object(forKey: key) { return hit.value }
        guard let ci = TextRenderer.image(t, canvas: CGSize(width: 220, height: 160), at: 0.5, reveal: 1, detail: 1), let cg = SceneRenderer.context.createCGImage(ci, from: ci.extent) else { return nil }
        Self.cache.setObject(Box(cg), forKey: key)
        return cg
    }
    private static let cache = NSCache<NSString, Box<CGImage>>()
}

/// Preview tile that runs the real filter on the current clip.
struct Tile: View {
    let model: EditorModel
    let title: String
    let on: Bool
    let filter: @Sendable (CIImage) -> CIImage
    let action: () -> Void
    @State private var image: CGImage?

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Color(white: 0.16).frame(height: 62)
                    .overlay { if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() } }
                    .clipShape(.rect(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(on ? Theme.accent : .clear, lineWidth: 2.5))
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(on ? Theme.accent : .white)
            }
        }
        .buttonStyle(.plain)
        .task(id: "\(title)\(model.previews.version > 0)") {
            guard image == nil, let c = model.selectedClip ?? model.project.placed.last(where: { model.playhead >= $0.start })?.clip ?? model.project.clips.first,
                  let base = model.previews.thumb(c.media, at: c.sourceStart + 0.5) else { return }
            let f = filter
            image = await Task.detached(priority: .utility) {
                let i = CIImage(cgImage: base)
                return SceneRenderer.context.createCGImage(f(i), from: i.extent)
            }.value
        }
    }
}

struct CurveEditor: View {
    var points: [Double]
    var set: ([Double]) -> Void
    @State private var active: Int?
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            Canvas { c, s in
                for n in 1..<4 {
                    let f = Double(n) / 4
                    c.stroke(Path { $0.move(to: CGPoint(x: s.width * f, y: 0)); $0.addLine(to: CGPoint(x: s.width * f, y: s.height)); $0.move(to: CGPoint(x: 0, y: s.height * f)); $0.addLine(to: CGPoint(x: s.width, y: s.height * f)) }, with: .color(Theme.line))
                }
                var p = Path()
                for (n, v) in points.enumerated() {
                    let q = CGPoint(x: Double(n) / Double(points.count - 1) * s.width, y: (1 - v) * s.height)
                    if n == 0 { p.move(to: q) } else {
                        let o = CGPoint(x: Double(n - 1) / Double(points.count - 1) * s.width, y: (1 - points[n - 1]) * s.height), m = (o.x + q.x) / 2
                        p.addCurve(to: q, control1: CGPoint(x: m, y: o.y), control2: CGPoint(x: m, y: q.y))
                    }
                }
                c.stroke(p, with: .color(Theme.accent), lineWidth: 2)
                for (n, v) in points.enumerated() { c.fill(Path(ellipseIn: CGRect(x: Double(n) / Double(points.count - 1) * s.width - 7, y: (1 - v) * s.height - 7, width: 14, height: 14)), with: .color(.white)) }
            }
            .background(Theme.raised, in: .rect(cornerRadius: 8)).contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let i = active ?? min(max(Int((v.startLocation.x / w * Double(points.count - 1)).rounded()), 0), points.count - 1)
                    active = i
                    var p = points
                    p[i] = min(max(1 - v.location.y / h, 0), 1)
                    set(p)
                }
                .onEnded { _ in active = nil })
        }
        .padding(.horizontal, 8)
    }
}

struct SpeedEditor: View {
    var points: [Double]
    var set: ([Double]) -> Void
    // 0.1x to 10x, with 1x in the middle.
    var body: some View { CurveEditor(points: points.map { (log10(min(max($0, 0.1), 10)) + 1) / 2 }) { set($0.map { pow(10, $0 * 2 - 1) }) } }
}
