import SwiftUI

enum Theme {
    static let accent = Color(red: 1, green: 0.48, blue: 0.27)
    static let back = Color(red: 0.055, green: 0.06, blue: 0.075)
    /// The same, for pictures drawn without SwiftUI.
    nonisolated static let ground = RGBA(r: 0.055, g: 0.06, b: 0.075)
    static let raised = Color(red: 0.105, green: 0.113, blue: 0.137)
    static let line = Color.white.opacity(0.09)
    static let dim = Color.white.opacity(0.58)
    static let text = Color(red: 0.36, green: 0.55, blue: 0.95)
    static let audio = Color(red: 0.15, green: 0.6, blue: 0.52)
    static let effect = Color(red: 0.62, green: 0.38, blue: 0.82)
}

extension Color { init(_ c: RGBA) { self.init(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a) } }

func clock(_ t: Double) -> String {
    let s = max(0, t)
    return String(format: "%d:%02d.%d", Int(s) / 60, Int(s) % 60, Int(s * 10) % 10)
}

struct SliderRow: View {
    var title: String
    var value: Double
    var range: ClosedRange<Double>
    var reset: Double? = nil
    /// Shows what each end does, such as blue to yellow.
    var colors: [Color] = []
    var format: (Double) -> String = { "\(Int(($0 * 100).rounded()))" }
    var set: (Double) -> Void
    @Environment(\.ringSliders) private var rings

    @ViewBuilder var body: some View {
        if rings { RingSlider(title: title, value: value, range: range, neutral: reset ?? range.lowerBound, colors: colors, format: format, set: set) } else { plain }
    }

    private var plain: some View {
        HStack(spacing: 12) {
            Text(title).font(.caption).foregroundStyle(Theme.dim).lineLimit(2).minimumScaleFactor(0.85).frame(width: 78, alignment: .leading)
            Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) }, set: set), in: range)
                .tint(colors.isEmpty ? Theme.accent : .clear)
                .background { if !colors.isEmpty { Capsule().fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)).frame(height: 5).padding(.horizontal, 2) } }
                .accessibilityLabel(title)
                .accessibilityValue(format(value))
            Text(format(value)).font(.caption.monospacedDigit()).frame(width: 46, alignment: .trailing)
                .onTapGesture(count: 2) { if let reset { set(reset) } }
        }
        .frame(minHeight: 36)
        .probe("row slider \(title)")
    }
}

struct Chip: View {
    var title: String
    var on: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.footnote.weight(.medium)).lineLimit(1).fixedSize()
                .padding(.horizontal, 14).frame(height: 36)
                .background(on ? Theme.accent : Theme.raised, in: .capsule)
                .foregroundStyle(on ? .black : .white)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct ChipRow: View {
    var items: [String]
    var selected: String?
    var pick: (String) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) { ForEach(items, id: \.self) { n in Chip(title: n, on: n == selected) { pick(n) } } }
        }
        .frame(height: 36)
        .scrollClipDisabled()
        .probe("row chips \(items.first ?? "")")
    }
}

struct ColorRow: View {
    var title: String
    var value: RGBA
    var clear = false
    var set: (RGBA) -> Void
    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.caption).foregroundStyle(Theme.dim).frame(width: 78, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if clear {
                        Button { set(.clear) } label: { Image(systemName: "circle.slash").font(.title2).foregroundStyle(value.a == 0 ? Theme.accent : Theme.dim).frame(width: 34, height: 36) }
                            .accessibilityLabel("No \(title.lowercased())")
                    }
                    ColorPicker("Custom colour", selection: Binding(get: { Color(value) }, set: { c in
                        let r = c.resolve(in: .init())
                        set(RGBA(r: Double(r.red), g: Double(r.green), b: Double(r.blue), a: Double(r.opacity)))
                    })).labelsHidden()
                    ForEach(RGBA.palette, id: \.self) { c in
                        Button { set(c) } label: {
                            Circle().fill(Color(c)).frame(width: 28, height: 28)
                                .overlay(Circle().strokeBorder(c == value ? Theme.accent : Color.white.opacity(0.25), lineWidth: c == value ? 3 : 1))
                                .frame(width: 34, height: 36)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .probe("row colour \(title)")
    }
}

struct Flow: Layout {
    var spacing = 6.0
    private func place(_ w: Double, _ views: Subviews) -> (CGSize, [CGPoint]) {
        var x = 0.0, y = 0.0, row = 0.0, out: [CGPoint] = []
        for v in views {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > w { x = 0; y += row + spacing; row = 0 }
            out.append(CGPoint(x: x, y: y))
            x += s.width + spacing
            row = max(row, s.height)
        }
        return (CGSize(width: w, height: y + row), out)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? 320, subviews).0 }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, place(b.width, subviews).1) { v.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
    }
}

/// Keeps whatever its content reads from refreshing the views around it.
struct Isolate<V: View>: View {
    @ViewBuilder let content: () -> V
    var body: some View { content() }
}

/// Calls back on every screen refresh until told to stop.
final class Ticker: NSObject {
    private var link: CADisplayLink?, act: ((Double) -> Bool)?, last = 0.0

    /// `act` gets the seconds since the previous refresh and returns false to stop.
    func start(rate: Float = 120, _ act: @escaping (Double) -> Bool) {
        stop()
        self.act = act
        let l = CADisplayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, rate), maximum: rate, preferred: rate)
        l.add(to: .main, forMode: .common)
        link = l
    }
    func stop() { link?.invalidate(); link = nil; act = nil; last = 0 }

    @objc private func tick(_ l: CADisplayLink) {
        let dt = last == 0 ? l.targetTimestamp - l.timestamp : l.timestamp - last
        last = l.timestamp
        if act?(dt) != true { stop() }
    }
}

#if DEBUG
private struct Probe: ViewModifier {
    let name: String
    @State private var id = UUID()
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { SelfTest.frames[name] = $0; SelfTest.owners[name] = id }
            // Another view may have taken over the name by now.
            .onDisappear { if SelfTest.owners[name] == id { SelfTest.frames[name] = nil } }
    }
}
#endif

extension View {
    /// Reports a view's frame to the layout check. Does nothing in release builds.
    @ViewBuilder func probe(_ name: String) -> some View {
        #if DEBUG
        modifier(Probe(name: name))
        #else
        self
        #endif
    }
}
