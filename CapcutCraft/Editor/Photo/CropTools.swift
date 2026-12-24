import SwiftUI

/// The frame that decides what stays of a picture. All of the picture is on show; what goes is dimmed.
struct CropFrame: View {
    let clip: Clip
    /// The size of the whole picture on the screen.
    let size: CGSize
    /// The shape to keep, as width by height. Nil lets the frame go free.
    var ratio: Double?
    let set: ([Double]) -> Void
    @State private var from: CGRect?
    @State private var grip = Grip()
    static let reach = 28.0

    private struct Grip { var left = false, right = false, top = false, bottom = false; var none: Bool { !(left || right || top || bottom) } }

    /// The part that stays, as it looks after flipping.
    private var shown: CGRect { Self.seen(clip) }
    static func seen(_ c: Clip) -> CGRect {
        let r = c.crop
        return CGRect(x: c.flipH ? 1 - r[0] - r[2] : r[0], y: c.flipV ? 1 - r[1] - r[3] : r[1], width: r[2], height: r[3])
    }
    private func keep(_ r: CGRect) {
        set([clip.flipH ? 1 - r.maxX : r.minX, clip.flipV ? 1 - r.maxY : r.minY, r.width, r.height].map { min(max($0, 0), 1) })
    }

    var body: some View {
        let r = shown, box = CGRect(x: r.minX * size.width, y: r.minY * size.height, width: r.width * size.width, height: r.height * size.height)
        Canvas { c, _ in
            c.translateBy(x: Self.reach, y: Self.reach)
            c.fill(Path { $0.addRect(CGRect(origin: .zero, size: size)); $0.addRect(box) }, with: .color(.black.opacity(from == nil ? 0.62 : 0.45)), style: FillStyle(eoFill: true))
            c.stroke(Path(box), with: .color(.white), lineWidth: 1)
            for n in [1.0, 2.0] {
                c.stroke(Path { p in
                    p.move(to: CGPoint(x: box.minX + box.width * n / 3, y: box.minY)); p.addLine(to: CGPoint(x: box.minX + box.width * n / 3, y: box.maxY))
                    p.move(to: CGPoint(x: box.minX, y: box.minY + box.height * n / 3)); p.addLine(to: CGPoint(x: box.maxX, y: box.minY + box.height * n / 3))
                }, with: .color(.white.opacity(from == nil ? 0.25 : 0.6)), lineWidth: 0.7)
            }
            // Thick corners and short bars on the sides, where fingers can take hold.
            let l = min(22, box.width / 3, box.height / 3), o = 1.5
            var marks = Path()
            for (x, y, dx, dy) in [(box.minX - o, box.minY - o, 1.0, 1.0), (box.maxX + o, box.minY - o, -1, 1), (box.minX - o, box.maxY + o, 1, -1), (box.maxX + o, box.maxY + o, -1, -1)] {
                marks.move(to: CGPoint(x: x + dx * l, y: y)); marks.addLine(to: CGPoint(x: x, y: y)); marks.addLine(to: CGPoint(x: x, y: y + dy * l))
            }
            for x in [box.minX - o, box.maxX + o] { marks.move(to: CGPoint(x: x, y: box.midY - l / 2)); marks.addLine(to: CGPoint(x: x, y: box.midY + l / 2)) }
            for y in [box.minY - o, box.maxY + o] { marks.move(to: CGPoint(x: box.midX - l / 2, y: y)); marks.addLine(to: CGPoint(x: box.midX + l / 2, y: y)) }
            c.stroke(marks, with: .color(.white), style: StrokeStyle(lineWidth: 3.5, lineCap: .square, lineJoin: .miter))
        }
        .frame(width: size.width + Self.reach * 2, height: size.height + Self.reach * 2)
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { v in
                let start = from ?? { grip = hold(CGPoint(x: v.startLocation.x - Self.reach, y: v.startLocation.y - Self.reach), box); from = r; return r }()
                keep(moved(start, by: CGSize(width: v.translation.width / size.width, height: v.translation.height / size.height)))
            }
            .onEnded { _ in from = nil })
        .accessibilityElement()
        .accessibilityLabel("Crop frame")
        .accessibilityValue("\(Int(r.width * 100)) by \(Int(r.height * 100)) percent")
    }

    private func hold(_ p: CGPoint, _ b: CGRect) -> Grip {
        // On a small frame the middle still has to be free for moving it.
        let x = min(Self.reach, b.width / 3.2), y = min(Self.reach, b.height / 3.2), across = p.x > b.minX - Self.reach && p.x < b.maxX + Self.reach, down = p.y > b.minY - Self.reach && p.y < b.maxY + Self.reach
        guard across, down else { return Grip() }
        return Grip(left: p.x < b.minX + x, right: p.x > b.maxX - x, top: p.y < b.minY + y, bottom: p.y > b.maxY - y)
    }

    private func moved(_ s: CGRect, by d: CGSize) -> CGRect {
        if grip.none { return CGRect(x: min(max(s.minX + d.width, 0), 1 - s.width), y: min(max(s.minY + d.height, 0), 1 - s.height), width: s.width, height: s.height) }
        let least = CGSize(width: min(44 / size.width, 0.5), height: min(44 / size.height, 0.5))
        var l = s.minX, r = s.maxX, t = s.minY, b = s.maxY
        if grip.left { l = min(max(l + d.width, 0), r - least.width) }
        if grip.right { r = max(min(r + d.width, 1), l + least.width) }
        if grip.top { t = min(max(t + d.height, 0), b - least.height) }
        if grip.bottom { b = max(min(b + d.height, 1), t + least.height) }
        guard let ratio else { return CGRect(x: l, y: t, width: r - l, height: b - t) }
        // Width for each unit of height, in fractions of this picture.
        let k = ratio * size.height / size.width, sideways = grip.left || grip.right, upright = grip.top || grip.bottom
        var w = r - l, h = b - t
        if sideways && upright { if w / k > h { h = w / k } else { w = h * k } } else if sideways { h = w / k } else { w = h * k }
        // The other side, corner or middle stays where it is, and the frame stays inside the picture.
        let x = grip.left ? s.maxX : grip.right ? s.minX : s.midX, y = grip.top ? s.maxY : grip.bottom ? s.minY : s.midY
        let wide = grip.left ? x : grip.right ? 1 - x : 2 * min(x, 1 - x), high = grip.top ? y : grip.bottom ? 1 - y : 2 * min(y, 1 - y), f = min(1, wide / w, high / h)
        w *= f; h *= f
        return CGRect(x: grip.left ? x - w : grip.right ? x : x - w / 2, y: grip.top ? y - h : grip.bottom ? y : y - h / 2, width: w, height: h)
    }

    /// The largest frame of a shape, about where the present one is.
    static func fitted(_ ratio: Double, _ c: Clip) -> [Double] {
        let k = ratio * c.upright.height / max(c.upright.width, 1), w = min(1, k), h = min(1, 1 / k), x = c.crop[0] + c.crop[2] / 2, y = c.crop[1] + c.crop[3] / 2
        return [min(max(x - w / 2, 0), 1 - w), min(max(y - h / 2, 0), 1 - h), w, h]
    }
}

/// A ruler that moves under the finger, for levelling a picture.
struct AngleDial: View {
    var value: Double
    var reach = 45.0
    var set: (Double) -> Void
    @State private var from: Double?
    private let step = 8.0

    var body: some View {
        VStack(spacing: 2) {
            Text(String(format: "%.1f°", value)).font(.footnote.monospacedDigit().weight(.medium)).foregroundStyle(abs(value) < 0.05 ? .white.opacity(0.6) : Theme.accent)
            Canvas { c, s in
                let mid = s.width / 2
                for n in Int(-reach)...Int(reach) {
                    let x = mid + (Double(n) - value) * step, far = abs(x - mid) / mid
                    guard far < 1 else { continue }
                    let big = n % 5 == 0, h = big ? 15.0 : 9
                    c.fill(Path(CGRect(x: x - 0.6, y: (s.height - h) / 2 + 3, width: 1.2, height: h)), with: .color(.white.opacity((big ? 0.85 : 0.4) * (1 - far * far))))
                    if n == 0 { c.fill(Path(ellipseIn: CGRect(x: x - 2.5, y: 0, width: 5, height: 5)), with: .color(.white.opacity(1 - far * far))) }
                }
                c.fill(Path(roundedRect: CGRect(x: mid - 1.25, y: 6, width: 2.5, height: s.height - 8), cornerRadius: 1.2), with: .color(Theme.accent))
            }
            .frame(height: 34)
        }
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 2)
            .onChanged { v in
                let start = from ?? { from = value; return value }()
                var a = min(max(start - v.translation.width / step / 1.6, -reach), reach)
                a = (a * 10).rounded() / 10
                if abs(a) < 0.35 { a = 0 }
                if a != value { set(a) }
            }
            .onEnded { _ in from = nil })
        .onTapGesture(count: 2) { set(0) }
        .sensoryFeedback(.selection, trigger: Int(value.rounded()))
        .accessibilityElement().accessibilityLabel("Straighten").accessibilityValue(String(format: "%.1f degrees", value))
        .accessibilityAdjustableAction { set(min(max(value + ($0 == .increment ? 0.5 : -0.5), -reach), reach)) }
        .probe("row dial")
    }
}

/// Everything under the picture while cropping, for photos and for clips of a video.
struct CropControls: View {
    let clip: Clip
    @Binding var ratio: Double?
    let turn: () -> Void
    let level: (() -> Void)?
    let edit: (String?, (inout Clip) -> Void) -> Void

    static let shapes: [(String, Double)] = [("1:1", 1), ("4:5", 0.8), ("5:4", 1.25), ("3:4", 0.75), ("4:3", 4.0 / 3), ("2:3", 2.0 / 3), ("3:2", 1.5), ("9:16", 9.0 / 16), ("16:9", 16.0 / 9), ("1:2", 0.5), ("2:1", 2), ("2.35:1", 2.35)]
    private var isMirrored: Bool { clip.flipH != clip.flipV }

    var body: some View {
        VStack(spacing: 6) {
            AngleDial(value: (clip.straighten ?? 0) * (isMirrored ? -1 : 1)) { v in edit("straighten") { $0.straighten = v == 0 ? nil : v * (isMirrored ? -1 : 1) } }.padding(.horizontal, 24)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Chip(title: "Free", on: ratio == nil) { ratio = nil }
                    Chip(title: "Original", on: ratio.map { abs($0 - clip.upright.width / max(clip.upright.height, 1)) < 0.002 } ?? false) { shape(clip.upright.width / max(clip.upright.height, 1)) }
                    ForEach(Self.shapes, id: \.0) { s in Chip(title: s.0, on: ratio.map { abs($0 - s.1) < 0.002 } ?? false) { shape(s.1) } }
                }.padding(.horizontal, 16)
            }.frame(height: 40).probe("row chips Free")
            TileBar(items: tiles)
        }
    }

    private var tiles: [TileBar.Item] {
        var t = [TileBar.Item("Turn", "rotate.right") { ratio = ratio.map { 1 / $0 }; turn() },
                 TileBar.Item("Flip across", "arrow.left.and.right.righttriangle.left.righttriangle.right", on: clip.flipH) { edit(nil) { $0.flipH.toggle() } },
                 TileBar.Item("Flip down", "arrow.up.and.down.righttriangle.up.righttriangle.down", on: clip.flipV) { edit(nil) { $0.flipV.toggle() } }]
        if let level { t.append(TileBar.Item("Level", "level", act: level)) }
        t.append(TileBar.Item("Reset", "arrow.counterclockwise") { ratio = nil; edit(nil) { $0.crop = [0, 0, 1, 1]; $0.straighten = nil; $0.turns = nil; $0.flipH = false; $0.flipV = false } })
        return t
    }

    private func shape(_ r: Double) { ratio = r; edit(nil) { $0.crop = CropFrame.fitted(r, $0) } }
}

/// Icons with names under them. The chosen one has a lighter ground.
struct TileBar: View {
    struct Item: Identifiable {
        var id: String, icon: String, on = false, dot = false, line = false, act: () -> Void
        /// `line` draws a divider after it.
        init(_ id: String, _ icon: String, on: Bool = false, dot: Bool = false, line: Bool = false, act: @escaping () -> Void) { self.id = id; self.icon = icon; self.on = on; self.dot = dot; self.line = line; self.act = act }
    }
    var items: [Item]
    static let height = 72.0

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(items) { t in
                        Button(action: t.act) {
                            VStack(spacing: 7) {
                                Image(systemName: t.icon).font(.system(size: 19)).frame(height: 24)
                                Text(t.id).font(.system(size: 11)).lineLimit(1).fixedSize()
                            }
                            .foregroundStyle(t.on ? .white : .white.opacity(0.72))
                            .padding(.horizontal, 6).frame(minWidth: 62).frame(height: 62)
                            .background(t.on ? Color.white.opacity(0.15) : .clear, in: .rect(cornerRadius: 9))
                            .overlay(alignment: .topTrailing) { if t.dot { Circle().fill(Theme.accent).frame(width: 5, height: 5).padding(7) } }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain).id(t.id).accessibilityAddTraits(t.on ? .isSelected : [])
                        if t.line { Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: 34).padding(.horizontal, 4) }
                    }
                }
                .padding(.horizontal, 12).frame(maxHeight: .infinity)
            }
            .onChange(of: items.first { $0.on }?.id) { _, n in if let n { withAnimation(.snappy(duration: 0.25)) { reader.scrollTo(n, anchor: .center) } } }
        }
        .frame(height: Self.height)
        .probe("row tiles")
    }
}
