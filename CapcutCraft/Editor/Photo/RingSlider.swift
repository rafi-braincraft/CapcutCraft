import SwiftUI

/// A title, a value and a thin line with a ring on it, as wide as the panel. The ring moves with the finger, wherever
/// that is, and never jumps. Two taps put it back.
struct RingSlider: View {
    var title: String
    var value: Double
    var range: ClosedRange<Double> = -1...1
    var neutral = 0.0
    /// Shows what each end does, such as blue to yellow.
    var colors: [Color] = []
    var format: (Double) -> String = { "\(Int(($0 * 100).rounded()))" }
    var set: (Double) -> Void
    @Environment(\.ringSliders) private var rings

    /// The video editor has less room, so there the same slider is one line.
    @ViewBuilder var body: some View {
        if rings { ring } else { SliderRow(title: title, value: value, range: range, reset: neutral, colors: colors, format: format, set: set) }
    }

    private var ring: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).foregroundStyle(.white.opacity(0.78))
                Spacer()
                Text(format(value)).monospacedDigit().foregroundStyle(abs(value - neutral) < 0.005 ? .white.opacity(0.6) : .white)
            }
            .font(.subheadline).allowsHitTesting(false).accessibilityHidden(true)
            RingTrack(value: value, range: range, neutral: neutral, colors: colors, title: title, text: format(value), set: set).frame(height: 32)
        }
        .frame(height: 53)
        .probe("row slider \(title)")
    }
}

private struct RingTrack: UIViewRepresentable {
    var value: Double, range: ClosedRange<Double>, neutral: Double, colors: [Color], title: String, text: String, set: (Double) -> Void
    func makeUIView(context: Context) -> RingControl { RingControl() }
    func updateUIView(_ v: RingControl, context: Context) {
        v.range = range; v.neutral = neutral; v.change = set
        v.tint(colors.map { UIColor($0).cgColor })
        v.value = value
        v.accessibilityLabel = title; v.accessibilityValue = text
    }
}

final class RingControl: UIView, UIGestureRecognizerDelegate {
    var range = -1.0...1.0, neutral = 0.0, change: (Double) -> Void = { _ in }
    var value = 0.0 { didSet { if value != oldValue { place() } } }
    private let line = CAGradientLayer(), used = CALayer(), ring = CAShapeLayer(), tick = UISelectionFeedbackGenerator()
    private var from = 0.0, colors: [CGColor] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        line.startPoint = CGPoint(x: 0, y: 0.5); line.endPoint = CGPoint(x: 1, y: 0.5)
        line.cornerRadius = 1; used.cornerRadius = 1
        used.backgroundColor = UIColor(Theme.accent).cgColor
        ring.path = CGPath(ellipseIn: CGRect(x: -10, y: -10, width: 20, height: 20), transform: nil)
        ring.lineWidth = 2; ring.strokeColor = UIColor.white.cgColor; ring.fillColor = UIColor(white: 0.13, alpha: 1).cgColor
        for l in [line, used, ring] { layer.addSublayer(l) }
        tint([])
        let drag = UIPanGestureRecognizer(target: self, action: #selector(dragged)), twice = UITapGestureRecognizer(target: self, action: #selector(back))
        twice.numberOfTapsRequired = 2
        drag.delegate = self
        addGestureRecognizer(drag); addGestureRecognizer(twice)
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
    }
    required init?(coder: NSCoder) { fatalError() }

    func tint(_ c: [CGColor]) {
        guard c != colors || line.colors == nil else { return }
        colors = c
        line.colors = c.isEmpty ? [UIColor(white: 1, alpha: 0.24).cgColor, UIColor(white: 1, alpha: 0.24).cgColor] : c
        used.isHidden = !c.isEmpty
    }

    override func layoutSubviews() { super.layoutSubviews(); place() }
    private var span: Double { range.upperBound - range.lowerBound }
    private func x(_ v: Double) -> Double { 11 + (bounds.width - 22) * (min(max(v, range.lowerBound), range.upperBound) - range.lowerBound) / span }
    private func place() {
        guard bounds.width > 22 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let y = bounds.midY, at = x(value), zero = x(neutral)
        line.frame = CGRect(x: 1, y: y - 1, width: bounds.width - 2, height: 2)
        used.frame = CGRect(x: min(at, zero), y: y - 1, width: abs(at - zero), height: 2)
        ring.position = CGPoint(x: at, y: y)
        CATransaction.commit()
    }

    // Sideways belongs to the slider, up and down to the list around it.
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let g = g as? UIPanGestureRecognizer else { return true }
        let v = g.velocity(in: self)
        return abs(v.x) > abs(v.y)
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { g is UIPanGestureRecognizer && other.view is UIScrollView }

    @objc private func dragged(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began: from = value; tick.prepare()
        case .changed:
            var v = min(max(from + g.translation(in: self).x / max(bounds.width - 22, 1) * span, range.lowerBound), range.upperBound)
            if abs(v - neutral) < span * 0.012 { v = neutral }
            guard v != value else { return }
            if v == neutral || v == range.lowerBound || v == range.upperBound { tick.selectionChanged() }
            value = v
            change(v)
        default: break
        }
    }
    @objc private func back() { guard value != neutral else { return }; tick.selectionChanged(); value = neutral; change(neutral) }
    override func accessibilityIncrement() { change(min(value + span * 0.05, range.upperBound)) }
    override func accessibilityDecrement() { change(max(value - span * 0.05, range.lowerBound)) }
}
