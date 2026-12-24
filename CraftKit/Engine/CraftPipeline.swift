//
//  CraftPipeline.swift
//  CraftKit
//
//  Created by Rafi Mahmud on 22/12/26.
//
//  The full edit as one Core Image graph:
//  beauty → tune → adjust (AdjustKit) → look → effects → canvas → text and stickers.
//

import AdjustKit
import CoreImage

/// What the pipeline needs besides the document.
public struct RenderContext: @unchecked Sendable {
    /// Subject mask and depth for Adjust's subject/depth tools.
    public var adjustAnalysis: AdjustAnalysis?
    /// Faces for Beauty.
    public var faces: FaceAnalysis?
    /// Seconds into the video (animated effects and grain). 0 for photos.
    public var time: Double = 0
    /// Text and stickers, drawn at the canvas size (any resolution; it is scaled to fit).
    public var overlay: CIImage?

    public init(adjustAnalysis: AdjustAnalysis? = nil, faces: FaceAnalysis? = nil, time: Double = 0,
                overlay: CIImage? = nil) {
        self.adjustAnalysis = adjustAnalysis
        self.faces = faces
        self.time = time
        self.overlay = overlay
    }
}

public enum CraftPipeline {
    /// Load kernels before the first frame.
    public static func warmUp() { CK.warmUp() }

    /// Colour, retouch and effects; no geometry. Origin (0, 0), same size as `image`.
    public static func develop(_ doc: EditDocument, image: CIImage, context: RenderContext,
                               skipEffects: Bool = false) -> CIImage {
        var img = image.atOrigin
        img = BeautyRenderer.apply(doc.beauty, faces: context.faces, to: img)
        img = TuneRenderer.apply(doc.tune, to: img, time: context.time)
        if !doc.adjust.isNeutral {
            img = AdjustPipeline.apply(doc.adjust, to: img, analysis: context.adjustAnalysis)
        }
        if let selection = doc.look, let look = LookLibrary.look(id: selection.id) {
            img = LookRenderer.apply(look, amount: selection.amount, to: img, time: context.time)
        }
        if !skipEffects {
            for fx in doc.effects {
                img = EffectRenderer.apply(fx, to: img, time: context.time)
            }
        }
        return img.cropped(to: CGRect(origin: .zero, size: image.extent.size))
    }

    /// The finished frame: develop, canvas, then overlays. Origin (0, 0).
    public static func render(_ doc: EditDocument, image: CIImage, context: RenderContext) -> CIImage {
        let developed = develop(doc, image: image, context: context)
        var out = CanvasRenderer.apply(doc.canvas, to: developed)
        if let overlay = context.overlay, !overlay.extent.isEmpty {
            out = overlay.resized(to: out.extent.size).composited(over: out)
        }
        return out
    }

    /// One look applied on its own (for thumbnails).
    public static func preview(look: Look, on image: CIImage, amount: Double = 1) -> CIImage {
        LookRenderer.apply(look, amount: amount, to: image.atOrigin, time: 0)
    }

    /// One effect applied on its own (for thumbnails).
    public static func preview(effect: EffectInstance, on image: CIImage, time: Double = 0) -> CIImage {
        EffectRenderer.apply(effect, to: image.atOrigin, time: time)
    }
}
