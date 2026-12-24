import SwiftUI

extension AdjustKey {
    /// What each end of a slider does, for the ones that move between two colours.
    var colors: [Color] {
        switch self {
        case .temperature: [Color(red: 0.25, green: 0.42, blue: 1), Color(white: 0.62), Color(red: 1, green: 0.84, blue: 0.25)]
        case .tint: [Color(red: 0.25, green: 0.8, blue: 0.35), Color(white: 0.62), Color(red: 0.95, green: 0.3, blue: 0.85)]
        case .saturation, .vibrance: [Color(white: 0.45), Color(red: 0.85, green: 0.55, blue: 0.5), Color(red: 1, green: 0.25, blue: 0.2)]
        case .hue: (0...6).map { Color(hue: (Double($0) / 6 + 0.5).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.95) }
        default: []
        }
    }
    /// Shorter names for a page that already says what it is about.
    var shortTitle: String { self == .temperature ? "Temp" : title }
}

/// The sliders of one page, for the whole photo or for one area of it.
struct AdjustPageView: View {
    @Bindable var model: EditorModel
    @Bindable var desk: PhotoDesk
    let page: AdjustPage
    /// A part of the picture has no lens blur, curve or white balance menu of its own.
    var local = false
    @State private var standsOut = true

    var body: some View {
        let a = model.adjustments
        VStack(spacing: 0) {
            top(a).padding(.horizontal, 16)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 4) {
                    if page == .light, a[.hdr] > 0 { row(.hdr, a, title: "HDR strength") }
                    ForEach(keys, id: \.self) { k in
                        if k == .temperature, !local { balance(a) }
                        row(k, a)
                    }
                    if page == .depth, !standsOut { Text("Nothing stands out clearly here, so the middle of the photo counts as the subject.").font(.caption).foregroundStyle(Theme.dim).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4) }
                }
                .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 12)
            }
            .id("\(page.rawValue)\(page == .effects ? desk.tab : "")").probe("pane")
        }
        .task(id: page) { if page == .depth, let c = model.selectedClip, c.isImage { standsOut = await PhotoTools.hasSubject(c, in: model.folder) } }
    }

    private var keys: [AdjustKey] { page == .effects ? AdjustPage.tabs.first { $0.0 == desk.tab }?.1 ?? [] : page.keys }

    private func row(_ k: AdjustKey, _ a: Adjustments, title: String? = nil) -> some View {
        RingSlider(title: title ?? k.shortTitle, value: a[k], range: k.isPositiveOnly ? 0...1 : -1...1, neutral: k.neutral, colors: k.colors) { v in model.setAdjust(k.rawValue) { $0[k] = v } }
    }

    @ViewBuilder private func top(_ a: Adjustments) -> some View {
        switch page {
        case .light:
            HStack {
                SmallSwitch(title: "HDR", on: a[.hdr] > 0) { v in model.setAdjust(nil) { $0[.hdr] = v ? 0.6 : 0 } }
                Spacer()
                BoxButton(title: "Curve", icon: "point.topleft.down.curvedto.point.bottomright.up", on: a.hasCurve) { desk.open(.curve, model) }
            }.frame(height: 50)
        case .color:
            HStack(spacing: 8) {
                SmallSwitch(title: "B&W", on: a.mono == true) { v in model.setAdjust(nil) { $0.mono = v ? true : nil } }
                Spacer()
                BoxButton(title: "Grading", icon: "circle.hexagongrid.fill", on: a.hasGrade) { desk.open(.grading, model) }
                BoxButton(title: "Colour mix", icon: "paintpalette", on: a.hasHSL) { desk.open(.mix, model) }
            }.frame(height: 50)
        case .blur, .depth:
            if local { Color.clear.frame(height: 6) } else {
                HStack {
                    Text(page == .blur ? "Blur" : "Near and far").font(.subheadline).foregroundStyle(.white.opacity(0.78))
                    Spacer()
                    BoxButton(title: "Lens blur", icon: "camera.aperture", on: a[.blurAmount] > 0) { desk.open(.lens, model) }
                }.frame(height: 50)
            }
        case .effects:
            HStack(spacing: 24) {
                ForEach(AdjustPage.tabs, id: \.0) { t in
                    let on = desk.tab == t.0
                    Button { desk.tab = t.0 } label: {
                        VStack(spacing: 6) {
                            Text(t.0).font(.subheadline).foregroundStyle(on ? .white : .white.opacity(0.6)).fixedSize()
                            Rectangle().fill(on ? .white : .clear).frame(height: 2)
                        }.fixedSize(horizontal: true, vertical: false).frame(height: 44).contentShape(.rect)
                    }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }.frame(maxWidth: .infinity).frame(height: 50).probe("row tabs")
        case .detail, .optics: Color.clear.frame(height: 8)
        }
    }

    // MARK: White balance

    static let lights: [(String, Double, Double)] = [("As shot", 0, 0), ("Sunny", 0.06, 0.02), ("Cloudy", 0.18, 0.04), ("Shade", 0.3, 0.06), ("Lamp light", -0.45, 0), ("Neon tube", -0.18, 0.2), ("Flash", 0.1, 0)]

    private func balance(_ a: Adjustments) -> some View {
        let now = Self.lights.first { abs($0.1 - a[.temperature]) < 0.006 && abs($0.2 - a[.tint]) < 0.006 }?.0 ?? "Custom"
        return HStack(spacing: 10) {
            Text("White balance").foregroundStyle(.white.opacity(0.78))
            Menu {
                Button("Auto") { Task { await automatic() } }
                Divider()
                ForEach(Self.lights, id: \.0) { l in Button(l.0) { model.setAdjust(nil) { $0[.temperature] = l.1; $0[.tint] = l.2 } } }
            } label: {
                HStack(spacing: 8) { Text(now); Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.6)) }.frame(minHeight: 44).contentShape(.rect)
            }.accessibilityLabel("White balance, \(now)")
            Spacer()
            Button { desk.pointing = desk.pointing == .grey ? nil : .grey } label: {
                Image(systemName: "eyedropper").frame(width: 44, height: 38).background(.black.opacity(0.35), in: .rect(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(desk.pointing == .grey ? Theme.accent : .white.opacity(0.16)))
                    .foregroundStyle(desk.pointing == .grey ? Theme.accent : .white)
            }.accessibilityLabel("Pick a grey spot")
        }
        .buttonStyle(.plain).font(.subheadline).tint(.white).frame(height: 48).probe("row balance")
    }

    private func automatic() async {
        guard let c = model.selectedClip, let cg = try? await MediaKit.picture(c, at: model.sourceTime, in: model.folder) else { return }
        let t = AutoTone.measure(cg).temperature
        model.setAdjust(nil) { $0[.temperature] = t; $0[.tint] = 0 }
    }
}

/// A switch the size of the text beside it.
struct SmallSwitch: View {
    var title: String, on: Bool, set: (Bool) -> Void
    var body: some View {
        Button { set(!on) } label: {
            HStack(spacing: 12) {
                Capsule().fill(on ? Theme.accent : .white.opacity(0.08)).overlay(Capsule().strokeBorder(.white.opacity(on ? 0 : 0.4), lineWidth: 1.5))
                    .frame(width: 38, height: 21).overlay(alignment: on ? .trailing : .leading) { Circle().fill(on ? .black : .white.opacity(0.75)).padding(4) }
                Text(title).font(.subheadline).foregroundStyle(.white)
            }.frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).animation(.snappy(duration: 0.18), value: on)
        .accessibilityRepresentation { Toggle(title, isOn: Binding(get: { on }, set: set)) }
    }
}

struct BoxButton: View {
    var title: String, icon: String, on = false, act: () -> Void
    var body: some View {
        Button(action: act) {
            HStack(spacing: 7) { Image(systemName: icon).foregroundStyle(on ? Theme.accent : .white); Text(title).lineLimit(1).fixedSize() }
                .font(.subheadline).padding(.horizontal, 12).frame(height: 38)
                .background(.black.opacity(0.35), in: .rect(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.16)))
        }.buttonStyle(.plain)
    }
}

// MARK: Tools with a cross and a tick

struct PhotoSubView: View {
    @Bindable var model: EditorModel
    @Bindable var desk: PhotoDesk
    let sub: PhotoSub
    @State private var band = 0
    @State private var wheel = 0

    static func height(_ s: PhotoSub) -> Double { switch s { case .curve: 226; case .grading: 236; case .mix: 226; case .lens: 282 } }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch sub {
                case .curve: curve
                case .grading: grading
                case .mix: mix
                case .lens: lens
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            Theme.line.frame(height: 1)
            HStack {
                Button { desk.shut(model, keep: false) } label: { Image(systemName: "xmark").frame(width: 56, height: 50) }.accessibilityLabel("Cancel")
                Spacer()
                Text(sub.rawValue).font(.subheadline.weight(.medium))
                Spacer()
                Button { desk.shut(model, keep: true) } label: { Image(systemName: "checkmark").foregroundStyle(Theme.accent).frame(width: 56, height: 50) }.accessibilityLabel("Done")
            }.buttonStyle(.plain).font(.body.weight(.medium))
        }
    }

    // MARK: Curve

    private static let curves: [(String, [Double])] = [("Straight", [0, 0.25, 0.5, 0.75, 1]), ("Contrast", [0, 0.19, 0.5, 0.81, 1]), ("Strong", [0, 0.13, 0.5, 0.87, 1]), ("Soft", [0.05, 0.3, 0.52, 0.73, 0.95]), ("Matte", [0.12, 0.28, 0.5, 0.74, 0.94]), ("Lift", [0, 0.33, 0.6, 0.81, 1]), ("Deepen", [0, 0.17, 0.41, 0.69, 1])]

    private var curve: some View {
        VStack(spacing: 10) {
            CurveEditor(points: model.adjustments.curve) { p in model.setAdjust("curve") { $0.curve = p } }.frame(maxWidth: 420).padding(.horizontal, 24).padding(.top, 16)
            ChipRow(items: Self.curves.map(\.0), selected: Self.curves.first { $0.1 == model.adjustments.curve }?.0) { n in model.setAdjust(nil) { $0.curve = Self.curves.first { $0.0 == n }!.1 } }.padding(.horizontal, 16).padding(.bottom, 10)
        }
    }

    // MARK: Grading

    private static let parts = ["Shadows", "Middle", "Highlights"]
    private func pushed(_ n: Int, _ key: String?, _ f: @escaping (inout ColorPush) -> Void) {
        model.setAdjust(key.map { "\($0)\(n)" }) { a in var g = a.grade ?? Array(repeating: ColorPush(), count: 3); f(&g[n]); a.grade = g.allSatisfy(\.isZero) ? nil : g }
    }
    private var grading: some View {
        let g = model.adjustments.grade ?? Array(repeating: ColorPush(), count: 3)
        return VStack(spacing: 6) {
            HStack(spacing: 12) {
                ForEach(0..<3, id: \.self) { n in
                    VStack(spacing: 6) {
                        ColorWheel(hue: g[n].hue, strength: g[n].strength) { h, s in wheel = n; pushed(n, "wheel") { $0.hue = h; $0.strength = s } }
                            .overlay(Circle().strokeBorder(wheel == n ? .white : .clear, lineWidth: 1.5).padding(-4)).frame(maxWidth: 112).simultaneousGesture(TapGesture().onEnded { wheel = n }).accessibilityLabel("\(Self.parts[n]) colour")
                        Text(Self.parts[n]).font(.caption).foregroundStyle(wheel == n ? .white : .white.opacity(0.6))
                    }.frame(maxWidth: .infinity)
                }
            }.padding(.horizontal, 20).padding(.top, 18)
            RingSlider(title: "\(Self.parts[wheel]) brightness", value: g[wheel].light, colors: [Color(white: 0.1), Color(white: 0.5), .white]) { v in pushed(wheel, "light") { $0.light = v } }.padding(.horizontal, 16)
        }
    }

    // MARK: Colour mix

    private static let names = ["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"]
    private var mix: some View {
        let h = model.adjustments.hsl[band], own = ColorEngine.hslCenters[band] / 360
        func tone(_ d: Double, _ s: Double, _ b: Double) -> Color { Color(hue: (own + d + 1).truncatingRemainder(dividingBy: 1), saturation: s, brightness: b) }
        return VStack(spacing: 4) {
            HStack {
                ForEach(0..<8, id: \.self) { n in
                    Button { band = n } label: {
                        Circle().fill(Color(hue: ColorEngine.hslCenters[n] / 360, saturation: 0.8, brightness: 0.95)).frame(width: 24, height: 24)
                            .overlay(Circle().strokeBorder(.white, lineWidth: band == n ? 2 : 0).padding(-4))
                            .overlay(alignment: .bottom) { if !model.adjustments.hsl[n].isZero { Circle().fill(Theme.accent).frame(width: 5, height: 5).offset(y: 11) } }
                            .frame(maxWidth: .infinity, minHeight: 46).contentShape(.rect)
                    }.buttonStyle(.plain).accessibilityLabel(Self.names[n]).accessibilityAddTraits(band == n ? .isSelected : [])
                }
            }.padding(.top, 8)
            RingSlider(title: "Hue", value: h.hue, colors: [tone(-0.09, 0.8, 0.95), tone(0, 0.8, 0.95), tone(0.09, 0.8, 0.95)]) { v in model.setAdjust("h\(band)") { $0.hsl[band].hue = v } }
            RingSlider(title: "Saturation", value: h.saturation, colors: [tone(0, 0, 0.55), tone(0, 0.45, 0.8), tone(0, 1, 0.95)]) { v in model.setAdjust("s\(band)") { $0.hsl[band].saturation = v } }
            RingSlider(title: "Lightness", value: h.lightness, colors: [tone(0, 0.9, 0.2), tone(0, 0.8, 0.8), tone(0, 0.25, 1)]) { v in model.setAdjust("l\(band)") { $0.hsl[band].lightness = v } }
        }.padding(.horizontal, 16)
    }

    // MARK: Lens blur

    private var lens: some View {
        let a = model.adjustments, shape = a.lens ?? .circle
        return VStack(spacing: 6) {
            RingSlider(title: "Blur amount", value: a[.blurAmount], range: 0...1) { v in model.setAdjust("lens") { $0[.blurAmount] = v } }.padding(.top, 10)
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(LensShape.allCases, id: \.self) { s in
                            Button { model.setAdjust(nil) { $0.lens = s == .circle ? nil : s; if $0[.blurAmount] == 0 { $0[.blurAmount] = 0.5 } } } label: {
                                VStack(spacing: 6) {
                                    LensMark(shape: s).frame(width: 52, height: 52).background(.black.opacity(0.4), in: .rect(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(shape == s ? .white : .white.opacity(0.2), lineWidth: shape == s ? 1.5 : 1))
                                    Text(s.title).font(.system(size: 11)).foregroundStyle(shape == s ? .white : .white.opacity(0.6))
                                }
                            }.buttonStyle(.plain).accessibilityAddTraits(shape == s ? .isSelected : [])
                        }
                    }.padding(1)
                }
                Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: 44)
                Button { desk.pointing = desk.pointing == .focus ? nil : .focus } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "viewfinder").font(.system(size: 20)).frame(width: 52, height: 52).background(.white.opacity(0.08), in: .rect(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(desk.pointing == .focus ? Theme.accent : .clear, lineWidth: 1.5))
                        Text("Focus").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                    }.foregroundStyle(desk.pointing == .focus ? Theme.accent : .white)
                }.buttonStyle(.plain).accessibilityHint("Then tap what should be sharp")
            }.frame(height: 76).probe("row lens shapes")
            // From what is nearest, over the subject in the middle, to the far background.
            RingSlider(title: "Focus point", value: a[.focusPoint], range: 0...1, neutral: AdjustKey.focusPoint.neutral) { v in model.setAdjust("focus") { $0[.focusPoint] = v; if $0[.blurAmount] == 0 { $0[.blurAmount] = 0.5 } } }
            RingSlider(title: "Focus range", value: a[.focusRange], range: 0...1, neutral: AdjustKey.focusRange.neutral) { v in model.setAdjust("range") { $0[.focusRange] = v; if $0[.blurAmount] == 0 { $0[.blurAmount] = 0.5 } } }
        }.padding(.horizontal, 16)
    }
}

/// How a light out of focus looks through each kind of lens.
private struct LensMark: View {
    let shape: LensShape
    var body: some View {
        Canvas { c, s in
            func spot(_ x: Double, _ y: Double, _ r: Double, _ o: Double) {
                let p = Self.path(shape, CGPoint(x: x * s.width, y: y * s.height), r * s.width)
                switch shape {
                case .bubble: c.fill(p, with: .color(.white.opacity(o * 0.25))); c.stroke(p, with: .color(.white.opacity(o * 1.6)), lineWidth: 1.5)
                case .ring: c.stroke(p, with: .color(.white.opacity(o)), lineWidth: r * s.width * 0.5)
                default: c.fill(p, with: .color(.white.opacity(o)))
                }
            }
            spot(0.58, 0.42, shape == .ring ? 0.19 : 0.25, 0.42); spot(0.33, 0.66, shape == .ring ? 0.11 : 0.15, 0.55)
        }
    }
    static func path(_ s: LensShape, _ m: CGPoint, _ r: Double) -> Path {
        switch s {
        case .blades: return Path { p in for n in 0..<5 { let a = Double(n) / 5 * 2 * .pi - .pi / 2, q = CGPoint(x: m.x + cos(a) * r * 1.1, y: m.y + sin(a) * r * 1.1); if n == 0 { p.move(to: q) } else { p.addLine(to: q) } }; p.closeSubpath() }
        case .oval: return Path(ellipseIn: CGRect(x: m.x - r * 0.6, y: m.y - r * 1.05, width: r * 1.2, height: r * 2.1))
        default: return Path(ellipseIn: CGRect(x: m.x - r, y: m.y - r, width: r * 2, height: r * 2))
        }
    }
}

/// Direction is the colour, distance from the middle its strength.
struct ColorWheel: View {
    var hue: Double, strength: Double
    var set: (Double, Double) -> Void
    var body: some View {
        GeometryReader { g in
            let r = min(g.size.width, g.size.height) / 2, m = CGPoint(x: g.size.width / 2, y: g.size.height / 2), a = -hue * 2 * .pi
            ZStack {
                Circle().fill(AngularGradient(colors: (0...12).map { Color(hue: 1 - Double($0) / 12, saturation: 0.75, brightness: 0.9) }, center: .center))
                Circle().fill(RadialGradient(colors: [Color(white: 0.55), Color(white: 0.5).opacity(0)], center: .center, startRadius: 0, endRadius: r))
                Circle().fill(Color(hue: hue, saturation: strength * 0.75, brightness: 0.95)).overlay(Circle().strokeBorder(.white, lineWidth: 2)).frame(width: 20, height: 20)
                    .shadow(color: .black.opacity(0.4), radius: 2).position(x: m.x + cos(a) * strength * (r - 6), y: m.y + sin(a) * strength * (r - 6))
            }
            .contentShape(.circle)
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let x = v.location.x - m.x, y = v.location.y - m.y, d = min(hypot(x, y) / (r - 6), 1)
                let h = (-atan2(y, x) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
                set(d < 0.06 ? hue : h, d < 0.06 ? 0 : d)
            })
            .simultaneousGesture(TapGesture(count: 2).onEnded { set(hue, 0) })
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement().accessibilityValue("\(Int(strength * 100)) percent")
        .accessibilityAdjustableAction { set(hue, min(max(strength + ($0 == .increment ? 0.1 : -0.1), 0), 1)) }
    }
}
