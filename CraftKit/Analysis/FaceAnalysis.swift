//
//  FaceAnalysis.swift
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  Detects faces and landmarks with Vision, then draws region masks (skin, teeth, eyes,
//  iris) as polygons. Everything is stored normalized, so it fits any render size.
//

import CoreGraphics
import CoreImage
import Foundation
import CoreML
import Vision

/// One face. Points are normalized with a bottom-left origin (Core Image's space).
public struct DetectedFace: Sendable {
    public let bounds: CGRect
    public let contour: [CGPoint]
    public let leftEye: [CGPoint]
    public let rightEye: [CGPoint]
    public let leftBrow: [CGPoint]
    public let rightBrow: [CGPoint]
    public let outerLips: [CGPoint]
    public let innerLips: [CGPoint]
    public let nose: [CGPoint]
    public let leftPupil: CGPoint?
    public let rightPupil: CGPoint?

    static func centroid(_ pts: [CGPoint]) -> CGPoint {
        guard !pts.isEmpty else { return .zero }
        let s = pts.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: s.x / CGFloat(pts.count), y: s.y / CGFloat(pts.count))
    }
    static func width(_ pts: [CGPoint], aspect: CGFloat) -> CGFloat {
        guard let minX = pts.map(\.x).min(), let maxX = pts.map(\.x).max() else { return 0 }
        return (maxX - minX) * aspect
    }

    var leftEyeCenter: CGPoint { leftPupil ?? Self.centroid(leftEye) }
    var rightEyeCenter: CGPoint { rightPupil ?? Self.centroid(rightEye) }

    /// Forehead top, estimated above the brows (Vision's contour stops at the jaw).
    var foreheadTop: CGPoint {
        let brow = Self.centroid(leftBrow + rightBrow)
        let chin = contour.isEmpty ? CGPoint(x: bounds.midX, y: bounds.minY) : contour[contour.count / 2]
        return CGPoint(x: brow.x + (brow.x - chin.x) * 0.5, y: brow.y + (brow.y - chin.y) * 0.5)
    }
}

/// Faces found in an image plus their masks.
public struct FaceAnalysis: @unchecked Sendable {
    public let faces: [DetectedFace]
    /// Size the masks were drawn at (pixels).
    let maskSize: CGSize
    let skinPolygon: CGImage?
    let teeth: CGImage?
    let eyes: CGImage?
    let iris: CGImage?
    /// Image aspect (width / height), used to keep geometry round.
    let aspect: CGFloat

    public var isEmpty: Bool { faces.isEmpty }
    public static let empty = FaceAnalysis(faces: [], maskSize: .zero, skinPolygon: nil, teeth: nil, eyes: nil, iris: nil, aspect: 1)

    /// Runs Vision on `image` (oriented). Synchronous: call it off the main thread.
    public static func detect(in image: CIImage) -> FaceAnalysis {
        let e = image.extent
        guard e.width > 1, e.height > 1 else { return .empty }
        let request = VNDetectFaceLandmarksRequest()
        #if targetEnvironment(simulator)
        // The simulator has no Neural Engine: run every stage on the CPU.
        if let stages = try? request.supportedComputeStageDevices {
            for (stage, devices) in stages {
                if let cpu = devices.first(where: { if case .cpu = $0 { return true } else { return false } }) {
                    request.setComputeDevice(cpu, for: stage)
                }
            }
        }
        #endif
        let handler = VNImageRequestHandler(ciImage: image.atOrigin, options: [:])
        do { try handler.perform([request]) } catch {
            print("[CraftKit] face detection failed: \(error.localizedDescription)")
            return .empty
        }
        let observations = (request.results ?? []).filter { $0.landmarks != nil }
            .sorted { $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height }
            .prefix(4)
        let faces = observations.compactMap { face(from: $0) }
        guard !faces.isEmpty else { return .empty }

        let aspect = e.width / e.height
        let long: CGFloat = 1024
        let size = aspect >= 1 ? CGSize(width: long, height: (long / aspect).rounded())
                               : CGSize(width: (long * aspect).rounded(), height: long)
        return FaceAnalysis(faces: faces, maskSize: size,
                            skinPolygon: draw(size) { ctx in faces.forEach { skin($0, ctx, size) } },
                            teeth: draw(size) { ctx in faces.forEach { teeth($0, ctx, size) } },
                            eyes: draw(size) { ctx in faces.forEach { eyes($0, ctx, size) } },
                            iris: draw(size) { ctx in faces.forEach { iris($0, ctx, size, aspect: aspect) } },
                            aspect: aspect)
    }

    private static func face(from o: VNFaceObservation) -> DetectedFace? {
        guard let l = o.landmarks else { return nil }
        let b = o.boundingBox
        func pts(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint] {
            guard let region else { return [] }
            return region.normalizedPoints.map { CGPoint(x: b.minX + $0.x * b.width, y: b.minY + $0.y * b.height) }
        }
        let contour = pts(l.faceContour)
        guard contour.count >= 5 else { return nil }
        return DetectedFace(bounds: b, contour: contour, leftEye: pts(l.leftEye), rightEye: pts(l.rightEye),
                            leftBrow: pts(l.leftEyebrow), rightBrow: pts(l.rightEyebrow),
                            outerLips: pts(l.outerLips), innerLips: pts(l.innerLips), nose: pts(l.nose),
                            leftPupil: pts(l.leftPupil).first, rightPupil: pts(l.rightPupil).first)
    }

    // MARK: Mask drawing (Core Graphics' bottom-left origin matches Core Image)

    private static func draw(_ size: CGSize, _ body: (CGContext) -> Void) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: size))
        body(ctx)
        return ctx.makeImage()
    }

    private static func path(_ pts: [CGPoint], _ size: CGSize, scaleAboutCenter s: CGFloat = 1) -> CGPath {
        let c = DetectedFace.centroid(pts)
        let path = CGMutablePath()
        for (i, p) in pts.enumerated() {
            let q = CGPoint(x: (c.x + (p.x - c.x) * s) * size.width, y: (c.y + (p.y - c.y) * s) * size.height)
            if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
        }
        path.closeSubpath()
        return path
    }

    private static func skin(_ f: DetectedFace, _ ctx: CGContext, _ size: CGSize) {
        func px(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: p.y * size.height) }
        let outline = CGMutablePath()
        let jaw = f.contour.map(px)
        outline.addLines(between: jaw)
        let top = px(f.foreheadTop)
        let first = jaw[0], last = jaw[jaw.count - 1]
        let control = CGPoint(x: 2 * top.x - 0.5 * (first.x + last.x), y: 2 * top.y - 0.5 * (first.y + last.y))
        outline.addQuadCurve(to: first, control: control)
        outline.closeSubpath()
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.addPath(outline)
        ctx.fillPath()

        // Cut out eyes, brows and lips.
        ctx.setFillColor(gray: 0, alpha: 1)
        for region in [f.leftEye, f.rightEye] where region.count > 2 {
            ctx.addPath(path(region, size, scaleAboutCenter: 1.5)); ctx.fillPath()
        }
        if f.outerLips.count > 2 { ctx.addPath(path(f.outerLips, size, scaleAboutCenter: 1.1)); ctx.fillPath() }
        let faceWidth = DetectedFace.width(f.contour, aspect: 1) * size.width
        ctx.setStrokeColor(gray: 0, alpha: 1)
        ctx.setLineWidth(max(faceWidth * 0.05, 2))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for brow in [f.leftBrow, f.rightBrow] where brow.count > 1 {
            ctx.addLines(between: brow.map(px)); ctx.strokePath()
        }
    }

    private static func teeth(_ f: DetectedFace, _ ctx: CGContext, _ size: CGSize) {
        guard f.innerLips.count > 2 else { return }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.addPath(path(f.innerLips, size, scaleAboutCenter: 0.95))
        ctx.fillPath()
    }

    private static func eyes(_ f: DetectedFace, _ ctx: CGContext, _ size: CGSize) {
        ctx.setFillColor(gray: 1, alpha: 1)
        for region in [f.leftEye, f.rightEye] where region.count > 2 {
            ctx.addPath(path(region, size, scaleAboutCenter: 1.05)); ctx.fillPath()
        }
    }

    private static func iris(_ f: DetectedFace, _ ctx: CGContext, _ size: CGSize, aspect: CGFloat) {
        for (region, pupil) in [(f.leftEye, f.leftPupil), (f.rightEye, f.rightPupil)] where region.count > 2 {
            let center = pupil ?? DetectedFace.centroid(region)
            let eyeWidth = DetectedFace.width(region, aspect: 1) * size.width
            let r = eyeWidth * 0.24
            let c = CGPoint(x: center.x * size.width, y: center.y * size.height)
            ctx.saveGState()
            ctx.addPath(path(region, size))
            ctx.clip()
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            ctx.setFillColor(gray: 0, alpha: 1)
            let pr = r * 0.38
            ctx.fillEllipse(in: CGRect(x: c.x - pr, y: c.y - pr, width: 2 * pr, height: 2 * pr))
            ctx.restoreGState()
        }
    }

    // MARK: Masks at render size

    func mask(_ image: CGImage?, fitting extent: CGRect, feather: CGFloat) -> CIImage? {
        guard let image else { return nil }
        let m = CIImage(cgImage: image).resized(to: extent.size)
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
        return m.gaussian(feather)
    }

    /// Union of face bounds (pixels), padded by `pad` of the face size.
    func faceBounds(in extent: CGRect, pad: CGFloat) -> CGRect {
        var r = CGRect.null
        for f in faces {
            let top = f.foreheadTop
            var b = f.bounds.union(CGRect(x: top.x, y: top.y, width: 0.001, height: 0.001))
            b = b.insetBy(dx: -b.width * pad, dy: -b.height * pad)
            r = r.union(CGRect(x: extent.minX + b.minX * extent.width, y: extent.minY + b.minY * extent.height,
                               width: b.width * extent.width, height: b.height * extent.height))
        }
        return r.intersection(extent).integral
    }
}
