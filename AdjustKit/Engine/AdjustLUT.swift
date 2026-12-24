//
//  AdjustLUT.swift
//  AdjustKit
//
//  Created by Rafi Mahmud on 21/12/26.
//
//  Optional custom grades. By default the colour tools run the built-in Metal grades;
//  put your own 512×512 PNG lookup tables into an `AdjustLUTSet` to replace them.
//

import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A 3D colour lookup table in the 512×512 PNG layout Prequel uses (8×8 tiles of 64×64):
/// red = x % 64, green = y % 64, blue = tile index = (y / 64) · 8 + (x / 64).
public final class AdjustLUT: @unchecked Sendable {
    public static let dimension = 64
    let cubeData: Data

    public init(cubeData: Data) { self.cubeData = cubeData }

    public convenience init?(pngURL: URL) {
        guard let source = CGImageSourceCreateWithURL(pngURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        self.init(cgImage: image)
    }

    public convenience init?(cgImage: CGImage) {
        guard cgImage.width == 512, cgImage.height == 512,
              let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: 512 * 512 * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 512, height: 512, bitsPerComponent: 8,
                                          bytesPerRow: 512 * 4, space: sRGB,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 512, height: 512))
            return true
        }
        guard drawn else { return nil }
        var cube = [Float](repeating: 0, count: 64 * 64 * 64 * 4)
        var i = 0
        for b in 0..<64 {
            for g in 0..<64 {
                for r in 0..<64 {
                    let x = (b % 8) * 64 + r, y = (b / 8) * 64 + g
                    let o = (y * 512 + x) * 4
                    cube[i] = Float(pixels[o]) / 255
                    cube[i + 1] = Float(pixels[o + 1]) / 255
                    cube[i + 2] = Float(pixels[o + 2]) / 255
                    cube[i + 3] = 1
                    i += 4
                }
            }
        }
        self.init(cubeData: cube.withUnsafeBufferPointer { Data(buffer: $0) })
    }

    /// Writes the identity LUT. Grade it next to a reference photo in Photoshop, Lightroom or
    /// Resolve, export it and load it with `init(pngURL:)`.
    public static func writeIdentityPNG(to url: URL) throws {
        var pixels = [UInt8](repeating: 255, count: 512 * 512 * 4)
        for y in 0..<512 {
            for x in 0..<512 {
                let b = (y / 64) * 8 + (x / 64), o = (y * 512 + x) * 4
                pixels[o] = UInt8((x % 64) * 255 / 63)
                pixels[o + 1] = UInt8((y % 64) * 255 / 63)
                pixels[o + 2] = UInt8(b * 255 / 63)
            }
        }
        let image: CGImage? = pixels.withUnsafeMutableBytes { buffer in
            guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: 512, height: 512, bitsPerComponent: 8,
                                          bytesPerRow: 2048, space: sRGB,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            return context.makeImage()
        }
        guard let image,
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// The cube is interpreted in sRGB, like the 8-bit PNG it came from.
    func apply(to image: CIImage) -> CIImage {
        image.f("CIColorCubeWithColorSpace", ["inputCubeDimension": AdjustLUT.dimension,
                                               "inputCubeData": cubeData,
                                               "inputColorSpace": CGColorSpace(name: CGColorSpace.sRGB) as Any])
            .cropped(to: image.extent)
    }

    /// For chains that already hold sRGB-encoded values: the cube is applied to them as they are.
    func applyToEncoded(_ image: CIImage) -> CIImage {
        image.f("CIColorCube", ["inputCubeDimension": AdjustLUT.dimension, "inputCubeData": cubeData])
            .cropped(to: image.extent)
    }
}

/// Custom grades for the LUT-driven tools. Leave a slot empty to use the built-in grade.
public struct AdjustLUTSet: Sendable {
    public enum Slot: String, CaseIterable, Sendable {
        case push, pull, brilliancePlus, brillianceMinus, cleanup
        case skinToneUp, skinToneDown, tintMagenta, tintGreen, hdr
    }

    private var luts: [Slot: AdjustLUT] = [:]

    public init() {}

    public static let builtIn = AdjustLUTSet()

    public subscript(slot: Slot) -> AdjustLUT? {
        get { luts[slot] }
        set { luts[slot] = newValue }
    }

    public var isEmpty: Bool { luts.isEmpty }
}
