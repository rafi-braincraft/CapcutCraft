//
//  AdjustDepthModel.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//

import CoreImage
import CoreML
import Foundation
import Vision

/// An optional Core ML monocular depth model, for real depth on photos that weren't shot in
/// Portrait mode. AdjustKit doesn't ship one. Add any image-in / image-out depth model to the
/// app target (for example Apple's Core ML conversion of Depth Anything V2 Small) and load it
/// with `bundled(named:)`.
public struct AdjustDepthModel: @unchecked Sendable {
    let model: VNCoreMLModel
    /// True for disparity / inverse-depth models (near = bright), as most monocular models are.
    public let nearIsBright: Bool

    public init(model: MLModel, nearIsBright: Bool = true) throws {
        self.model = try VNCoreMLModel(for: model)
        self.nearIsBright = nearIsBright
    }

    /// Loads a compiled model (`<name>.mlmodelc`) from `bundle`. Returns nil if it isn't there.
    public static func bundled(named name: String, in bundle: Bundle = .main,
                               nearIsBright: Bool = true) -> AdjustDepthModel? {
        guard let url = bundle.url(forResource: name, withExtension: "mlmodelc") else { return nil }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        guard let model = try? MLModel(contentsOf: url, configuration: configuration) else { return nil }
        return try? AdjustDepthModel(model: model, nearIsBright: nearIsBright)
    }

    /// Raw model output for `image`, or nil if the model doesn't return an image.
    func estimate(_ image: CGImage) -> CIImage? {
        let request = VNCoreMLRequest(model: model)
        request.imageCropAndScaleOption = .scaleFill
        let handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([request])) != nil,
              let observation = request.results?.first as? VNPixelBufferObservation else { return nil }
        // Depth is data, not colour: no colour management.
        return CIImage(cvPixelBuffer: observation.pixelBuffer, options: [.colorSpace: NSNull()])
    }
}
