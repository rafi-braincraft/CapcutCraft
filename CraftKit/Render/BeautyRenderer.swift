//
//  BeautyRenderer.swift
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  Retouching on detected faces: skin (bilateral smoothing, even tone, matte, brighten),
//  teeth, eyes, and a gentle face-shape warp.
//

import CoreImage

enum BeautyRenderer {
    static func apply(_ b: BeautySettings, faces: FaceAnalysis?, to img: CIImage) -> CIImage {
        guard b.hasChanges, let faces, !faces.isEmpty else { return img }
        let e = img.extent
        let faceWidth = faces.faces.map { $0.bounds.width * e.width }.max() ?? e.width * 0.3
        var out = img

        if b.hasShapeChanges { out = shape(b, faces, out) }

        let skinTools = [b[.smooth], b[.evenTone], b[.matte], b[.brighten]]
        if skinTools.contains(where: { $0 > 0 }) {
            out = skin(b, faces, out, faceWidth: faceWidth)
        }
        if b[.teeth] > 0, let mask = faces.mask(faces.teeth, fitting: e, feather: faceWidth * 0.008) {
            out = CK.kTeeth.apply(extent: e, arguments: [out, mask, b[.teeth]]) ?? out
        }
        if b[.eyes] > 0 || b[.eyeColor] > 0,
           let eyes = faces.mask(faces.eyes, fitting: e, feather: faceWidth * 0.006),
           let iris = faces.mask(faces.iris, fitting: e, feather: faceWidth * 0.005) {
            out = CK.kEyes.apply(extent: e, arguments: [
                out, eyes, iris, CIVector(x: b[.eyes], y: b[.eyeColor], z: b.eyeHue, w: 0)]) ?? out
        }
        return out
    }

    private static func skin(_ b: BeautySettings, _ faces: FaceAnalysis, _ img: CIImage, faceWidth: CGFloat) -> CIImage {
        let e = img.extent
        guard let poly = faces.mask(faces.skinPolygon, fitting: e, feather: faceWidth * 0.02) else { return img }
        let mask = (CK.kSkinQualifier.apply(extent: e, arguments: [img, poly]) ?? poly).gaussian(faceWidth * 0.006)

        // Smoothing only where faces are: the bilateral pass is the costly one.
        let box = faces.faceBounds(in: e, pad: 0.15)
        guard !box.isEmpty else { return img }
        let radius = max(faceWidth * 0.022, 2)
        let smooth = CK.applyGeneral(CK.kSurfaceBlur, img.cropped(to: box.insetBy(dx: -radius * 2, dy: -radius * 2)),
                                     reach: radius, extent: box, [radius, 0.085, CK.rect(box)])
            .composited(over: img)
        let mean = img.gaussian(faceWidth * 0.06)
        return CK.kSkinFinish.apply(extent: e, arguments: [
            img, smooth, mean, mask, CIVector(x: b[.smooth], y: b[.evenTone], z: b[.matte], w: b[.brighten])]) ?? img
    }

    private static func shape(_ b: BeautySettings, _ faces: FaceAnalysis, _ img: CIImage) -> CIImage {
        let e = img.extent
        func px(_ p: CGPoint) -> CGPoint { CGPoint(x: e.minX + p.x * e.width, y: e.minY + p.y * e.height) }
        var args: [Any] = [CK.rect(e)]
        var reach: CGFloat = 0
        for i in 0..<2 {
            guard i < faces.faces.count else {
                args += [CIVector(x: 0, y: 0, z: 0, w: 0), CIVector(x: 0, y: 0, z: 0, w: 0),
                         CIVector(x: 0, y: 0, z: 0, w: 0), CIVector(x: 0, y: 0, z: 0, w: 0)]
                continue
            }
            let f = faces.faces[i]
            var l = px(f.leftEyeCenter), r = px(f.rightEyeCenter)
            if l.x > r.x { swap(&l, &r) }
            let roll = atan2(r.y - l.y, r.x - l.x)
            let jaw = f.contour.map(px)
            let top = px(f.foreheadTop)
            let all = jaw + [top]
            let minX = all.map(\.x).min() ?? 0, maxX = all.map(\.x).max() ?? 0
            let minY = all.map(\.y).min() ?? 0, maxY = all.map(\.y).max() ?? 0
            let center = CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
            let rx = (maxX - minX) / 2, ry = (maxY - minY) / 2
            let eyeR = max(DetectedFace.width(f.leftEye, aspect: 1), DetectedFace.width(f.rightEye, aspect: 1)) * e.width / 2
            let nose = px(DetectedFace.centroid(f.nose))
            reach = max(reach, rx * 0.25)
            args += [CIVector(x: center.x, y: center.y, z: rx, w: ry),
                     CIVector(x: l.x, y: l.y, z: r.x, w: r.y),
                     CIVector(x: eyeR, y: nose.x, z: nose.y, w: rx * 0.32),
                     CIVector(x: b[.slim], y: b[.enlargeEyes], z: b[.nose], w: roll)]
        }
        let input = img.edgePadded(reach + 4)
        let pad = reach + 4
        return CK.kFaceWarp.apply(extent: e, roiCallback: { _, r in r.insetBy(dx: -pad, dy: -pad) },
                                  image: input, arguments: args) ?? img
    }
}
