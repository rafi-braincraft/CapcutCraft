import AVFoundation
import SwiftUI

struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }
    func makeUIView(context: Context) -> Surface {
        let v = Surface()
        (v.layer as! AVPlayerLayer).player = player
        (v.layer as! AVPlayerLayer).videoGravity = .resizeAspect
        return v
    }
    func updateUIView(_ v: Surface, context: Context) {}
}

struct CanvasView: View {
    @Bindable var model: EditorModel
    @Bindable var desk: PhotoDesk

    var body: some View {
        ZStack(alignment: .top) {
            // While it plays the finished picture is on show, so a crop can be judged in motion.
            if model.panel == .crop, !model.playing, let c = model.selectedClip { ClipCrop(model: model, desk: desk, clip: c).padding(.horizontal, -8) } else { picture }
            if let t = desk.pointing?.hint ?? desk.note { Text(t).font(.footnote.weight(.medium)).padding(.horizontal, 14).frame(height: 32).background(.black.opacity(0.7), in: .capsule).padding(.top, 12).allowsHitTesting(false) }
        }
    }

    private var picture: some View {
        GeometryReader { geo in
            let a = model.project.aspect, box = geo.size
            let size = box.width / max(box.height, 1) > a ? CGSize(width: box.height * a, height: box.height) : CGSize(width: box.width, height: box.width / a)
            ZStack {
                if model.usesPump {
                    if let f = model.frame { Image(decorative: f, scale: 1).resizable().frame(width: size.width, height: size.height) } else { Color.black }
                } else { PlayerSurface(player: model.player).frame(width: size.width, height: size.height) }
                if model.panel == .adjust, desk.maskPage == .depth, let a = model.selectedArea?.area, a.kind == .circle || a.kind == .gradient {
                    AreaHandles(area: a, size: size) { k, f in model.editEffect(k) { e in if var a = e.area { f(&a.shape); e.area = a } } } moving: { model.pause() }
                } else {
                    CanvasHandles(model: model, size: size) { p in
                        guard desk.pointing != nil else { return false }
                        desk.point(at: CGPoint(x: p.x / size.width, y: p.y / size.height), model)
                        return true
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .probe("picture")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Everything over the picture: the frame of what is selected, guides, and the fingers that move it.
struct CanvasHandles: View {
    @Bindable var model: EditorModel
    let size: CGSize
    /// Whether a tap was meant for something else than choosing what lies under it.
    var taken: (CGPoint) -> Bool = { _ in false }
    @State private var base: Transform2D?
    @State private var guides: (x: Bool, y: Bool) = (false, false)
    @State private var focusBase: [Double]?

    var body: some View {
        ZStack {
            if guides.x { Rectangle().fill(Theme.accent).frame(width: 1, height: size.height) }
            if guides.y { Rectangle().fill(Theme.accent).frame(width: size.width, height: 1) }
            if !model.playing, let item = model.placeable, visible { outline(item, size) }
            if model.panel == .effects || model.isPhoto, let e = model.selectedEffect, e.kind == .effect, EffectTemplates.uses(EffectTemplates.steps(e.name, mix: e.tuning?.layers)).contains("p") { focus(e, size) }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(.rect)
        .gesture(drag(size))
        .simultaneousGesture(MagnifyGesture()
            .onChanged { v in begin(); model.place("scale") { $0.scale = min(max(base!.scale * v.magnification, 0.05), 12) } }
            .onEnded { _ in end() })
        .simultaneousGesture(RotateGesture()
            .onChanged { v in
                begin()
                var d = base!.rotation + v.rotation.degrees
                let near = (d / 90).rounded() * 90
                if abs(d - near) < 4 { d = near }
                model.place("scale") { $0.rotation = d }
            }
            .onEnded { _ in end() })
        .onTapGesture { p in if !taken(p) { model.pick(p, size) } }
    }

    /// The point an effect is centred on.
    private func focus(_ e: EffectItem, _ size: CGSize) -> some View {
        let p = e.tuning?.point ?? [0, 0]
        return ZStack { Circle().strokeBorder(.white, lineWidth: 2); Circle().fill(.white).frame(width: 5) }
            .shadow(color: .black.opacity(0.6), radius: 2).frame(width: 40, height: 40).frame(width: 60, height: 60).contentShape(.circle)
            .offset(x: p[0] * size.width, y: p[1] * size.height)
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in
                    let from = focusBase ?? p
                    if focusBase == nil { focusBase = p }
                    func near(_ x: Double) -> Double { abs(x) < 0.02 ? 0 : min(max(x, -0.5), 0.5) }
                    model.editEffect("point") { var t = $0.tuning ?? EffectTuning(); t.point = [near(from[0] + v.translation.width / size.width), near(from[1] + v.translation.height / size.height)]; $0.tuning = t }
                }
                .onEnded { _ in focusBase = nil })
            .accessibilityLabel("Focus point")
    }

    private var visible: Bool {
        let t = model.localTime, d = model.selectedClip?.duration ?? model.selectedText?.duration ?? 0
        return t >= -0.01 && t <= d + 0.01
    }
    private func begin() { if base == nil { model.pause(); base = model.placeable?.transform(at: model.localTime) ?? Transform2D() } }
    private func end() { base = nil; guides = (false, false) }

    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                guard model.placeable != nil else { return }
                begin()
                var x = base!.x + v.translation.width / size.width, y = base!.y + v.translation.height / size.height
                guides = (abs(x) < 0.015, abs(y) < 0.015)
                if guides.x { x = 0 }
                if guides.y { y = 0 }
                model.place("move") { $0.x = x; $0.y = y }
            }
            .onEnded { _ in end() }
    }

    private func outline(_ item: any Placeable, _ size: CGSize) -> some View {
        let t = item.transform(at: model.localTime), e = model.extent(item, size)
        let w = max(e.width * t.scale, 20), h = max(e.height * t.scale, 20)
        return Rectangle().strokeBorder(.white, lineWidth: 1.5)
            .frame(width: w, height: h)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 24, height: 24).background(.white, in: .circle).frame(width: 44, height: 44).contentShape(.circle)
                    .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { v in
                            begin()
                            let r = base!.rotation * .pi / 180, bw = e.width * base!.scale / 2, bh = e.height * base!.scale / 2
                            let from = CGPoint(x: bw * cos(r) - bh * sin(r), y: bw * sin(r) + bh * cos(r))
                            let to = CGPoint(x: from.x + v.translation.width, y: from.y + v.translation.height)
                            let k = hypot(to.x, to.y) / max(hypot(from.x, from.y), 1), turn = (atan2(to.y, to.x) - atan2(from.y, from.x)) * 180 / .pi
                            model.place("scale") { $0.scale = min(max(base!.scale * k, 0.05), 12); $0.rotation = abs(base!.rotation + turn) < 4 ? 0 : base!.rotation + turn }
                        }
                        .onEnded { _ in end() })
                    .offset(x: 22, y: 22)
                    .accessibilityLabel("Resize and rotate")
            }
            .overlay(alignment: .topLeading) {
                if !(item is Clip && model.project.clips.contains { $0.id == item.id }) {
                    Button { model.deleteSelected() } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.black).frame(width: 24, height: 24).background(.white, in: .circle).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain).offset(x: -22, y: -22).accessibilityLabel("Delete")
                }
            }
            .rotationEffect(.degrees(t.rotation))
            .offset(x: t.x * size.width, y: t.y * size.height)
    }
}

extension EditorModel {
    /// How large an item is on a canvas of `size`, before its own scale.
    func extent(_ item: any Placeable, _ size: CGSize) -> CGSize {
        if let c = item as? Clip { return SceneRenderer.fitSize(c, in: size) }
        if let t = item as? TextItem {
            // Measured at a fixed size so the text cache is reused between layouts.
            let ref = project.size(short: 720), s = TextRenderer.size(t, canvas: ref)
            return CGSize(width: s.width * size.width / ref.width, height: s.height * size.height / ref.height)
        }
        return .zero
    }

    /// Selects whatever lies under a finger, topmost first.
    func pick(_ p: CGPoint, _ size: CGSize) {
        let now = playhead, project = project
        func hit(_ item: any Placeable, _ start: Double) -> Bool {
            let t = item.transform(at: now - start), e = extent(item, size), r = -t.rotation * .pi / 180
            let dx = p.x - size.width * (0.5 + t.x), dy = p.y - size.height * (0.5 + t.y)
            let x = dx * cos(r) - dy * sin(r), y = dx * sin(r) + dy * cos(r)
            return abs(x) <= max(e.width * t.scale / 2, 22) && abs(y) <= max(e.height * t.scale / 2, 22)
        }
        for i in project.texts.sorted(by: { $0.lane > $1.lane }) where now >= i.start && now <= i.end && hit(i, i.start) {
            if selection == .text(i.id) { panel = .text } else { selection = .text(i.id); panel = nil }
            return
        }
        for o in project.overlays.sorted(by: { $0.lane > $1.lane }) where now >= o.start && now <= o.start + o.duration && hit(o, o.start) {
            selection = .overlay(o.id); panel = nil
            return
        }
        if let c = project.placed.last(where: { now >= $0.start && now <= $0.end }), hit(c.clip, c.start) {
            selection = selection == .clip(c.clip.id) && !project.isPhoto ? nil : .clip(c.clip.id)
        } else { selection = nil }
        panel = nil
    }
}
