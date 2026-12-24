import CoreImage
import os
import SwiftUI

/// How far the photo is enlarged on the screen, and where to.
@Observable final class StageState {
    var zoom = 1.0
    var pan = CGSize.zero
    /// Shows the photo as it came, for as long as a finger rests on it.
    var original = false

    func reset() { zoom = 1; pan = .zero }

    /// The picture's place on the screen: `rest` is where it lies at zoom 1.
    func frame(_ rest: CGRect) -> CGRect {
        CGRect(x: rest.midX + pan.width - rest.width * zoom / 2, y: rest.midY + pan.height - rest.height * zoom / 2, width: rest.width * zoom, height: rest.height * zoom)
    }

    /// Zooms so that the point under the fingers stays there.
    func zoom(by k: Double, at p: CGPoint, _ rest: CGRect) {
        let new = min(max(zoom * k, 1), 10), f = new / zoom, c = CGPoint(x: rest.midX + pan.width, y: rest.midY + pan.height)
        pan.width += (c.x - p.x) * (f - 1)
        pan.height += (c.y - p.y) * (f - 1)
        zoom = new
        settle(rest)
    }

    /// Keeps the picture from leaving its place.
    func settle(_ rest: CGRect) {
        let x = rest.width * (zoom - 1) / 2, y = rest.height * (zoom - 1) / 2 + (zoom > 1.01 ? 120 : 0)
        pan.width = min(max(pan.width, -x), x)
        pan.height = min(max(pan.height, -y), y)
        if zoom <= 1.01 { reset() }
    }
}

/// What fingers do on the photo itself.
struct StageTouches {
    var tap: (CGPoint) -> Void = { _ in }
    var hold: (Bool) -> Void = { _ in }
    /// Set while one finger paints. Gets the points of a stroke, and whether it begins or ends there.
    var paint: ((CGPoint, _ first: Bool, _ last: Bool) -> Void)?
}

/// Draws a picture straight onto the screen: as sharp as the screen at any zoom, and quick enough to follow a slider.
struct PhotoStage: UIViewRepresentable {
    /// Changes whenever the scene looks different.
    var key: Int
    /// The shape of the picture.
    var aspect: Double
    /// Where the picture lies in this view, and where it lies at zoom 1 once nothing moves any more.
    var frame: CGRect
    var rest: CGRect
    /// Shorter side of the picture at its full size. Enlarging draws no more than that.
    var detail: Double
    /// Parts of the picture may be see-through, which a chequered ground shows.
    var clear = false
    var ground = RGBA(r: 0.03, g: 0.032, b: 0.038)
    var state: StageState
    var touches = StageTouches()
    var scene: RenderScene

    func makeUIView(context: Context) -> StageView { StageView() }
    func updateUIView(_ v: StageView, context: Context) { v.show(self) }
}

final class StageView: UIView, UIGestureRecognizerDelegate {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    private var metal: CAMetalLayer { layer as! CAMetalLayer }
    private let artist = StageArtist(), one = UIPanGestureRecognizer(), two = UIPanGestureRecognizer()
    private var now: PhotoStage?

    override init(frame: CGRect) {
        super.init(frame: frame)
        metal.device = MTLCreateSystemDefaultDevice()
        metal.pixelFormat = .bgra8Unorm
        metal.framebufferOnly = false
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        isOpaque = true
        isAccessibilityElement = true
        accessibilityLabel = "Photo"
        accessibilityHint = "Touch and hold to see the original"
        one.maximumNumberOfTouches = 1
        two.minimumNumberOfTouches = 2
        one.addTarget(self, action: #selector(oneFinger)); two.addTarget(self, action: #selector(twoFingers))
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched)), hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped)), twice = UITapGestureRecognizer(target: self, action: #selector(tappedTwice))
        hold.minimumPressDuration = 0.22
        twice.numberOfTapsRequired = 2
        tap.require(toFail: twice)
        for g in [one, two, pinch, hold, tap, twice] { g.delegate = self; addGestureRecognizer(g) }
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ s: PhotoStage) { now = s; redraw() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let k = traitCollection.displayScale
        metal.contentsScale = k
        metal.drawableSize = CGSize(width: max(bounds.width * k, 1), height: max(bounds.height * k, 1))
        redraw()
    }

    private func redraw() {
        guard let s = now, bounds.width > 1, bounds.height > 1, s.frame.width > 1, s.rest.width > 1 else { return }
        let k = metal.contentsScale, rest = min(s.rest.width, s.rest.height) * k
        // The picture is drawn at the size of the screen, and at two and four times that once it is enlarged.
        // Steps keep what is remembered about it, such as where people are, good for a while.
        var short = rest
        while short < rest * s.state.zoom / 1.3, short < rest * 4, short < s.detail { short *= 2 }
        if short > rest { short = max(min(short, s.detail), rest) }
        func even(_ v: Double) -> Double { max((v / 2).rounded() * 2, 2) }
        let size = s.aspect >= 1 ? CGSize(width: even(short * s.aspect), height: even(short)) : CGSize(width: even(short), height: even(short / s.aspect)), f = s.frame
        var to = CGRect(x: f.minX * k, y: (bounds.height - f.maxY) * k, width: f.width * k, height: f.height * k)
        // Pixel on pixel when it can be, which is sharper than nearly so.
        if abs(to.width - size.width) < 3, abs(to.height - size.height) < 3 { to = CGRect(x: to.minX.rounded(), y: to.minY.rounded(), width: size.width, height: size.height) }
        artist.draw(.init(key: s.key, whole: short <= rest, scene: s.scene, size: size, to: to, view: metal.drawableSize, clear: s.clear, scale: k, ground: s.ground), on: metal)
    }

    // MARK: Fingers

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        (g is UIPinchGestureRecognizer && other === two) || (other is UIPinchGestureRecognizer && g === two)
    }
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let s = now else { return false }
        if g === one { return s.touches.paint != nil || s.state.zoom > 1.01 }
        if g is UILongPressGestureRecognizer { return s.touches.paint == nil }
        return true
    }
    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        guard let s = now, g.state == .changed || g.state == .began else { return }
        s.state.zoom(by: g.scale, at: g.location(in: self), s.rest)
        g.scale = 1
    }
    @objc private func twoFingers(_ g: UIPanGestureRecognizer) { move(g) }
    @objc private func oneFinger(_ g: UIPanGestureRecognizer) {
        guard let paint = now?.touches.paint else { return move(g) }
        let p = g.location(in: self)
        switch g.state {
        case .began:
            // The recogniser waits for some movement. The stroke starts where the finger came down.
            let d = g.translation(in: self)
            paint(CGPoint(x: p.x - d.x, y: p.y - d.y), true, false)
            paint(p, false, false)
        case .changed: paint(p, false, false)
        case .ended, .cancelled: paint(p, false, true)
        default: break
        }
    }
    private func move(_ g: UIPanGestureRecognizer) {
        guard let s = now, g.state == .changed else { return }
        let d = g.translation(in: self)
        s.state.pan.width += d.x; s.state.pan.height += d.y
        s.state.settle(s.rest)
        g.setTranslation(.zero, in: self)
    }
    @objc private func held(_ g: UILongPressGestureRecognizer) {
        if g.state == .began { now?.touches.hold(true) } else if g.state == .ended || g.state == .cancelled { now?.touches.hold(false) }
    }
    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: self)
        if let paint = now?.touches.paint { paint(p, true, false); paint(p, false, true) } else { now?.touches.tap(p) }
    }
    @objc private func tappedTwice(_ g: UITapGestureRecognizer) {
        guard let s = now else { return }
        if s.state.zoom > 1.2 { s.state.reset() } else { s.state.zoom(by: 2.5, at: g.location(in: self), s.rest) }
    }
}

/// Draws away from the interface. When changes come faster than pictures, the ones in between are left out.
nonisolated final class StageArtist: @unchecked Sendable {
    struct Job: Sendable {
        var key: Int
        /// The picture is as large as its place on the screen. Then it is kept, and moving it costs next to nothing.
        var whole: Bool
        var scene: RenderScene
        /// The picture's own size, and its place in the view. Both in pixels, y up.
        var size: CGSize, to: CGRect, view: CGSize
        var clear: Bool, scale: Double, ground: RGBA
    }
    private let queue = DispatchQueue(label: "photo stage", qos: .userInteractive), renderer = SceneRenderer()
    private let state = OSAllocatedUnfairLock<(next: Job?, busy: Bool)>(uncheckedState: (nil, false))
    private var kept: (key: Int, size: CGSize, buffer: CVPixelBuffer)?
    #if DEBUG
    /// Milliseconds each picture took, for the speed test.
    static let times = OSAllocatedUnfairLock<[Double]>(uncheckedState: [])
    #endif

    private func drawn(_ j: Job) -> CIImage { renderer.render(j.scene, at: 0, size: j.size) { _ in nil } }
    func draw(_ j: Job, on layer: CAMetalLayer) {
        let idle = state.withLockUnchecked { s in s.next = j; defer { s.busy = true }; return !s.busy }
        guard idle else { return }
        nonisolated(unsafe) let layer = layer
        queue.async { [self] in while let j = take() { autoreleasepool { paint(j, layer) } } }
    }
    private func take() -> Job? { state.withLockUnchecked { s in defer { s.next = nil }; if s.next == nil { s.busy = false }; return s.next } }

    private static func run(_ i: CIImage, _ box: CGRect, _ to: CIRenderDestination) -> Bool {
        to.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        return (try? SceneRenderer.context.startTask(toRender: i, from: box, to: to, at: .zero).waitUntilCompleted()) != nil
    }

    /// The whole picture at the size of the screen, drawn only when something in it changed.
    private func picture(_ j: Job) -> CIImage {
        guard j.whole else { return drawn(j) }
        if let k = kept, k.key == j.key, k.size == j.size { return CIImage(cvPixelBuffer: k.buffer) }
        // The one on the screen has already been copied there, so its memory is used again.
        var buffer = kept?.size == j.size ? kept?.buffer : nil
        kept = nil
        if buffer == nil { CVPixelBufferCreate(nil, Int(j.size.width), Int(j.size.height), kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &buffer) }
        guard let buffer else { return drawn(j) }
        let to = CIRenderDestination(pixelBuffer: buffer)
        to.blendsInDestinationColorSpace = false
        guard Self.run(drawn(j), CGRect(origin: .zero, size: j.size), to) else { return CIImage.empty() }
        kept = (j.key, j.size, buffer)
        return CIImage(cvPixelBuffer: buffer)
    }

    private func paint(_ j: Job, _ layer: CAMetalLayer) {
        let began = Date(), box = CGRect(origin: .zero, size: j.view)
        var i = picture(j).transformed(by: CGAffineTransform(a: j.to.width / j.size.width, b: 0, c: 0, d: j.to.height / j.size.height, tx: j.to.minX, ty: j.to.minY))
        if j.clear {
            let squares = CIFilter(name: "CICheckerboardGenerator", parameters: ["inputCenter": CIVector(x: 0, y: 0), "inputColor0": CIColor(red: 0.3, green: 0.3, blue: 0.32), "inputColor1": CIColor(red: 0.42, green: 0.42, blue: 0.44), "inputWidth": 8 * j.scale, "inputSharpness": 1])!.outputImage!
            i = i.composited(over: squares.cropped(to: j.to))
        }
        guard let d = layer.nextDrawable() else { return }
        nonisolated(unsafe) let texture = d.texture
        let to = CIRenderDestination(width: texture.width, height: texture.height, pixelFormat: .bgra8Unorm, commandBuffer: nil) { texture }
        guard Self.run(i.composited(over: j.ground.image(box)), box, to) else { return }
        d.present()
        #if DEBUG
        Self.times.withLock { $0.append(Date().timeIntervalSince(began) * 1000) }
        #endif
    }
}
