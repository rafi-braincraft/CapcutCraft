import SwiftUI

// MARK: Styles and looks

/// Rows of small pictures, each showing what the photo would become.
struct StylesPanel: View {
    @Bindable var model: EditorModel
    @State private var group = PhotoStyle.groups[0]
    @State private var naming = false
    @State private var name = ""
    private let shelf = StyleShelf.shared

    var body: some View {
        let clip = model.selectedClip, list = group == StyleShelf.group ? shelf.mine : PhotoStyle.all.filter { $0.group == group }
        VStack(spacing: 10) {
            ChipRow(items: PhotoStyle.groups + [StyleShelf.group], selected: group) { group = $0 }.padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    if group == StyleShelf.group {
                        IconTile(title: "Save current", icon: "plus") { name = ""; naming = true }.disabled(clip.map { $0.look == nil && $0.adjust.isIdentity } ?? true)
                    } else {
                        IconTile(title: "None", icon: "circle.slash", on: clip.map { $0.look == nil && $0.adjust.isIdentity } ?? false) { model.editClip { $0.look = nil; $0.lookAmount = 1; $0.adjust = Adjustments() } }
                    }
                    ForEach(list) { s in
                        Tile(model: model, title: s.name, on: clip.map(s.matches) ?? false, size: CGSize(width: 78, height: 84)) { StylesPanel.show(s, on: $0) } action: { model.editClip { s.put(on: &$0) } }
                            .contextMenu { if s.group == StyleShelf.group { Button("Delete style", systemImage: "trash", role: .destructive) { shelf.remove(s) } } }
                    }
                }.padding(.horizontal, 16)
            }
            .id(group).frame(height: 106).probe("row styles")
            if group == StyleShelf.group, shelf.mine.isEmpty { Text("Edit a picture the way you like it, then save it here to use on others.").font(.caption).foregroundStyle(Theme.dim).padding(.horizontal, 16) }
        }
        .padding(.top, 12)
        .alert("Save as a style", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save") { if let c = model.selectedClip { shelf.add(name, from: c) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Keeps the look and every slider of the Adjust tool.") }
    }

    nonisolated static func show(_ s: PhotoStyle, on i: CIImage) -> CIImage {
        ColorEngine.look(ColorEngine.adjust(i, s.adjust, time: 0) { Craft.Depth.read(i, file: nil) }, s.look, s.lookAmount)
    }
}

struct LooksPanel: View {
    @Bindable var model: EditorModel
    @State private var group = ""
    private static let groups = NSOrderedSet(array: Look.all.map(\.group)).array as! [String]

    var body: some View {
        let clip = model.selectedClip, now = Self.groups.contains(group) ? group : Self.groups[0]
        VStack(spacing: 8) {
            RingSlider(title: clip?.look ?? "No look", value: clip?.look == nil ? 0 : clip?.lookAmount ?? 1, range: 0...1, neutral: clip?.look == nil ? 0 : 1) { v in model.editClip("look") { $0.lookAmount = v } }
                .padding(.horizontal, 16).disabled(clip?.look == nil).opacity(clip?.look == nil ? 0.45 : 1)
            ChipRow(items: Self.groups, selected: now) { group = $0 }.padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    IconTile(title: "None", icon: "circle.slash", on: clip?.look == nil) { model.editClip { $0.look = nil; $0.lookAmount = 1 } }
                    ForEach(Look.all.filter { $0.group == now }, id: \.name) { l in
                        Tile(model: model, title: l.name, on: clip?.look == l.name, size: CGSize(width: 78, height: 84)) { ColorEngine.look($0, l.name, 1) } action: { model.editClip { $0.look = l.name } }
                    }
                }.padding(.horizontal, 16)
            }
            .id(now).frame(height: 106).probe("row looks")
        }
        .padding(.top, 8)
        .onAppear { group = clip?.look.flatMap { Look.byName[$0]?.group } ?? Self.groups[0] }
    }
}

struct IconTile: View {
    var title: String, icon: String, on = false, act: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: act) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title3).foregroundStyle(on ? Theme.accent : .white.opacity(0.75)).frame(width: 78, height: 84).background(.white.opacity(0.08), in: .rect(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(on ? Theme.accent : .clear, lineWidth: 2.5))
                Text(title).font(.caption2).lineLimit(1).foregroundStyle(on ? Theme.accent : .white)
            }.opacity(enabled ? 1 : 0.4)
        }.buttonStyle(.plain)
    }
}

// MARK: Retouch

struct RetouchPanel: View {
    @Bindable var model: EditorModel
    @State private var page = "Skin"
    @State private var faces: Int?
    @Environment(\.ringSliders) private var rings
    static let height = 172 + TileBar.height
    private static let pages: [(String, String, [BeautyKey])] = [("Skin", "wand.and.stars", [.smooth, .evenTone, .matte, .brighten]), ("Eyes", "eye", [.eyes, .enlargeEyes, .eyeColor]), ("Features", "face.smiling", [.teeth, .slim, .nose])]
    private static let natural: [BeautyKey: Double] = [.smooth: 0.35, .evenTone: 0.25, .brighten: 0.15, .teeth: 0.25, .eyes: 0.3]

    var body: some View {
        let b = model.selectedClip?.beauty ?? Beauty(), still = model.selectedClip?.isImage != false
        VStack(spacing: 0) {
            if faces == 0, still {
                VStack(spacing: 8) {
                    Image(systemName: "face.dashed").font(.title)
                    Text("No face found in this photo. Retouching needs one that looks towards the camera.").font(.subheadline).multilineTextAlignment(.center)
                }.foregroundStyle(Theme.dim).padding(.horizontal, 40).frame(maxWidth: .infinity, maxHeight: .infinity).probe("row no face")
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: rings ? 4 : 0) {
                        if faces == 0 { Text("No face in this moment. The sliders work wherever one shows up.").font(.caption).foregroundStyle(Theme.dim).frame(maxWidth: .infinity, alignment: .leading) }
                        ForEach(Self.pages.first { $0.0 == page }?.2 ?? [], id: \.self) { k in
                            RingSlider(title: k.title, value: b[k], range: k.isPositiveOnly ? 0...1 : -1...1) { v in set(k.rawValue) { $0[k] = v } }
                            if k == .eyeColor, b[k] > 0 { RingSlider(title: "Colour of the eyes", value: b.eyeHue, range: 0...1, neutral: 0.58, colors: (0...6).map { Color(hue: Double($0) / 6, saturation: 0.8, brightness: 0.95) }, format: { "\(Int($0 * 360))°" }) { v in set("eyehue") { $0.eyeHue = v } } }
                        }
                    }.padding(.horizontal, 16).padding(.vertical, rings ? 12 : 4)
                }.id(page).opacity(faces == nil && still ? 0.5 : 1).probe("pane")
                TileBar(items: [TileBar.Item("Natural", "wand.and.rays", on: Self.natural.allSatisfy { b[$0.key] == $0.value } && b.values.count == Self.natural.count, line: true) { set(nil) { b in b.values = [:]; for (k, v) in Self.natural { b[k] = v } } }]
                    + Self.pages.map { p in TileBar.Item(p.0, p.1, on: page == p.0, dot: p.2.contains { b[$0] != 0 }) { page = p.0 } }
                    + [TileBar.Item("Reset", "arrow.counterclockwise") { model.editClip { $0.beauty = nil } }])
            }
        }
        .task(id: moment) { if let c = model.selectedClip, !model.playing { if c.isImage { faces = nil }; faces = await PhotoTools.faces(c, time: model.sourceTime, in: model.folder) } }
    }

    /// Faces are counted again when another half second of a video is on show, but not while it plays.
    private var moment: String { "\(model.selectedClip?.media.file ?? "") \(model.playing ? -1 : (model.sourceTime * 2).rounded())" }

    private func set(_ key: String?, _ f: @escaping (inout Beauty) -> Void) {
        model.editClip(key.map { "beauty" + $0 }) { c in var b = c.beauty ?? Beauty(); f(&b); c.beauty = b.isIdentity ? nil : b }
    }
}

// MARK: Masking

/// Adjustments that work on one part of the photo.
struct MaskingPanel: View {
    @Bindable var model: EditorModel
    @Bindable var desk: PhotoDesk
    static func height(_ any: Bool) -> Double { any ? 262 : 206 }

    var body: some View {
        VStack(spacing: 0) {
            if let e = model.selectedArea, let area = e.area {
                HStack(spacing: 8) {
                    Menu { adders } label: { Image(systemName: "plus").font(.body.weight(.semibold)).frame(width: 40, height: 36).background(.white.opacity(0.12), in: .capsule).foregroundStyle(.white) }.accessibilityLabel("Add a mask")
                    ScrollViewReader { reader in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(model.areas.enumerated()), id: \.element.id) { n, a in Chip(title: "\(n + 1) \(a.area?.kind.title ?? "")", on: a.id == e.id) { model.selection = .effect(a.id); desk.tinted = true }.id(a.id).probe("mask button \(n)") }
                            }
                        }
                        // A new mask's button needs its place in the row before the row can move to it.
                        .task(id: e.id) {
                            try? await Task.sleep(for: .milliseconds(60))
                            if !Task.isCancelled { withAnimation(.snappy(duration: 0.25)) { reader.scrollTo(e.id, anchor: .center) } }
                        }
                    }
                    Button { desk.tinted.toggle() } label: { Image(systemName: desk.tinted ? "eye.fill" : "eye").foregroundStyle(desk.tinted ? Theme.accent : .white).frame(width: 40, height: 40) }.accessibilityLabel("Show the area")
                    Button { model.deleteSelected(); model.selection = model.areas.last.map { .effect($0.id) } ?? model.baseSelection } label: { Image(systemName: "trash").frame(width: 40, height: 40) }.accessibilityLabel("Delete mask")
                }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 50).probe("row masks")
                if desk.maskPage == .depth { AreaControls(model: model, desk: desk, area: area) } else { AdjustPageView(model: model, desk: desk, page: desk.maskPage, local: true).onChange(of: e.adjust) { desk.tinted = false } }
                TileBar(items: [TileBar.Item("Area", area.kind.icon, on: desk.maskPage == .depth, line: true) { desk.maskPage = .depth; desk.tinted = true }]
                    + [AdjustPage.light, .color, .blur, .effects, .detail].map { p in TileBar.Item(p.rawValue, p.icon, on: desk.maskPage == p, dot: p.isOn(e.adjust)) { desk.maskPage = p } })
            } else {
                Text("Change only one part of the photo. What should it be?").font(.subheadline).foregroundStyle(.white.opacity(0.78)).multilineTextAlignment(.center).padding(.horizontal, 24).padding(.top, 22)
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    ForEach(AreaMask.Kind.allCases, id: \.self) { k in
                        Button { add(k) } label: {
                            VStack(spacing: 8) {
                                Image(systemName: k.icon).font(.system(size: 21)).frame(width: 58, height: 58).background(.white.opacity(0.09), in: .rect(cornerRadius: 12))
                                Text(k.title).font(.system(size: 11)).lineLimit(1).fixedSize()
                            }.frame(maxWidth: .infinity)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 12).padding(.bottom, 24).probe("row mask kinds")
            }
        }
    }

    @ViewBuilder private var adders: some View { ForEach(AreaMask.Kind.allCases, id: \.self) { k in Button(k.title, systemImage: k.icon) { add(k) } } }
    private func add(_ k: AreaMask.Kind) { model.addArea(k); desk.tinted = true; desk.rubbing = false; desk.maskPage = k == .brush || k == .circle || k == .gradient ? .depth : .light }

}

/// What there is to set for one area: how soft its edge is, which side it means, and the brush.
struct AreaControls: View {
    @Bindable var model: EditorModel
    @Bindable var desk: PhotoDesk
    let area: AreaMask

    private func change(_ key: String?, _ f: @escaping (inout AreaMask) -> Void) { model.editEffect(key) { e in if var a = e.area { f(&a); e.area = a } } }

    var body: some View {
        let a = area
        return VStack(spacing: 4) {
            switch a.kind {
            case .subject, .background:
                Text(model.isPhoto ? (a.kind == .subject ? "Everything that stands out: people, animals, objects." : "Everything behind whoever or whatever stands out.") : (a.kind == .subject ? "Everyone in the picture, wherever they go." : "Everything around the people in the picture.")).font(.subheadline).foregroundStyle(Theme.dim).padding(.top, 14)
                if model.isPhoto { Chip(title: a.kind == .subject ? "Use the background instead" : "Use the subject instead", on: false) { change(nil) { $0.kind = a.kind == .subject ? .background : .subject } }.padding(.top, 8) }
            case .circle, .gradient:
                RingSlider(title: "Softness", value: a.shape.feather, range: 0.02...1, neutral: 0.5) { v in change("soft") { $0.shape.feather = v } }
                HStack(spacing: 8) {
                    SmallSwitch(title: a.kind == .circle ? "Outside instead" : "Other side", on: a.shape.inverted) { v in change(nil) { $0.shape.inverted = v } }
                    Spacer()
                }
                Text(a.kind == .circle ? "Drag the circle, pinch it, or pull its handles." : "Drag the line, or turn it with its handle.").font(.caption).foregroundStyle(Theme.dim)
            case .brush:
                HStack(spacing: 8) {
                    Chip(title: "Paint", on: !desk.rubbing) { desk.rubbing = false }
                    Chip(title: "Rub out", on: desk.rubbing) { desk.rubbing = true }
                    Spacer()
                    Chip(title: "Clear", on: false) { change(nil) { $0.strokes = [] } }
                }.padding(.top, 4)
                HStack(spacing: 22) {
                    RingSlider(title: "Brush size", value: desk.brush, range: 8...110, neutral: 34, format: { "\(Int($0))" }) { desk.brush = $0 }
                    RingSlider(title: "Softness", value: a.shape.feather, range: 0...1, neutral: 0.5) { v in change("soft") { $0.shape.feather = v } }
                }
            }
        }.padding(.horizontal, 16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: Eraser

struct EraserPanel: View {
    @Bindable var model: EditorModel
    @Bindable var desk: PhotoDesk
    static let height = 150.0
    var body: some View {
        VStack(spacing: 10) {
            RingSlider(title: "Brush size", value: desk.brush, range: 8...110, neutral: 34, format: { "\(Int($0))" }) { desk.brush = $0 }.padding(.top, 10)
            HStack(spacing: 10) {
                Chip(title: "Take back", on: false) { _ = desk.strokes.popLast() }.disabled(desk.strokes.isEmpty)
                Chip(title: "Clear", on: false) { desk.strokes = [] }.disabled(desk.strokes.isEmpty)
                Spacer()
                Button { model.erase(desk.strokes) { desk.strokes = [] } } label: {
                    Label("Remove", systemImage: "eraser.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.black).padding(.horizontal, 20).frame(height: 42).background(Theme.accent, in: .capsule)
                }.buttonStyle(.plain).disabled(desk.strokes.isEmpty)
            }.opacity(desk.strokes.isEmpty ? 0.45 : 1).probe("row eraser")
            Text(desk.strokes.isEmpty ? "Paint over what should go. Two fingers zoom in." : "The gap is filled with the surroundings. Works best on ground, walls, sky and water.").font(.caption).foregroundStyle(Theme.dim).lineLimit(1).minimumScaleFactor(0.8)
        }.padding(.horizontal, 16)
    }
}
