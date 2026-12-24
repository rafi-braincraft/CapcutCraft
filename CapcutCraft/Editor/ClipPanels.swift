import CoreImage
import SwiftUI

// The photo editor's tools, for the clips and layers of a video.

/// Pages of sliders, beside the tick that closes the panel.
struct ClipPages: View {
    @Bindable var model: EditorModel
    @Bindable var desk: PhotoDesk

    var body: some View {
        let a = model.adjustments, layer = model.selectedClip == nil
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if layer { page("Area", on: desk.maskPage == .depth, dot: model.selectedArea != nil) { desk.maskPage = .depth } }
                ForEach(layer ? [.light, .color, .blur, .effects, .detail, .optics] : AdjustPage.allCases, id: \.self) { p in
                    page(p.rawValue, on: (layer ? desk.maskPage : desk.page) == p, dot: p.isOn(a)) { if layer { desk.maskPage = p } else { desk.page = p } }
                }
                Button { model.setAdjust(nil) { $0 = Adjustments() } } label: { Image(systemName: "arrow.counterclockwise").font(.footnote.weight(.semibold)).frame(width: 40, height: 36).background(Theme.raised, in: .capsule) }
                    .buttonStyle(.plain).disabled(a.isIdentity).opacity(a.isIdentity ? 0.4 : 1).accessibilityLabel("Reset")
            }.padding(.leading, 16)
        }.probe("row pages")
    }

    private func page(_ t: String, on: Bool, dot: Bool, _ act: @escaping () -> Void) -> some View {
        Chip(title: t, on: on, action: act).overlay(alignment: .topTrailing) { if dot { Circle().fill(on ? .white : Theme.accent).frame(width: 7, height: 7).offset(x: -4, y: 3) } }
    }
}

/// Sliders of a clip, or of a layer over the video and the part of the picture it works on.
struct ClipAdjust: View {
    @Bindable var model: EditorModel
    @Bindable var desk: PhotoDesk
    /// A brush would stay where it was painted while everything else moves on.
    private static let kinds: [AreaMask.Kind] = [.subject, .background, .circle, .gradient]

    var body: some View {
        let layer = model.selectedClip == nil, p = layer ? desk.maskPage : desk.page
        if layer, p == .depth { area } else { AdjustPageView(model: model, desk: desk, page: p, local: layer).id(p) }
    }

    private var area: some View {
        let now = model.selectedEffect?.area, whole = "Whole picture"
        func name(_ k: AreaMask.Kind) -> String { k == .subject ? "People" : k.title }
        return VStack(spacing: 8) {
            ChipRow(items: [whole] + Self.kinds.map(name), selected: now.map { name($0.kind) } ?? whole) { n in
                let k = Self.kinds.first { name($0) == n }
                model.editEffect { e in e.area = k.map { k in var a = e.area ?? AreaMask(kind: k); a.kind = k; return a } }
            }.padding(.horizontal, 16)
            if let now { AreaControls(model: model, desk: desk, area: now) } else {
                Text("The layer changes all of the picture. Choose a part to change only that.").font(.caption).foregroundStyle(Theme.dim).padding(.horizontal, 16).padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
        }.padding(.top, 4)
    }
}

/// The whole picture of a clip with the frame that crops it. A video shows the moment under the playhead.
struct ClipCrop: View {
    let model: EditorModel
    @Bindable var desk: PhotoDesk
    let clip: Clip
    @State private var still: CIImage?

    var body: some View {
        let p = PhotoCanvas.uncropped(clip), a = p.aspect, t = (model.sourceTime * 30).rounded() / 30
        GeometryReader { g in
            let w = max(min(g.size.width - CropFrame.reach, (g.size.height - 12) * a), 10), rest = CGRect(x: (g.size.width - w) / 2, y: (g.size.height - w / a) / 2, width: w, height: w / a), frame = desk.stage.frame(rest)
            ZStack(alignment: .topLeading) {
                if clip.isImage || still != nil {
                    PhotoStage(key: key(p), aspect: a, frame: frame, rest: rest, detail: 2160, ground: Theme.ground, state: desk.stage, scene: scene(p))
                }
                Color.clear.frame(width: frame.width, height: frame.height).probe("picture").position(x: frame.midX, y: frame.midY).allowsHitTesting(false)
                CropFrame(clip: clip, size: frame.size, ratio: desk.ratio) { r in model.editClip("crop") { $0.crop = r } }.position(x: frame.midX, y: frame.midY)
            }
        }
        .task(id: "\(clip.media.file) \(t)") {
            guard !clip.isImage, let made = try? await MediaKit.frame(clip.media, at: t, in: model.folder), !Task.isCancelled else { return }
            still = CIImage(cgImage: made)
        }
    }

    private func key(_ p: Project) -> Int {
        var h = Hasher()
        h.combine(p); h.combine(still.map(ObjectIdentifier.init))
        return h.finalize()
    }
    private func scene(_ p: Project) -> RenderScene {
        var s = RenderScene(project: p, folder: model.folder)
        s.stand = still
        return s
    }
}

extension EditorModel {
    /// Gives every clip of the main track the look and the sliders of the chosen one.
    func styleAll() {
        guard let c = selectedClip else { return }
        change { p in for i in p.clips.indices { p.clips[i].look = c.look; p.clips[i].lookAmount = c.lookAmount; p.clips[i].adjust = c.adjust } }
    }
}
