//
//  AdjustSource.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//

import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum AdjustError: LocalizedError, Sendable {
    case unreadableImage
    case renderFailed
    case encodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableImage: "This file couldn't be read as a photo."
        case .renderFailed: "The photo couldn't be rendered."
        case .encodingFailed(let format): "The photo couldn't be saved as \(format)."
        }
    }
}

/// The original photo file. Kept as encoded data: the full-resolution pixels are only
/// decoded for export, and previews are decoded straight at screen size by ImageIO.
public final class AdjustSource: @unchecked Sendable {
    public let data: Data
    /// Size after applying the EXIF orientation.
    public let pixelSize: CGSize
    /// Colour space for exports: the photo's own (e.g. Display P3) when it's an RGB space.
    public let colorSpace: CGColorSpace
    /// ImageIO properties of the original (EXIF, TIFF, GPS…).
    public let properties: [String: Any]
    /// The file carries a Portrait-mode disparity or depth map.
    public let hasDepthData: Bool

    private let imageSource: CGImageSource

    public init(data: Data) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
              width > 0, height > 0
        else { throw AdjustError.unreadableImage }

        self.data = data
        self.imageSource = source
        self.properties = properties

        let orientation = properties[kCGImagePropertyOrientation as String] as? UInt32 ?? 1
        let rotated = (5...8).contains(orientation)
        pixelSize = rotated ? CGSize(width: height, height: width) : CGSize(width: width, height: height)

        // Creating the CGImage doesn't decode it; we only want its colour space.
        let embedded = CGImageSourceCreateImageAtIndex(source, 0, nil)?.colorSpace
        if let embedded, embedded.model == .rgb, embedded.supportsOutput {
            colorSpace = embedded
        } else {
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }

        hasDepthData = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeDisparity) != nil
            || CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, kCGImageAuxiliaryDataTypeDepth) != nil
    }

    public convenience init(contentsOf url: URL) throws {
        try self.init(data: try Data(contentsOf: url, options: .mappedIfSafe))
    }

    public var longSide: Int { Int(max(pixelSize.width, pixelSize.height)) }

    /// The photo, oriented, with its extent at (0, 0).
    /// - Parameter maxPixelSize: longest side wanted. Smaller sizes are decoded directly at that
    ///   size by ImageIO (much faster than decoding everything and scaling down).
    public func image(maxPixelSize: Int? = nil) throws -> CIImage {
        if let maxPixelSize, maxPixelSize < longSide {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary)
            else { throw AdjustError.unreadableImage }
            return CIImage(cgImage: thumbnail)
        }
        guard let full = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
            throw AdjustError.unreadableImage
        }
        return full.normalizedToOrigin
    }

    /// Portrait-mode disparity (bigger = nearer), oriented like the photo. Nil for other photos.
    public func disparityImage() -> CIImage? {
        guard hasDepthData else { return nil }
        let image = CIImage(data: data, options: [.auxiliaryDisparity: true, .applyOrientationProperty: true])
        return image?.normalizedToOrigin
    }
}
