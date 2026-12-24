//
//  AdjustRenderer.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//

import CoreImage
import Metal

/// The GPU objects every render shares: one Metal device and queue and two Core Image
/// contexts. Contexts are expensive to create and safe to use from any thread, so make them
/// once.
public final class AdjustRenderer: @unchecked Sendable {
    public static let shared = AdjustRenderer()

    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    /// Interactive preview. Keeps Core Image's intermediate cache on, so while you drag one
    /// slider the unchanged stages before it can be reused.
    public let previewContext: CIContext
    /// One-off full-resolution renders (export, analysis). No intermediate cache.
    public let exportContext: CIContext

    public init() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            fatalError("AdjustKit needs Metal.")
        }
        self.device = device
        commandQueue = queue
        commandQueue.label = "AdjustKit.preview"
        previewContext = CIContext(mtlCommandQueue: queue, options: [
            .workingFormat: CIFormat.RGBAh,
            .name: "AdjustKit.preview",
        ])
        exportContext = CIContext(mtlDevice: device, options: [
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false,
            .name: "AdjustKit.export",
        ])
    }
}
