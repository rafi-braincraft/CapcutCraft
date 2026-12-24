import SwiftUI

/// The photo with whatever is being pointed at, painted or moved on top of it.
struct PhotoCanvas: View, Animatable {
    let model: EditorModel
    @Bindable var desk: PhotoDesk
    /// Where the photo lies on its way to `rest`.
    var place: CGRect
    let rest: CGRect

    var animatableData: CGRect.AnimatableData {
        get { place.animatableData }
        set { place.animatableData = newValue }
    }

    private var cropping: Bool { desk.mode == .crop && model.selectedClip != nil }
    /// Something that lies over the photo is chosen, and fingers move that.
    private var holdsItem: Bool { if desk.mode == .crop || desk.mode == .eraser { return false }; switch model.selection { case .text, .overlay: return true; case .effect: return desk.mode == .effects; default: return false } }

    var body: some View {
        let shown = scene, frame = desk.stage.frame(place), area = model.selectedArea?.area
        ZStack(alignment: .topLeading) {
            PhotoStage(key: shown.key, aspect: shown.aspect, frame: frame, rest: rest, detail: Double(model.project.photoSide ?? 1080), clear: model.project.background.color.a < 1 && !cropping, state: desk.stage,
                       touches: StageTouches(tap: { tap($0, frame) }, hold: { desk.stage.original = $0 && !cropping }, paint: paints ? { paint($0, $1, $2, frame) } : nil), scene: shown.scene)
            Color.clear.frame(width: frame.width, height: frame.height).probe("picture").position(x: frame.midX, y: frame.midY).allowsHitTesting(false)
            if cropping, let c = model.selectedClip {
                CropFrame(clip: c, size: frame.size, ratio: desk.ratio) { r in model.editClip("crop") { $0.crop = r } }.position(x: frame.midX, y: frame.midY)
            } else if desk.mode == .eraser {
                Painted(strokes: desk.strokes + (desk.stroke.map { [$0] } ?? [])).frame(width: frame.width, height: frame.height).clipped().position(x: frame.midX, y: frame.midY).allowsHitTesting(false)
            } else if desk.mode == .masking, desk.maskPage == .depth, let area, area.kind == .circle || area.kind == .gradient {
                AreaHandles(area: area, size: frame.size) { k, f in model.editEffect(k) { e in if var a = e.area { f(&a.shape); e.area = a } } } moving: { desk.tinted = true }
                    .frame(width: frame.width, height: frame.height).position(x: frame.midX, y: frame.midY)
            } else if holdsItem {
                CanvasHandles(model: model, size: frame.size).position(x: frame.midX, y: frame.midY)
            }
            if let d = desk.pointing { hint(d.hint, frame) }
            if desk.stage.original { hint("Original", frame) }
        }
    }

    private func hint(_ t: String, _ f: CGRect) -> some View {
        Text(t).font(.footnote.weight(.medium)).padding(.horizontal, 14).frame(height: 32).background(.black.opacity(0.7), in: .capsule).position(x: rest.midX, y: max(f.minY, rest.minY) + 28).allowsHitTesting(false)
    }

    // MARK: What is drawn

    private var paints: Bool { desk.mode == .eraser || (desk.mode == .masking && desk.maskPage == .depth && model.selectedArea?.area?.kind == .brush) }

    private var scene: (key: Int, aspect: Double, scene: RenderScene) {
        var p = model.project, reveal: UUID?
        if cropping, let c = model.selectedClip { p = Self.uncropped(c) } else if desk.stage.original { p = Self.original(p) } else if desk.mode == .masking, let e = model.selectedArea {
            if desk.tinted || desk.stroke != nil { reveal = e.id }
            // The stroke under the finger joins the project once it is finished.
            if let s = desk.stroke, let i = p.effects.firstIndex(where: { $0.id == e.id }) { p.effects[i].area?.strokes.append(s) }
        }
        p.modified = .distantPast
        var h = Hasher()
        h.combine(p); h.combine(reveal)
        var s = RenderScene(project: p, folder: model.folder)
        s.reveal = reveal
        return (h.finalize(), p.aspect, s)
    }

    /// The shape of the picture on show, which decides where it lies.
    static func aspect(_ model: EditorModel, _ desk: PhotoDesk) -> Double {
        if desk.mode == .crop, let c = model.selectedClip { return uncropped(c).aspect }
        return model.project.aspect
    }

    /// One clip by itself, all of it, for choosing what stays.
    static func uncropped(_ c: Clip) -> Project {
        var p = Project(id: c.id), whole = c
        p.isPhoto = true; p.created = .distantPast; p.modified = .distantPast
        whole.animIn = nil; whole.animOut = nil; whole.animLoop = nil
        whole.crop = [0, 0, 1, 1]; whole.transform = Transform2D(); whole.mask = MaskSettings(); whole.blend = .normal; whole.start = 0; whole.lane = 0; whole.fill = false; whole.cutout = false; whole.keyframes = []
        p.clips = [whole]
        return p
    }

    /// The same frame without anything that was done to colours, faces and light, and without what was added.
    static func original(_ p: Project) -> Project {
        var o = p
        o.overlays = []; o.texts = []; o.effects = []
        o.clips = p.clips.map { c in var n = c; n.media = c.original ?? c.media; n.adjust = Adjustments(); n.look = nil; n.beauty = nil; n.cutout = false; n.chroma = nil; n.mask = MaskSettings(); return n }
        return o
    }

    // MARK: Fingers

    private func inside(_ p: CGPoint, _ f: CGRect) -> CGPoint { CGPoint(x: (p.x - f.minX) / max(f.width, 1), y: (p.y - f.minY) / max(f.height, 1)) }

    private func tap(_ p: CGPoint, _ f: CGRect) {
        let q = inside(p, f)
        guard (0...1).contains(q.x), (0...1).contains(q.y) else { if desk.pointing == nil { model.selectBase() }; return }
        if desk.pointing != nil { return desk.point(at: q, model) }
        guard !cropping, desk.sub == nil else { return }
        model.pick(CGPoint(x: q.x * f.width, y: q.y * f.height), f.size)
    }

    private func paint(_ p: CGPoint, _ first: Bool, _ last: Bool, _ f: CGRect) {
        let q = inside(p, f)
        if first { desk.stroke = BrushStroke(points: [q], width: desk.brush / max(min(f.width, f.height), 1), erase: desk.mode == .masking && desk.rubbing) }
        guard var s = desk.stroke else { return }
        // Points closer than two to the screen's points say nothing new.
        if let l = s.points.last, hypot((l.x - q.x) * f.width, (l.y - q.y) * f.height) > 2 { s.points.append(q); desk.stroke = s }
        guard last else { return }
        desk.stroke = nil
        // A stroke that never touched the photo changes nothing.
        let reach = s.width
        guard s.points.contains(where: { $0.x > -reach && $0.x < 1 + reach && $0.y > -reach && $0.y < 1 + reach }) else { return }
        if desk.mode == .eraser { desk.strokes.append(s) } else { model.editEffect { $0.area?.strokes.append(s) } }
    }
}

/// Where the eraser went, see-through so the object stays visible under it.
private struct Painted: View {
    let strokes: [BrushStroke]
    var body: some View {
        Canvas { c, size in
            c.opacity = 0.5
            c.drawLayer { l in
                for s in strokes {
                    guard let a = s.points.first else { continue }
                    let w = s.width * min(size.width, size.height)
                    var p = Path()
                    p.move(to: CGPoint(x: a.x * size.width, y: a.y * size.height))
                    for q in s.points.count > 1 ? Array(s.points.dropFirst()) : [CGPoint(x: a.x + 0.0001, y: a.y)] { p.addLine(to: CGPoint(x: q.x * size.width, y: q.y * size.height)) }
                    l.stroke(p, with: .color(Theme.accent), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}

/// Moves, sizes and turns a round area or the line of a gradient.
struct AreaHandles: View {
    let area: AreaMask
    let size: CGSize
    let change: (String, @escaping (inout MaskSettings) -> Void) -> Void
    let moving: () -> Void
    @State private var from: MaskSettings?

    var body: some View {
        let m = area.shape, side = min(size.width, size.height), c = CGPoint(x: size.width * (0.5 + m.x), y: size.height * (0.5 + m.y)), turn = Angle.degrees(m.rotation)
        ZStack {
            if area.kind == .circle {
                let h = side * m.size, w = h * m.stretch, k = 1 - min(max(m.feather, 0.01), 1)
                ZStack {
                    Ellipse().strokeBorder(.white, lineWidth: 1.5).frame(width: w, height: h)
                    Ellipse().strokeBorder(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 4])).frame(width: w * k, height: h * k)
                    knob.offset(x: w / 2).gesture(pull { s, t in s.stretch = min(max((s.stretch * s.size * side / 2 + t.width) / (s.size * side / 2), 0.15), 8) })
                    knob.offset(y: h / 2).gesture(pull { s, t in let old = s.size; s.size = min(max(s.size + t.height * 2 / side, 0.06), 3); s.stretch *= old / s.size })
                }.shadow(color: .black.opacity(0.5), radius: 1.5).rotationEffect(turn).position(c)
            } else {
                let gap = side * (0.02 + m.feather * 0.9) / 2, far = hypot(size.width, size.height) * 2
                ZStack {
                    Rectangle().fill(.white).frame(width: far, height: 1.5)
                    ForEach([-1.0, 1.0], id: \.self) { n in Line().stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [5, 5])).frame(width: far, height: 1).offset(y: n * gap) }
                    knob.offset(x: min(side * 0.3, 110)).gesture(pull { s, t in s.rotation = (s.rotation + atan2(t.height, min(side * 0.3, 110)) * 180 / .pi).remainder(dividingBy: 360) })
                }.shadow(color: .black.opacity(0.5), radius: 1.5).rotationEffect(turn).position(c)
            }
            Circle().fill(Theme.accent).overlay(Circle().strokeBorder(.white, lineWidth: 2)).frame(width: 16, height: 16).position(c)
        }
        .frame(width: size.width, height: size.height).clipped().contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 1).onChanged { v in
            let s = begin()
            change("areamove") { $0.x = min(max(s.x + v.translation.width / size.width, -0.6), 0.6); $0.y = min(max(s.y + v.translation.height / size.height, -0.6), 0.6) }
        }.onEnded { _ in from = nil })
        .simultaneousGesture(MagnifyGesture().onChanged { v in let s = begin(); change("areasize") { $0.size = min(max(s.size * v.magnification, 0.06), 3) } }.onEnded { _ in from = nil })
        .simultaneousGesture(RotateGesture().onChanged { v in let s = begin(); change("areasize") { $0.rotation = (s.rotation + v.rotation.degrees).remainder(dividingBy: 360) } }.onEnded { _ in from = nil })
    }

    private var knob: some View { Circle().fill(.white).frame(width: 14, height: 14).frame(width: 44, height: 44).contentShape(.circle) }
    private func begin() -> MaskSettings { if let from { return from }; from = area.shape; moving(); return area.shape }

    /// `t` is the finger's way in the handles' own, turned directions.
    private func pull(_ f: @escaping (inout MaskSettings, CGSize) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { v in
            let s = begin(), a = -s.rotation * .pi / 180, x = v.translation.width, y = v.translation.height, t = CGSize(width: x * cos(a) - y * sin(a), height: x * sin(a) + y * cos(a))
            change("arepull") { m in var n = s; f(&n, t); m = n }
        }.onEnded { _ in from = nil }
    }
    private struct Line: Shape { func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: r.minX, y: r.midY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.midY)) } } }
}
