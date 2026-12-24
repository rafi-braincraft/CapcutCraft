import SwiftUI

/// The tools along the bottom of the photo editor.
enum PhotoMode: String, CaseIterable, Identifiable {
    case styles = "Styles", looks = "Looks", retouch = "Retouch", crop = "Crop", adjust = "Adjust", masking = "Masking", eraser = "Eraser"
    case effects = "Effects", text = "Text", stickers = "Stickers", add = "Add photo", cutout = "Cutout", canvas = "Canvas"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .styles: "swatchpalette"
        case .looks: "camera.filters"
        case .retouch: "face.dashed"
        case .crop: "crop.rotate"
        case .adjust: "slider.horizontal.3"
        case .masking: "circle.dashed.inset.filled"
        case .eraser: "eraser"
        case .effects: "sparkles"
        case .text: "textformat"
        case .stickers: "face.smiling"
        case .add: "photo.badge.plus"
        case .cutout: "person.and.background.dotted"
        case .canvas: "aspectratio"
        }
    }
    /// Lists of pictures and sliders may lie over the lower edge of a tall photo. Anything pointed at has to stay in sight.
    var covers: Bool { switch self { case .styles, .looks, .retouch, .adjust, .effects: true; default: false } }
}

/// Pages of the Adjust tool.
enum AdjustPage: String, CaseIterable {
    case light = "Light", color = "Colour", blur = "Blur", effects = "Effects", detail = "Detail", optics = "Optics", depth = "Depth"
    var icon: String {
        switch self {
        case .light: "sun.max.fill"
        case .color: "thermometer.medium"
        case .blur: "drop.fill"
        case .effects: "square.dashed.inset.filled"
        case .detail: "triangle.fill"
        case .optics: "circle.circle.fill"
        case .depth: "square.3.layers.3d.down.right"
        }
    }
    var keys: [AdjustKey] {
        switch self {
        case .light: [.exposure, .contrast, .highlights, .shadows, .blackPoint, .brightness, .brilliance, .fade, .pushPull, .cleanup]
        case .color: [.temperature, .tint, .vibrance, .saturation, .colorDensity, .hue, .skinTone]
        case .blur: [.gaussianBlur, .mist, .vignetteBlur, .zoomBlur, .radialBlur, .directionalBlur]
        case .effects: Self.tabs.flatMap(\.1)
        case .detail: [.sharpen, .unsharp]
        case .optics: [.aberration, .rgb, .fisheye]
        case .depth: [.popAndFade, .cinematicSplit, .studioFocus, .subjectGlow, .flashGlow]
        }
    }
    /// The Effects page has tabs of its own.
    static let tabs: [(String, [AdjustKey])] = [("Effects", [.midtoneDetails, .clarity, .dehaze]), ("Vignette", [.vignette]), ("Grain", [.grain, .dust]), ("Glow", [.glow]), ("Film", [.vintage, .pixelation])]
    /// Whether anything on this page is set.
    func isOn(_ a: Adjustments) -> Bool {
        if keys.contains(where: { a[$0] != $0.neutral }) { return true }
        switch self {
        case .light: return a.hasCurve || a[.hdr] != 0
        case .color: return a.hasHSL || a.hasGrade || a.mono == true
        case .blur, .depth: return a[.blurAmount] > 0
        default: return false
        }
    }
}

/// Tools that take over the whole bottom until they are closed with a cross or a tick.
enum PhotoSub: String { case curve = "Curve", grading = "Grading", mix = "Colour mix", lens = "Lens blur" }

/// What the photo editor shows. The photo itself lives in `EditorModel`.
@Observable final class PhotoDesk {
    private(set) var mode = PhotoMode.adjust
    var page = AdjustPage.light
    var tab = AdjustPage.tabs[0].0
    private(set) var sub: PhotoSub?
    let stage = StageState()
    /// Waiting for a tap on the photo: which grey is grey, or what should be sharp.
    enum Pointing {
        case grey, focus
        var hint: String { self == .grey ? "Tap something that should be grey" : "Tap what should be sharp" }
    }
    var pointing: Pointing?

    /// The shape the crop frame keeps, as width by height. Nil lets it go free.
    var ratio: Double?

    // Painting, for the eraser and for areas chosen by brush.
    var brush = 34.0
    var rubbing = false
    var strokes: [BrushStroke] = []
    var stroke: BrushStroke?

    /// Tints the chosen area, from the moment it is made until its first slider moves.
    var tinted = true
    var maskPage = AdjustPage.light

    /// What Auto set, so a second tap takes it back.
    @ObservationIgnored var auto: (before: Adjustments, after: Adjustments)?
    @ObservationIgnored private var before: Adjustments?
    /// Set from outside a view, such as after saving. Goes away by itself.
    private(set) var note: String?
    @ObservationIgnored private var fading: Task<Void, Never>?

    func say(_ s: String) {
        note = s
        fading?.cancel()
        fading = Task { try? await Task.sleep(for: .seconds(1.8)); if !Task.isCancelled { note = nil } }
    }

    func choose(_ m: PhotoMode, _ model: EditorModel) {
        guard m != mode || model.panel != nil else { return }
        strokes = []; stroke = nil; pointing = nil; sub = nil; rubbing = false
        if m == .crop || mode == .crop { stage.reset() }
        model.panel = nil
        switch m {
        // Everything on a layer keeps working on it: an added photo has its own colours, crop and cutout.
        case .styles, .looks, .retouch, .crop, .adjust, .eraser, .cutout: if model.selectedClip == nil { model.selectBase() }
        case .masking: if model.selectedArea == nil { model.selection = model.areas.last.map { .effect($0.id) } ?? model.baseSelection; tinted = true }
        case .effects: if model.selectedEffect?.kind != .effect { model.selection = model.project.effects.last { $0.kind == .effect }.map { .effect($0.id) } ?? model.baseSelection }
        case .text: if model.selectedText?.isSticker != false { model.selectBase() }
        case .stickers: if model.selectedText?.isSticker != true { model.selectBase() }
        case .add: if case .overlay = model.selection {} else { model.selectBase() }
        case .canvas: model.selectBase()
        }
        mode = m
    }

    /// Follows what was tapped on the photo.
    func follow(_ s: Selection?, _ model: EditorModel) {
        switch s {
        case .text(let id): mode = model.project.texts.first { $0.id == id }?.isSticker == true ? .stickers : .text; sub = nil
        case .overlay: if ![.styles, .looks, .retouch, .crop, .adjust, .eraser, .cutout].contains(mode) { mode = .add }
        case .effect: if model.selectedArea != nil { mode = .masking } else if model.selectedEffect?.kind == .effect { mode = .effects }
        default: if mode == .masking || mode == .effects { strokes = []; stroke = nil }
        }
    }

    /// Answers a tap while something is being pointed out. `q` is the place as a fraction of the canvas.
    func point(at q: CGPoint, _ model: EditorModel) {
        guard let d = pointing, let c = model.selectedClip else { return }
        // From the canvas to the clip's own box.
        let canvas = model.project.size(short: 1000), fit = SceneRenderer.fitSize(c, in: canvas), m = SceneRenderer.matrix(c.transform(at: model.localTime), Pose(), canvas).inverted()
        let own = CGPoint(x: q.x * canvas.width, y: (1 - q.y) * canvas.height).applying(m), p = CGPoint(x: own.x / fit.width + 0.5, y: 0.5 - own.y / fit.height), t = model.sourceTime
        guard (0...1).contains(p.x), (0...1).contains(p.y) else { return }
        Task {
            if d == .grey {
                guard let n = await PhotoTools.neutral(c, at: p, time: t, in: model.folder) else { return say("Too dark or too bright there") }
                model.setAdjust(nil) { $0[.temperature] = n.temperature; $0[.tint] = n.tint }
            } else {
                guard let f = await PhotoTools.focus(c, at: p, time: t, in: model.folder) else { return say("Nobody to focus on here") }
                model.setAdjust(nil) { $0[.focusPoint] = f; if $0[.blurAmount] == 0 { $0[.blurAmount] = 0.5 } }
            }
            pointing = nil
        }
    }

    func open(_ s: PhotoSub, _ model: EditorModel) { before = model.adjustments; sub = s }
    func shut(_ model: EditorModel, keep: Bool) {
        if !keep, let before, model.adjustments != before { model.setAdjust(nil) { $0 = before } }
        before = nil; sub = nil; pointing = nil
    }
}

extension EditorModel {
    var baseSelection: Selection? { project.clips.first.map { .clip($0.id) } }
    func selectBase() { selection = baseSelection }

    /// Local adjustments, in the order they were added.
    var areas: [EffectItem] { project.effects.filter { $0.kind == .adjust && $0.area != nil } }
    var selectedArea: EffectItem? { selectedEffect.flatMap { $0.kind == .adjust && $0.area != nil ? $0 : nil } }

    /// The moment of its own file that the selected clip shows under the playhead.
    var sourceTime: Double { selectedClip.map { $0.isImage ? 0 : $0.sourceStart + $0.sourceOffset(at: min(max(localTime, 0), $0.duration)) } ?? 0 }

    /// Levels the selected picture by the horizon in it.
    func level(_ desk: PhotoDesk) {
        guard let c = selectedClip else { return }
        Task { if let a = await PhotoTools.level(c, time: sourceTime, in: folder) { editClip { $0.straighten = a } } else { desk.say("Already level, or no horizon to see") } }
    }

    /// The sliders of whatever is selected: a clip, or a layer over the picture.
    var adjustments: Adjustments { selectedClip?.adjust ?? selectedEffect?.adjust ?? Adjustments() }
    func setAdjust(_ key: String?, _ f: (inout Adjustments) -> Void) {
        if selectedClip != nil { editClip(key) { f(&$0.adjust) } } else { editEffect(key) { f(&$0.adjust) } }
    }

    func addArea(_ kind: AreaMask.Kind) {
        var e = EffectItem(kind: .adjust, name: "Adjust", start: 0, duration: max(duration, 0.1), whole: true)
        e.area = AreaMask(kind: kind)
        if kind == .gradient { e.area?.shape.y = -0.1 }
        change { p in e.lane = (p.effects.map(\.lane).max() ?? -1) + 1; p.effects.append(e) }
        selection = .effect(e.id)
    }

    /// A quarter turn clockwise, as seen on the screen. The frame turns with the picture.
    func quarterTurn() {
        editClip { c in
            // A mirrored picture turns the other way underneath.
            let back = c.flipH != c.flipV, r = c.crop
            c.turns = (((c.turns ?? 0) + (back ? 3 : 1)) % 4 + 4) % 4
            c.crop = back ? [r[1], 1 - r[0] - r[2], r[3], r[2]] : [1 - r[1] - r[3], r[0], r[3], r[2]]
        }
    }

    /// Erases what was painted, for good in the preview and with one tap on Undo to get it back.
    func erase(_ strokes: [BrushStroke], done: @escaping () -> Void) {
        guard let c = selectedClip, c.isImage else { return }
        let canvas = project.size(short: 2000), place = selection
        run("Removing") { [folder] in
            let made = try await PhotoTools.erase(strokes, from: c, canvas: canvas, in: folder) { p in Task { @MainActor in self.report(p) } }
            try Task.checkCancellation()
            let m = try await MediaKit.keep(made, in: folder, name: c.media.name)
            self.selection = place
            self.editClip { $0.original = $0.original ?? $0.media; $0.media = m }
            done()
        }
    }

    /// The photo as it was picked, without anything done to it since.
    func startOver() {
        guard let c = project.clips.first else { return }
        change { p in
            var fresh = Clip(media: c.original ?? c.media, sourceDuration: c.sourceDuration)
            fresh.id = c.id
            p.clips = [fresh]; p.overlays = []; p.texts = []; p.effects = []; p.ratio = .original; p.background = CanvasBackground()
        }
        selectBase()
    }
}
