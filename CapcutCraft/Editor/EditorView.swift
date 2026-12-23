import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Photos hands over a file, so large videos are never held in memory.
struct PickedMedia: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { try copy($0.file) }
        FileRepresentation(contentType: .image) { SentTransferredFile($0.url) } importing: { try copy($0.file) }
    }
    nonisolated static func copy(_ from: URL) throws -> PickedMedia {
        let to = URL.temporaryDirectory.appendingPathComponent("\(UUID().uuidString.prefix(8))-\(from.lastPathComponent)")
        try FileManager.default.copyItem(at: from, to: to)
        return PickedMedia(url: to)
    }
}

func loadPicked(_ items: [PhotosPickerItem]) async throws -> [URL] {
    var out: [URL] = []
    for i in items { if let m = try await i.loadTransferable(type: PickedMedia.self) { out.append(m.url) } }
    guard !out.isEmpty else { throw EngineError("Those items couldn't be opened.") }
    return out
}

/// Builds the engine once, when the screen appears. A view's initialiser can run many times.
struct EditorHost: View {
    let project: Project
    let store: ProjectStore
    var first: (Selection?, Panel?) = (nil, nil)
    let close: () -> Void
    @State private var model: EditorModel?
    @Environment(\.scenePhase) private var phase
    var body: some View {
        ZStack {
            Theme.back.ignoresSafeArea()
            if let model { EditorView(model: model, close: close) }
        }
        .onAppear {
            guard model == nil else { return }
            let m = EditorModel(project: project, store: store)
            m.selection = first.0
            m.panel = first.1
            model = m
            #if DEBUG
            if let model { SelfTest.arrange(model) }
            #endif
        }
        .onDisappear { model?.close() }
        .onChange(of: phase) {
            if phase != .active { model?.saveNow() }
            if phase == .background { model?.pause() }
        }
        .statusBarHidden()
    }
}

struct EditorView: View {
    @Bindable var model: EditorModel
    let close: () -> Void
    @State private var picking: PickTarget?
    @State private var showPicker = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var addingMain = false
    @State private var importingAudio = false
    @State private var exporting = false
    @State private var recorder = VoiceRecorder()
    @State private var strip = ToolStore()
    /// The timeline is built one step after the picture, so opening a project isn't one long pause.
    @State private var settled = false

    enum PickTarget { case main, overlay, replace }

    var body: some View {
        GeometryReader { geo in
            // Heights follow the room there is, so small phones and the keyboard never squeeze out the canvas.
            let room = geo.size.height, open = model.panel != nil, library = model.panel?.isLibrary == true
            VStack(spacing: 0) {
                Isolate { header }.probe("header")
                CanvasView(model: model).padding(.vertical, 10).padding(.horizontal, 16).frame(maxHeight: .infinity).clipped().probe("canvas")
                if !model.isPhoto, !(open && room < 600) {
                    Isolate { transport }
                    ZStack { if settled { TrackView(model: model, addingMedia: $addingMain) } else { Color.clear } }
                        .frame(height: library ? 0 : open ? min(128, room * 0.15) : min(210, room * 0.3)).clipped().allowsHitTesting(!library).accessibilityHidden(library)
                }
                // The toolbar stays behind an open panel; rebuilding its buttons every time cost several frames.
                ZStack(alignment: .bottom) {
                    Isolate { tools }.opacity(open ? 0 : 1).allowsHitTesting(!open).accessibilityHidden(open)
                    if let p = model.panel { PanelView(model: model, panel: p, room: room).id(p).transition(.move(edge: .bottom)) }
                }.probe("bottom")
            }
        }
        .task { try? await Task.sleep(for: .milliseconds(20)); settled = true }
        .background(Theme.back.ignoresSafeArea())
        .tint(Theme.accent)
        .animation(.snappy(duration: 0.22), value: model.panel)
        .overlay { if let b = model.busy { busy(b) } }
        .photosPicker(isPresented: $showPicker, selection: $picked, maxSelectionCount: picking == .replace ? 1 : 30, matching: .any(of: [.images, .videos]))
        .onChange(of: addingMain) { if addingMain { addingMain = false; pick(.main) } }
        .onChange(of: picked) {
            guard !picked.isEmpty else { return }
            let items = picked, target = picking
            picked = []
            model.run("Importing") {
                let urls = try await loadPicked(items)
                Task {
                    // Runs once this import step has released the busy state.
                    while model.busy != nil { try? await Task.sleep(for: .milliseconds(20)) }
                    if target == .replace, let u = urls.first { model.replaceSelected(u) } else { model.importMedia(urls, asOverlay: target == .overlay) }
                }
            }
        }
        .fileImporter(isPresented: $importingAudio, allowedContentTypes: [.audio, .movie]) { r in
            guard case .success(let u) = r else { return }
            model.run("Importing sound") {
                var m = try await MediaKit.add(u, to: model.folder)
                if m.kind == .video { m = try await MediaKit.extractAudio(m.file, in: model.folder, name: m.name) }
                model.addAudio(m)
            }
        }
        .sheet(isPresented: $exporting) { ExportView(project: model.project, folder: model.folder, at: model.playhead) }
        .onDisappear { _ = recorder.stop() }
        .alert("Something needs attention", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) { Button("OK") {} } message: { Text(model.alert ?? "") }
    }

    private func pick(_ t: PickTarget) { picking = t; model.pause(); showPicker = true }

    private var header: some View {
        HStack(spacing: 4) {
            Button(action: close) { Image(systemName: "chevron.left").frame(width: 44, height: 44) }.accessibilityLabel("Close")
            Text(model.outline.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Spacer()
            Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44) }.disabled(model.undoStack.isEmpty).accessibilityLabel("Undo")
            Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward").frame(width: 44, height: 44) }.disabled(model.redoStack.isEmpty).accessibilityLabel("Redo")
            Button { model.pause(); exporting = true } label: {
                Text("Export").font(.subheadline.weight(.semibold)).foregroundStyle(.black).padding(.horizontal, 16).frame(height: 34).background(Theme.accent, in: .capsule)
            }
            .disabled(model.duration <= 0).padding(.leading, 6)
        }
        .buttonStyle(.plain).padding(.horizontal, 10)
    }

    private var transport: some View {
        HStack {
            Text("\(clock(model.playhead)) / \(clock(model.duration))").font(.caption.monospacedDigit()).foregroundStyle(Theme.dim).frame(maxWidth: .infinity, alignment: .leading)
            Button { model.togglePlay() } label: { Image(systemName: model.playing ? "pause.fill" : "play.fill").font(.title3).frame(width: 56, height: 40) }
                .accessibilityLabel(model.playing ? "Pause" : "Play")
            HStack(spacing: 0) {
                if model.placeable != nil {
                    Button { model.toggleKeyframe() } label: {
                        let on = model.placeable?.keyframes.contains { abs($0.t - model.localTime) < 0.08 } ?? false
                        Image(systemName: on ? "diamond.fill" : "diamond").foregroundStyle(on ? Theme.accent : .white).frame(width: 44, height: 40)
                    }.accessibilityLabel("Keyframe")
                }
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .buttonStyle(.plain).padding(.horizontal, 14)
    }

    private func busy(_ b: EditorModel.Busy) -> some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 14) {
                if let p = b.progress { ProgressView(value: min(max(p, 0), 1)).frame(width: 170) } else { ProgressView() }
                Text(b.title).font(.subheadline)
                Button("Cancel") { model.cancelWork() }.font(.footnote).foregroundStyle(Theme.dim).frame(minHeight: 32)
            }
            .padding(24).background(Theme.raised, in: .rect(cornerRadius: 18))
        }
    }

    // MARK: Toolbar

    private struct Tool: Identifiable { var id: String; var icon: String; var on = false; var act: () -> Void }
    /// What the buttons show. Their actions are left out: those hold the whole editor, which then could never be freed.
    private final class ToolStore { var items: [(id: String, icon: String, on: Bool)] = [] }

    private var tools: some View {
        // Behind a panel the last tools stay as they were, so dragging a slider doesn't refresh them.
        if model.panel == nil { strip.items = items.map { ($0.id, $0.icon, $0.on) } }
        return Color.clear.frame(height: 70).overlay { ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 2) {
                if model.selection != nil, !model.isPhoto {
                    Button { model.selection = nil } label: {
                        Image(systemName: "chevron.left").frame(width: 34, height: 54).background(Theme.raised, in: .rect(cornerRadius: 10))
                    }.buttonStyle(.plain).accessibilityLabel("Back").padding(.trailing, 4)
                }
                ForEach(strip.items, id: \.id) { t in
                    Button { items.first { $0.id == t.id }?.act() } label: {
                        VStack(spacing: 5) {
                            Image(systemName: t.icon).font(.system(size: 19)).frame(height: 24)
                            Text(t.id).font(.caption2).lineLimit(1).fixedSize()
                        }
                        .foregroundStyle(t.on ? Theme.accent : .white).padding(.horizontal, 6).frame(minWidth: 62, minHeight: 58)
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
        } }
        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
    }

    private func open(_ p: Panel) -> () -> Void { { model.panel = p } }

    private var items: [Tool] {
        let photo = model.isPhoto
        if let c = model.selectedClip {
            let main = if case .clip = model.selection { true } else { false }
            var t: [Tool] = []
            if !photo {
                t += [Tool(id: "Split", icon: "scissors") { model.split() }]
                if !c.isImage { t += [Tool(id: "Speed", icon: "speedometer", on: c.speed != 1 || c.speedCurve != nil, act: open(.speed))] }
                if c.media.hasAudio { t += [Tool(id: "Volume", icon: "speaker.wave.2", act: open(.volume))] }
                t += [Tool(id: "Animate", icon: "wand.and.rays", on: c.animIn != nil || c.animOut != nil || c.animLoop != nil, act: open(.animate))]
            }
            t += [Tool(id: "Looks", icon: "camera.filters", on: c.look != nil, act: open(.looks)),
                  Tool(id: "Adjust", icon: "slider.horizontal.3", on: !c.adjust.isIdentity, act: open(.adjust)),
                  Tool(id: "Auto enhance", icon: "wand.and.stars") { autoEnhance() },
                  Tool(id: "Cutout", icon: "person.and.background.dotted", on: c.cutout) { cutout() },
                  Tool(id: "Chroma key", icon: "eyedropper", on: c.chroma != nil, act: open(.chroma)),
                  Tool(id: "Mask", icon: "circle.square", on: c.mask.shape != .none, act: open(.mask)),
                  Tool(id: "Crop", icon: "crop", act: open(.crop)),
                  Tool(id: "Transform", icon: "arrow.up.and.down.and.arrow.left.and.right", act: open(.transform)),
                  Tool(id: "Blend", icon: "circle.lefthalf.striped.horizontal", on: c.blend != .normal, act: open(.blend))]
            if photo {
                t += [Tool(id: "Effects", icon: "sparkles", act: open(.effects)), Tool(id: "Text", icon: "textformat") { model.addText("Your text"); model.panel = .text }, Tool(id: "Text templates", icon: "textformat.alt", act: open(.designs)),
                      Tool(id: "Stickers", icon: "face.smiling", act: open(.stickers)), Tool(id: "Add photo", icon: "photo.on.rectangle") { pick(.overlay) },
                      Tool(id: "Canvas", icon: "aspectratio", act: open(.canvas)), Tool(id: "Background", icon: "rectangle.fill", act: open(.background))]
                if !main { t += [Tool(id: "Delete", icon: "trash") { model.deleteSelected() }] }
                return t
            }
            t += [Tool(id: "Keyframes", icon: "diamond", on: !c.keyframes.isEmpty, act: open(.keyframes)),
                  Tool(id: main ? "To overlay" : "To main", icon: "square.on.square") { model.switchTrack() },
                  Tool(id: "Replace", icon: "arrow.triangle.2.circlepath") { pick(.replace) },
                  Tool(id: "Duplicate", icon: "plus.square.on.square") { model.duplicateSelected() }]
            if !c.isImage {
                t += [Tool(id: "Reverse", icon: "backward", on: c.forward != nil) { model.toggleReverse() }]
                if main { t += [Tool(id: "Freeze", icon: "snowflake") { model.freeze() }] }
                if c.media.hasAudio { t += [Tool(id: "Extract audio", icon: "waveform") { model.extractAudio() }] }
            }
            return t + [Tool(id: "Delete", icon: "trash") { model.deleteSelected() }]
        }
        if let x = model.selectedText {
            var t = [Tool(id: x.isSticker ? "Change" : "Edit", icon: "character.cursor.ibeam", act: open(.text))]
            if !x.isSticker { t += [Tool(id: "Style", icon: "textformat", act: open(.textStyle))] }
            if !x.isSticker, !x.isCaption { t += [Tool(id: "Templates", icon: "textformat.alt", act: open(.designs))] }
            if x.group != nil { t += [Tool(id: "Separate lines", icon: "rectangle.split.1x2") { model.ungroup() }, Tool(id: "Delete all", icon: "trash.slash") { model.deleteDesign() }] }
            if !photo { t += [Tool(id: "Split", icon: "scissors") { model.split() }, Tool(id: "Animate", icon: "wand.and.rays", act: open(.animate)),
                              Tool(id: "Keyframes", icon: "diamond", on: !x.keyframes.isEmpty, act: open(.keyframes)), Tool(id: "Speak", icon: "waveform.and.person.filled", act: open(.speech))] }
            t += [Tool(id: "Transform", icon: "arrow.up.and.down.and.arrow.left.and.right", act: open(.transform)), Tool(id: "Duplicate", icon: "plus.square.on.square") { model.duplicateSelected() },
                  Tool(id: "Delete", icon: "trash") { model.deleteSelected() }]
            if photo { t.append(Tool(id: "Done", icon: "checkmark") { model.selection = model.project.clips.first.map { .clip($0.id) } }) }
            return t
        }
        if model.selectedAudio != nil {
            return [Tool(id: "Split", icon: "scissors") { model.split() }, Tool(id: "Volume", icon: "speaker.wave.2", act: open(.volume)),
                    Tool(id: "Speed", icon: "speedometer", act: open(.speed)), Tool(id: "Voice effects", icon: "waveform.badge.mic", act: open(.voice)),
                    Tool(id: "Find beats", icon: "metronome") { model.detectBeats() }, Tool(id: "Cut to beat", icon: "scissors.badge.ellipsis") { model.cutToBeats() },
                    Tool(id: "Duplicate", icon: "plus.square.on.square") { model.duplicateSelected() }, Tool(id: "Delete", icon: "trash") { model.deleteSelected() }]
        }
        if let e = model.selectedEffect {
            var t = [Tool(id: "Edit", icon: "slider.horizontal.3", act: open(e.kind == .adjust ? .adjust : e.kind == .look ? .looks : .effects)),
                     Tool(id: "Split", icon: "scissors") { model.split() }, Tool(id: "Duplicate", icon: "plus.square.on.square") { model.duplicateSelected() },
                     Tool(id: "Delete", icon: "trash") { model.deleteSelected() }]
            if photo { t.remove(at: 1); t.append(Tool(id: "Done", icon: "checkmark") { model.selection = model.project.clips.first.map { .clip($0.id) } }) }
            return t
        }
        if photo { return [Tool(id: "Edit photo", icon: "photo") { model.selection = model.project.clips.first.map { .clip($0.id) } }] }
        return [Tool(id: "Split", icon: "scissors") { model.split() },
                Tool(id: "Effects", icon: "sparkles", act: open(.effects)),
                Tool(id: "Transitions", icon: "rectangle.righthalf.inset.filled.arrow.right") { model.openTransitions() },
                Tool(id: "Text", icon: "textformat") { model.addText("Your text"); model.panel = .text },
                Tool(id: "Text templates", icon: "textformat.alt", act: open(.designs)),
                Tool(id: "Captions", icon: "captions.bubble", act: open(.captions)),
                Tool(id: "Transcript", icon: "text.alignleft", act: open(.transcript)),
                Tool(id: "Sounds", icon: "music.note.list", act: open(.sounds)),
                Tool(id: "Import audio", icon: "square.and.arrow.down") { importingAudio = true },
                Tool(id: recorder.recording ? "Stop" : "Voiceover", icon: recorder.recording ? "stop.circle.fill" : "mic", on: recorder.recording) { record() },
                Tool(id: "Speech", icon: "waveform.and.person.filled", act: open(.speech)),
                Tool(id: "Overlay", icon: "square.on.square") { pick(.overlay) },
                Tool(id: "Stickers", icon: "face.smiling", act: open(.stickers)),
                Tool(id: "Looks", icon: "camera.filters", act: open(.looks)),
                Tool(id: "Adjust", icon: "slider.horizontal.3") { model.addLayer(.adjust, "Adjust"); model.panel = .adjust },
                Tool(id: "Cut pauses", icon: "waveform.path.badge.minus") { model.removeSilences() },
                Tool(id: "Canvas", icon: "aspectratio", act: open(.canvas)),
                Tool(id: "Background", icon: "rectangle.fill", act: open(.background))]
    }

    private func record() {
        if recorder.recording {
            guard let r = recorder.stop() else { return }
            model.pause()
            model.run("Saving voiceover") {
                var m = try await MediaKit.add(r.url, to: model.folder)
                m.name = "Voiceover"
                model.addAudio(m, at: r.start, skipping: r.lead)
            }
        } else {
            model.pause()
            Task {
                do {
                    guard try await recorder.start(at: { model.playhead }), model.playhead < model.duration - 0.1 else { return }
                    model.player.isMuted = true
                    model.play()
                    recorder.align { model.playhead }
                } catch { model.alert = error.localizedDescription }
            }
        }
        if recorder.recording == false { model.player.isMuted = false }
    }

    /// Looks for a person first, then for any object, and says so when there is neither.
    private func cutout() {
        guard let c = model.selectedClip else { return }
        guard !c.cutout else { return model.editClip { $0.cutout = false } }
        let folder = model.folder, main = if case .clip = model.selection { true } else { false }
        model.run("Finding the subject") {
            var frames: [CGImage] = []
            for k in c.isImage ? [0] : [0.1, 0.5, 0.9] { frames.append(try await MediaKit.picture(c, at: c.sourceStart + c.sourceDuration * k, in: folder)) }
            guard let object = await PersonCutout.find(in: frames) else { throw EngineError("No person or object stands out enough to cut out here.") }
            model.editClip { $0.cutout = true; $0.cutoutObject = object }
            // The next step is nearly always choosing what goes behind.
            if main { model.panel = .background }
        }
    }

    /// Measures the current frame and sets sensible corrections, all editable afterwards.
    private func autoEnhance() {
        guard let c = model.selectedClip else { return }
        let folder = model.folder, t = c.sourceStart + c.sourceOffset(at: min(max(model.localTime, 0), c.duration))
        model.run("Enhancing") {
            let s = AutoTone.measure(try await MediaKit.picture(c, at: t, in: folder))
            model.editClip { c in
                c.adjust[.exposure] = s.exposure; c.adjust[.contrast] = s.contrast; c.adjust[.temperature] = s.temperature
                c.adjust[.vibrance] = s.vibrance; c.adjust[.shadows] = s.shadows; c.adjust[.sharpen] = 0.15
            }
        }
    }
}

nonisolated enum AutoTone {
    static func measure(_ cg: CGImage) -> (exposure: Double, contrast: Double, temperature: Double, vibrance: Double, shadows: Double) {
        let n = 64
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let c = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (0, 0, 0, 0, 0) }
        c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        var ys: [Double] = [], r = 0.0, b = 0.0, sat = 0.0, cast = 0.0, greys = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            let R = Double(px[i]) / 255, G = Double(px[i + 1]) / 255, B = Double(px[i + 2]) / 255
            let y = 0.2126 * R + 0.7152 * G + 0.0722 * B, s = max(R, G, B) - min(R, G, B)
            ys.append(y)
            r += R; b += B; sat += s
            // The closer to grey a pixel is, the more it says about the light.
            if y > 0.15, y < 0.96 { let w = exp(-s * s / 0.0025); cast += (B - R) * w; greys += w }
        }
        ys.sort()
        let count = Double(ys.count), mid = ys[ys.count / 2], lo = ys[ys.count / 20], hi = ys[ys.count * 19 / 20]
        func cl(_ v: Double, _ m: Double) -> Double { min(max(v, -m), m) }
        // Judge the colour cast by what should be grey; a brown animal on a grey wall isn't a warm picture.
        let warm = greys > count * 0.04 ? cast / greys : (b - r) / count * 0.6
        return (cl((0.47 - mid) * 0.9, 0.45), cl((0.8 - (hi - lo)) * 0.6, 0.35), cl(warm * 0.8, 0.3), cl((0.3 - sat / count) * 1.2, 0.4), cl((0.12 - lo) * 1.5, 0.3))
    }
}
