import Photos
import PhotosUI
import SwiftUI

/// The photo editor: the photo from edge to edge, a see-through panel over its lower edge, and every tool one tap away.
struct PhotoEditorView: View {
    @Bindable var model: EditorModel
    let close: () -> Void
    @State private var desk = PhotoDesk()
    @State private var choosing = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var options = false
    @State private var sharing: SharedFile?
    @State private var asking = false

    private struct SharedFile: Identifiable { let url: URL; var id: URL { url } }
    static let header = 58.0, modes = 58.0

    var body: some View {
        GeometryReader { geo in
            let room = geo.size.height, low = shelf(room), area = CGRect(x: 0, y: geo.safeAreaInsets.top + Self.header, width: geo.size.width, height: max(room - Self.header - low, 80))
            let place = place(area)
            ZStack(alignment: .bottom) {
                PhotoCanvas(model: model, desk: desk, place: place, rest: place).background { Color.clear.probe("canvas") }.ignoresSafeArea(.container)
                bottom(room).frame(maxWidth: .infinity).background { panel.ignoresSafeArea(edges: .bottom) }.probe("bottom")
                VStack(spacing: 8) {
                    Isolate { header }.frame(height: Self.header).probe("header")
                    if let n = desk.note { Text(n).font(.footnote.weight(.medium)).padding(.horizontal, 16).frame(height: 34).background(.black.opacity(0.75), in: .capsule).transition(.opacity) }
                    Spacer(minLength: 0)
                }
            }
            .animation(.snappy(duration: 0.24), value: place)
        }
        .background(Color(red: 0.03, green: 0.032, blue: 0.038).ignoresSafeArea())
        .environment(\.ringSliders, true)
        .tint(Theme.accent)
        .animation(.snappy(duration: 0.2), value: desk.note)
        .overlay { if let b = model.busy { BusyView(busy: b) { model.cancelWork() } } }
        .onChange(of: model.selection) { desk.follow(model.selection, model) }
        #if DEBUG
        .onAppear { SelfTest.desk = desk }
        #endif
        // The effects list asks for its own panel after a removal. Here it is a tool like the others.
        .onChange(of: model.panel) { if model.panel == .effects { model.panel = nil } }
        .photosPicker(isPresented: $choosing, selection: $picked, maxSelectionCount: 10, matching: .images)
        .onChange(of: picked) {
            guard !picked.isEmpty else { return }
            let items = picked
            picked = []
            model.run("Importing") { let urls = try await loadPicked(items); try await model.bringIn(urls, asOverlay: true) }
        }
        .sheet(isPresented: $options) { ExportView(project: model.project, folder: model.folder, at: 0) }
        .sheet(item: $sharing) { f in ShareSheet(url: f.url).presentationDetents([.medium, .large]).onDisappear { Task { try? await Task.sleep(for: .seconds(60)); try? FileManager.default.removeItem(at: f.url) } } }
        .confirmationDialog("Go back to the photo as it was?", isPresented: $asking, titleVisibility: .visible) { Button("Remove all changes", role: .destructive) { desk.choose(.adjust, model); model.startOver() } }
        .alert("Something needs attention", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) { Button("OK") {} } message: { Text(model.alert ?? "") }
    }

    private var panel: Color { Color(red: 0.085, green: 0.09, blue: 0.105).opacity(0.87) }

    // MARK: Layout

    /// Height of everything at the bottom.
    private func shelf(_ room: Double) -> Double {
        if let p = model.panel { return PanelView.height(p, room) }
        if let s = desk.sub { return PhotoSubView.height(s) }
        return content(room) + Self.modes
    }

    private func content(_ room: Double) -> Double {
        let tight = room < 640
        switch desk.mode {
        case .styles: return 172
        case .looks: return 226
        case .retouch: return tight ? 210 : RetouchPanel.height
        case .crop: return 184
        case .adjust: return tight ? 214 : 250
        case .masking: return tight && model.selectedArea != nil ? 232 : MaskingPanel.height(model.selectedArea != nil)
        case .eraser: return EraserPanel.height
        case .effects: return min(310, room * 0.42)
        case .text, .stickers, .add, .cutout, .canvas: return TileBar.height + 8
        }
    }

    /// Where the photo lies between the header and the panel. A tall one may go a little under the panel rather than shrink.
    private func place(_ area: CGRect) -> CGRect {
        let a = PhotoCanvas.aspect(model, desk), r = desk.mode == .crop && model.panel == nil ? area.insetBy(dx: CropFrame.reach, dy: 16) : area
        let covers = desk.mode.covers && desk.sub == nil && model.panel == nil, h = min(r.width / a, covers ? r.height / 0.8 : r.height), w = h * a
        return CGRect(x: r.midX - w / 2, y: h > r.height ? r.minY : r.midY - h / 2, width: w, height: h)
    }

    // MARK: Top

    private var header: some View {
        HStack {
            Button(action: close) { Image(systemName: "chevron.left").font(.title3.weight(.medium)).frame(width: 46, height: 46).background(.white.opacity(0.1), in: .circle).overlay(Circle().strokeBorder(.white.opacity(0.14))) }.accessibilityLabel("Close")
            Spacer()
            HStack(spacing: 0) {
                Menu {
                    Button("Redo", systemImage: "arrow.uturn.forward") { model.redo() }.disabled(model.redoStack.isEmpty)
                    Button("Remove all changes", systemImage: "arrow.counterclockwise") { asking = true }
                } label: {
                    icon("arrow.uturn.backward").overlay(alignment: .bottomTrailing) { Image(systemName: "arrowtriangle.down.fill").font(.system(size: 6)).rotationEffect(.degrees(-45)).padding(9) }.opacity(model.undoStack.isEmpty ? 0.4 : 1)
                } primaryAction: { model.undo() }.accessibilityLabel("Undo").accessibilityHint("Hold for redo")
                Button { finish { sharing = SharedFile(url: $0) } } label: { icon("square.and.arrow.up") }.accessibilityLabel("Share")
                Button { finish(save) } label: { icon("square.and.arrow.down") }.accessibilityLabel("Save to Photos")
                Menu {
                    Button("Size and format", systemImage: "gearshape") { options = true }
                    Divider()
                    Button("Copy edits", systemImage: "doc.on.doc") { if let c = model.project.clips.first { StyleShelf.shared.copied = PhotoStyle(name: "Copied", group: "", look: c.look, lookAmount: c.lookAmount, adjust: c.adjust); desk.say("Edits copied") } }
                    Button("Paste edits", systemImage: "doc.on.clipboard") { if let s = StyleShelf.shared.copied { model.editClip { s.put(on: &$0) }; desk.say("Edits pasted") } }.disabled(StyleShelf.shared.copied == nil || model.selectedClip == nil)
                    Divider()
                    Button("Remove all changes", systemImage: "arrow.counterclockwise", role: .destructive) { asking = true }
                } label: { icon("ellipsis") }.accessibilityLabel("More")
            }
            .padding(.horizontal, 6).background(.white.opacity(0.1), in: .capsule).overlay(Capsule().strokeBorder(.white.opacity(0.14)))
        }
        .buttonStyle(.plain).tint(.white).padding(.horizontal, 14)
    }
    private func icon(_ n: String) -> some View { Image(systemName: n).font(.system(size: 18, weight: .medium)).foregroundStyle(.white).frame(width: 50, height: 46).contentShape(.rect) }

    // MARK: Saving

    private func finish(_ then: @escaping (URL) -> Void) {
        let p = model.project, folder = model.folder
        model.run("Preparing the photo") { then(try await Exporter.photo(p, folder: folder)) }
    }

    private func save(_ url: URL) {
        Task {
            defer { try? FileManager.default.removeItem(at: url) }
            guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { model.alert = "Allow adding to Photos in Settings, or use Share."; return }
            do {
                try await PHPhotoLibrary.shared().performChanges { @Sendable in PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil) }
                desk.say("Saved to Photos")
            } catch { model.alert = error.localizedDescription }
        }
    }

    // MARK: Bottom

    @ViewBuilder private func bottom(_ room: Double) -> some View {
        if let p = model.panel, p != .effects { PanelView(model: model, desk: desk, panel: p, room: room).id(p) }
        else if let s = desk.sub { PhotoSubView(model: model, desk: desk, sub: s).frame(maxWidth: 640).frame(height: PhotoSubView.height(s)).id(s) }
        else {
            VStack(spacing: 0) {
                Group {
                    switch desk.mode {
                    case .styles: StylesPanel(model: model)
                    case .looks: LooksPanel(model: model)
                    case .retouch: RetouchPanel(model: model)
                    case .crop: crop
                    case .adjust: VStack(spacing: 0) { AdjustPageView(model: model, desk: desk, page: desk.page).id(desk.page); TileBar(items: pages) }
                    case .masking: MaskingPanel(model: model, desk: desk)
                    case .eraser: EraserPanel(model: model, desk: desk)
                    case .effects: EffectsPanel(model: model).padding(.top, 10)
                    case .text, .stickers, .add, .cutout, .canvas: TileBar(items: tiles)
                    }
                }
                .frame(maxWidth: 640).frame(height: content(room), alignment: .top)
                Theme.line.frame(height: 1)
                ModeBar(now: desk.mode) { m in
                    desk.choose(m, model)
                    if m == .stickers, model.selectedText == nil { model.panel = .stickers }
                    if m == .add, model.project.overlays.isEmpty { choosing = true }
                }
            }
        }
    }

    private var pages: [TileBar.Item] {
        let a = model.adjustments
        return [TileBar.Item("Auto", "wand.and.rays", on: desk.auto.map { $0.after == a } ?? false, line: true) { automatic() }]
            + AdjustPage.allCases.map { p in TileBar.Item(p.rawValue, p.icon, on: desk.page == p, dot: p.isOn(a)) { desk.page = p } }
            + [TileBar.Item("Reset", "arrow.counterclockwise") { model.setAdjust(nil) { $0 = Adjustments() } }]
    }

    private func automatic() {
        guard let c = model.selectedClip else { return }
        if let a = desk.auto, a.after == c.adjust { desk.auto = nil; return model.editClip { $0.adjust = a.before } }
        let before = c.adjust
        Task { await model.autoEnhance(); if let now = model.selectedClip?.adjust { desk.auto = (before, now) } }
    }

    @ViewBuilder private var crop: some View {
        if let c = model.selectedClip {
            CropControls(clip: c, ratio: $desk.ratio, turn: { model.quarterTurn() }, level: { model.level(desk) }) { k, f in model.editClip(k, f) }.padding(.top, 8)
        }
    }

    private func open(_ id: String, _ icon: String, _ p: Panel, on: Bool = false) -> TileBar.Item { TileBar.Item(id, icon, dot: on) { model.panel = p } }

    /// What can be done with the chosen text, sticker or added photo, or what there is to add.
    private var tiles: [TileBar.Item] {
        let done = TileBar.Item("Done", "checkmark") { model.selectBase() }, copy = TileBar.Item("Duplicate", "plus.square.on.square") { model.duplicateSelected() }, bin = TileBar.Item("Delete", "trash") { model.deleteSelected(); model.selectBase() }
        let move = open("Transform", "arrow.up.and.down.and.arrow.left.and.right", .transform)
        if let t = model.selectedText {
            if t.isSticker { return [open("Change", "face.smiling", .text), move, copy, bin, done] }
            let group = t.group == nil ? [] : [TileBar.Item("Separate lines", "rectangle.split.1x2") { model.ungroup() }, TileBar.Item("Delete all", "trash.slash") { model.deleteDesign(); model.selectBase() }]
            return [open("Edit", "character.cursor.ibeam", .text), open("Style", "textformat", .textStyle), open("Templates", "textformat.alt", .designs)] + group + [move, copy, bin, done]
        }
        guard let c = model.selectedClip else { return [done] }
        switch desk.mode {
        case .text: return [TileBar.Item("Add text", "plus") { model.addText("Your text"); model.panel = .text }, open("Templates", "textformat.alt", .designs)]
        case .stickers: return [open("Add sticker", "plus", .stickers)]
        case .add:
            guard case .overlay = model.selection else { return [TileBar.Item("Choose photos", "photo.badge.plus") { choosing = true }] }
            return [move, open("Blend", "circle.lefthalf.striped.horizontal", .blend, on: c.blend != .normal), open("Shape", "star.square.on.square", .mask, on: c.mask.shape != .none), TileBar.Item("In front", "square.2.layers.3d.top.filled") { model.toFront() },
                    copy, bin, TileBar.Item("Add another", "photo.badge.plus") { choosing = true }, done]
        case .cutout:
            let bare = model.project.background.color.a < 0.01 && model.project.background.blur == 0
            return [TileBar.Item("Remove background", "person.and.background.dotted", on: c.cutout, line: true) { model.toggleCutout() }, open("Behind it", "rectangle.fill", .background), TileBar.Item("See-through", "checkerboard.rectangle", on: bare) { model.change { $0.background.color = bare ? .white : .clear; $0.background.blur = 0 } },
                    open("Colour key", "eyedropper", .chroma, on: c.chroma != nil), open("Shape", "star.square.on.square", .mask, on: c.mask.shape != .none)]
        default:
            return [open("Format", "aspectratio", .canvas, on: model.project.ratio != .original), open("Background", "rectangle.fill", .background), TileBar.Item("Fill", "arrow.up.left.and.arrow.down.right", on: c.fill) { model.editClip { $0.fill.toggle() } }, move]
        }
    }
}

/// One icon for each tool. The chosen one shows its name.
private struct ModeBar: View {
    let now: PhotoMode, pick: (PhotoMode) -> Void
    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(PhotoMode.allCases) { m in
                        let on = m == now
                        Button { pick(m) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: m.icon).font(.system(size: 19, weight: on ? .semibold : .regular))
                                if on { Text(m.rawValue).font(.subheadline.weight(.semibold)).fixedSize() }
                            }
                            .foregroundStyle(on ? .black : .white.opacity(0.85)).padding(.horizontal, on ? 13 : 0).frame(minWidth: 50).frame(height: 44).background(on ? Theme.accent : .clear, in: .rect(cornerRadius: 9)).contentShape(.rect)
                        }.buttonStyle(.plain).id(m).accessibilityLabel(m.rawValue).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }.padding(.horizontal, 12).frame(maxHeight: .infinity)
            }
            .onAppear { reader.scrollTo(now, anchor: .center) }
            .onChange(of: now) { withAnimation(.snappy(duration: 0.25)) { reader.scrollTo(now, anchor: .center) } }
        }
        .frame(height: PhotoEditorView.modes - 1).animation(.snappy(duration: 0.2), value: now).probe("row modes")
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ v: UIActivityViewController, context: Context) {}
}

/// What is being done, how far it is, and a way out.
struct BusyView: View {
    let busy: EditorModel.Busy, cancel: () -> Void
    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 14) {
                if let p = busy.progress { ProgressView(value: min(max(p, 0), 1)).frame(width: 170) } else { ProgressView() }
                Text(busy.title).font(.subheadline)
                Button("Cancel", action: cancel).font(.footnote).foregroundStyle(Theme.dim).frame(minHeight: 32)
            }
            .padding(24).background(Theme.raised, in: .rect(cornerRadius: 18))
        }
    }
}

extension EnvironmentValues { @Entry var ringSliders = false }
